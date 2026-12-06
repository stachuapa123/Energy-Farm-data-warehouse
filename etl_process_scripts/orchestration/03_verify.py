#!/usr/bin/env python3
"""Verifies the warehouse loaded by the ETL. Exits with a non-zero code when a check fails.

Runs verification/verify_data_warehouse.sql (checks against PowerMaster and the rules of the design); with --compare-with DB also
verification/compare_with_reference.sql (comparison with a warehouse loaded independently from bulk/; meaningful after the T2 load).

    python etl_process_scripts/orchestration/03_verify.py
    python etl_process_scripts/orchestration/03_verify.py --compare-with EcoVoltDW_Part
"""
import argparse

from utils.utils import ETL_DIR, EtlError, Server, add_connection_args, main_wrapper, step

V = ETL_DIR / "verification"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--compare-with", metavar="DB", help="reference warehouse loaded from bulk/ (e.g. EcoVoltDW_Part)")
    add_connection_args(ap)
    a = ap.parse_args()

    def run():
        server = Server(a.dw_container, a.sa_password)
        step(f"Verification of {a.dw_db} ({a.dw_container}; the source is read through the linked server POWERSRC)")
        server.check()
        for db in [a.dw_db] + ([a.compare_with] if a.compare_with else []):
            if not server.database_exists(db):
                raise EtlError(f"The database {db} does not exist.")
        if server.query("SELECT COUNT(*) FROM sys.servers WHERE name = N'POWERSRC'") != "1":
            raise EtlError("The linked server POWERSRC does not exist - run 02_ETL.py first (step link_source).")
        server.run_file(V / "verify_data_warehouse.sql", a.dw_db, {"DwDb": a.dw_db}, show=True,
                        title="checks against PowerMaster and the design rules")
        if a.compare_with:
            step(f"Comparison {a.dw_db} (ETL) <-> {a.compare_with} (reference, loaded from bulk/)")
            server.run_file(V / "compare_with_reference.sql", a.dw_db, {"DwDb": a.dw_db, "RefDb": a.compare_with}, show=True,
                            title="business content of every table")

    main_wrapper(run)


if __name__ == "__main__":
    main()
