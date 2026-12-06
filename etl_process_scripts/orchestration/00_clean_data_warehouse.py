#!/usr/bin/env python3
"""Removes all data from the data warehouse EcoVoltDW or EcoVoltDW_Part (the tables, indexes and constraints stay).

Runs data_warehouse_cleaning/clean_data_warehouse_data.sql. Leftover temporary tables (temp_*) of an ETL run with
--keep-temporary-tables are dropped as well. Docker and the container must already be running; nothing is created or dropped.

    python etl_process_scripts/orchestration/00_clean_data_warehouse.py
    python etl_process_scripts/orchestration/00_clean_data_warehouse.py --dw-db EcoVoltDW_Part
"""
import argparse

from utils.utils import ETL_DIR, EtlError, Server, add_connection_args, main_wrapper, step

CLEANING = ETL_DIR / "data_warehouse_cleaning"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_connection_args(ap)
    a = ap.parse_args()

    def run():
        dw = Server(a.dw_container, a.sa_password)
        step(f"Cleaning the data warehouse ({a.dw_container}: {a.dw_db})")
        dw.check()
        if not dw.database_exists(a.dw_db):
            raise EtlError(f"The database {a.dw_db} does not exist - the warehouse must be created before the ETL "
                           f"(dw_creation_scripts/, see README.md).")
        dw.run_file(CLEANING / "clean_data_warehouse_data.sql", a.dw_db, {"DwDb": a.dw_db},
                    show=True, title="remove the data from all tables")

    main_wrapper(run)


if __name__ == "__main__":
    main()
