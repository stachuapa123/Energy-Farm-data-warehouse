#!/usr/bin/env python3
"""ETL: PowerMaster (mssql-source-db) + Weather_Data.csv (file)  ->  data warehouse EcoVoltDW (or EcoVoltDW_Part), container mssql-db.

Assumptions: docker is running with both containers, the warehouse (tables, indexes, the view dbo.FlatTable, the table
dbo.FlatTablePhysical) was created by dw_creation_scripts/ and PowerMaster holds data (01_load_data_into_data_sources.py).
There is no intermediate database: PowerMaster is read directly through a linked server (POWERSRC), the weather CSV of the chosen
snapshot is loaded into a temporary table (name starting with "temp_") in the warehouse, which is dropped at the end.

The same pipeline is the INITIAL load (empty warehouse: every reading, the first versions of the dimensions) and the INCREMENTAL
load (only the readings that are not in the warehouse yet; changed units / zones get new SCD2 versions). Every step is idempotent:
running the ETL again on unchanged sources adds nothing.

The default pipeline (run `--list-steps` to see it with the files):
    extract       the linked server POWERSRC to PowerMaster + Weather_Data.csv of the snapshot -> temp_Weather (raw values + categories)
    dimensions    disable constraints/indexes -> Time, Date, Status, Weather (generated, only missing rows) -> Zone, Unit (SCD2)
                  -> primary keys -> nonclustered indexes -> enable constraints
    facts         disable constraints/indexes -> EnergyProduction -> clustered columnstore index -> nonclustered indexes
                  -> foreign keys -> enable constraints
    flat          FlatTablePhysical rebuilt from the view dbo.FlatTable
    cleanup       drops the temporary tables (skipped with --keep-temporary-tables)

The loaded warehouse is checked by a separate script: 03_verify.py.

Examples:
    python etl_process_scripts/orchestration/02_ETL.py --snapshot T1                      # initial load (weather of T1)
    python etl_process_scripts/orchestration/02_ETL.py --snapshot T2                      # increment: new readings, SCD2 versions
    python etl_process_scripts/orchestration/02_ETL.py                                    # the newest snapshot's weather file
    python etl_process_scripts/orchestration/02_ETL.py --dw-db EcoVoltDW_Part             # the partitioned warehouse
    python etl_process_scripts/orchestration/02_ETL.py --steps extract dimensions         # only up to the dimensions
    python etl_process_scripts/orchestration/02_ETL.py --steps load_zone load_unit        # custom steps, run in this order
    python etl_process_scripts/orchestration/02_ETL.py --skip flat
    python etl_process_scripts/orchestration/02_ETL.py --keep-temporary-tables            # leave the temp_ tables for inspection
"""
import argparse

from utils.utils import (ETL_DIR, SOURCE_DB, SOURCE_HOST, SOURCES_IN_CONTAINER, EtlError, Server, add_connection_args,
                         check_snapshot, main_wrapper, snapshots, step)

E = ETL_DIR / "etl"

# name: (file, group, title, shows the output); link_source runs in master (a linked server belongs to the instance)
STEPS = {
    "link_source":                    ("create_link_to_data_source.sql", "extract", "linked server POWERSRC to the source database PowerMaster", True),
    "extract":                        ("create_load_temporary_tables_from_data_sources.sql", "extract", "Weather_Data.csv -> temporary table temp_Weather", True),
    "disable_dimensions":             ("disable_constraints_dimensions.sql", "dimensions", "disable constraints / nonclustered indexes of the dimensions", False),
    "time":                           ("create_load_time_dimension.sql", "dimensions", "dimension Time (generated)", True),
    "date":                           ("create_load_date_dimension.sql", "dimensions", "dimension Date (generated)", True),
    "status":                         ("create_load_status_dimension.sql", "dimensions", "dimension Status (generated)", True),
    "weather":                        ("create_load_weather_dimension.sql", "dimensions", "dimension Weather (generated)", True),
    "load_zone":                      ("load_zone_dimension.sql", "dimensions", "dimension Zone (SCD2)", True),
    "load_unit":                      ("load_unit_dimension.sql", "dimensions", "dimension Unit (SCD2)", True),
    "create_clustered_dimensions":    ("create_clustered_indexes_dimensions.sql", "dimensions", "primary keys of the dimensions", False),
    "create_nonclustered_dimensions": ("create_nonclustered_indexes_dimensions.sql", "dimensions", "nonclustered indexes of the dimensions", False),
    "enable_dimensions":              ("enable_constraints_dimensions.sql", "dimensions", "enable and validate the constraints of the dimensions", False),
    "disable_facts":                  ("disable_constraints_facts.sql", "facts", "disable constraints / nonclustered indexes of the fact table", False),
    "load_energy_production":         ("load_energy_production_fact.sql", "facts", "fact EnergyProduction", True),
    "create_columnstore_facts":       ("create_clustered_columnstore_index_facts.sql", "facts", "clustered columnstore index of EnergyProduction", True),
    "create_nonclustered_facts":      ("create_nonclustered_indexes_facts.sql", "facts", "primary key and nonclustered indexes of the fact table", False),
    "create_foreign_keys_facts":      ("create_foreign_keys_facts.sql", "facts", "foreign keys of the fact table", False),
    "enable_facts":                   ("enable_constraints_facts.sql", "facts", "enable and validate the constraints of the fact table", False),
    "flat_table":                     ("load_flat_table.sql", "flat", "physical flat table FlatTablePhysical", True),
    "delete_temporary":               ("delete_temporary_tables.sql", "cleanup", "drop the temporary tables temp_*", True),
}
GROUPS = ["extract", "dimensions", "facts", "flat", "cleanup"]


def expand(tokens):
    """Group names expand to their steps (in the default order); step names stay where they are."""
    out = []
    for t in tokens:
        if t in GROUPS:
            out += [n for n, s in STEPS.items() if s[1] == t]
        elif t in STEPS:
            out.append(t)
        else:
            raise EtlError(f"Unknown step or group '{t}'. Use --list-steps.")
    return out


def list_steps():
    print(f"{'step':32} {'group':11} {'file (etl/)':52} description")
    for n, (f, g, title, _) in STEPS.items():
        print(f"{n:32} {g:11} {f:52} {title}")
    print("\nGroups: " + ", ".join(GROUPS))


class Etl:
    def __init__(self, a):
        self.a = a
        self.server = Server(a.dw_container, a.sa_password)
        self.source = Server(a.source_container, a.sa_password)

    def run_step(self, name):
        f, group, title, show = STEPS[name]
        a = self.a
        # every script gets the same variables (a script uses only the ones it needs)
        variables = {"DwDb": a.dw_db, "SourceDir": SOURCES_IN_CONTAINER, "Snapshot": a.snapshot,
                     "KeepTemporary": 1 if a.keep_temporary_tables else 0,
                     "SourceHost": a.source_host, "SourceUser": "sa", "SourcePassword": a.sa_password}
        database = "master" if name == "link_source" else a.dw_db
        self.server.run_file(E / f, database, variables, show=show, title=f"{title}  [{f}]")

    def run(self):
        a = self.a
        steps = expand(a.steps) if a.steps else list(STEPS)
        if a.keep_temporary_tables and not a.steps:
            steps = [s for s in steps if s != "delete_temporary"]      # the temporary tables stay (an explicit --steps list is obeyed)
        skip = set(expand(a.skip or []))
        steps = [s for s in steps if s not in skip]
        if not steps:
            raise EtlError("No steps to run.")
        if a.snapshot is None:
            available = snapshots()
            if not available:
                raise EtlError("No snapshot folder (T1, T2, ...) in Data/")
            a.snapshot = available[-1]
        check_snapshot(a.snapshot)

        step(f"ETL -> {a.dw_db} ({a.dw_container})   steps: {', '.join(steps)}")
        print(f"  sources: {SOURCE_DB} ({a.source_container}, current state), Data/{a.snapshot}/Weather/Weather_Data.csv")
        self.server.check()
        self.source.check()
        if not self.server.database_exists(a.dw_db):
            raise EtlError(f"The database {a.dw_db} does not exist - the warehouse must be created before the ETL "
                           f"(dw_creation_scripts/, see README.md).")
        if not self.source.database_exists(SOURCE_DB):
            raise EtlError(f"The database {SOURCE_DB} does not exist in {a.source_container} - load a snapshot first: "
                           f"01_load_data_into_data_sources.py --create-database T1.")
        if self.source.query("SELECT COUNT(*) FROM dbo.ProductionLog", SOURCE_DB) == "0":
            raise EtlError(f"{SOURCE_DB} holds no readings - load a snapshot first (01_load_data_into_data_sources.py).")

        current_group = None
        for s in steps:
            g = STEPS[s][1]
            if g != current_group:
                step(g)
                current_group = g
            self.run_step(s)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snapshot", help="which weather file to extract: Data/<SNAPSHOT>/Weather/Weather_Data.csv (default: the newest, e.g. T2); "
                                       "use the snapshot that was loaded into PowerMaster")
    ap.add_argument("--steps", nargs="+", metavar="STEP", help="run only these steps / groups, in the given order (default: all, in the default order)")
    ap.add_argument("--skip", nargs="+", metavar="STEP", help="steps / groups left out")
    ap.add_argument("--keep-temporary-tables", "--keep_temporary_tables", dest="keep_temporary_tables", action="store_true",
                    help="do not drop the temporary tables temp_* after the ETL (for inspection)")
    ap.add_argument("--list-steps", action="store_true", help="print the steps and exit")
    ap.add_argument("--source-host", default=SOURCE_HOST,
                    help=f"name of the source instance on the docker network, used by the linked server (default {SOURCE_HOST})")
    add_connection_args(ap, source=True)
    a = ap.parse_args()
    if a.list_steps:
        list_steps()
        return
    main_wrapper(Etl(a).run)


if __name__ == "__main__":
    main()
