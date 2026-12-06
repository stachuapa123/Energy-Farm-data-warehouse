#!/usr/bin/env python3
"""Loads full snapshots of the generator (Data/T1, Data/T2) into the EXISTING source database PowerMaster (container mssql-source-db).

You choose WHAT is loaded by naming the snapshot(s), loaded in the order given:

    python etl_process_scripts/orchestration/01_load_data_into_data_sources.py T1
    python etl_process_scripts/orchestration/01_load_data_into_data_sources.py T2

Each snapshot is applied by load_data_into_datasources/load_database_powermaster.sql in one transaction. The snapshots are full
copies, not dumps of the changes (Data/T2_delta is not used), so they are merged: new rows inserted, changed rows updated.
The database PowerMaster (tables only) must exist; --create-database creates it with Schemas/PowerMaster_schema.sql.
"""
import argparse

from utils.utils import (ETL_DIR, ROOT, SOURCE_DB, SOURCES_IN_CONTAINER, EtlError, Server, add_connection_args,
                         check_snapshot, main_wrapper, step)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("snapshots", nargs="+", metavar="SNAPSHOT", help="snapshot folder(s) of Data/ to load, in this order (e.g. T1)")
    ap.add_argument("--create-database", action="store_true",
                    help="create PowerMaster with Schemas/PowerMaster_schema.sql when it does not exist")
    add_connection_args(ap, dw=False, source=True)
    a = ap.parse_args()

    def run():
        for s in a.snapshots:
            check_snapshot(s)
        server = Server(a.source_container, a.sa_password)
        step(f"Data source {SOURCE_DB} ({a.source_container}): {', '.join(a.snapshots)}")
        server.check()
        if not server.database_exists(SOURCE_DB):
            if not a.create_database:
                raise EtlError(f"The database {SOURCE_DB} does not exist (create it with --create-database, "
                               f"which runs Schemas/PowerMaster_schema.sql).")
            server.run_file(ROOT / "Schemas" / "PowerMaster_schema.sql", "master", show=True, title="create PowerMaster (tables only)")
        sql = ETL_DIR / "load_data_into_datasources" / "load_database_powermaster.sql"
        for s in a.snapshots:
            server.run_file(sql, SOURCE_DB, {"SourceDir": f"{SOURCES_IN_CONTAINER}/{s}/PowerMaster/"}, show=True,
                            title=f"load snapshot {s}")

    main_wrapper(run)


if __name__ == "__main__":
    main()
