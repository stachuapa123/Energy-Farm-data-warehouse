#!/usr/bin/env python3
"""Removes all data from the source database PowerMaster (container mssql-source-db). The database and its tables stay.

Runs clean_database_powermaster.sql. Docker and the container must already be running; nothing is created or dropped.
Normally a source system is never cleaned; it is needed to repeat the laboratory simulation (T1 -> T2) from the start.

    python etl_process_scripts/data_sources_cleaning/clean_datasources.py
"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "orchestration"))   # shared helpers
from utils.utils import SOURCE_DB, EtlError, Server, add_connection_args, main_wrapper, step   # noqa: E402

HERE = Path(__file__).resolve().parent


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_connection_args(ap, dw=False, source=True)
    a = ap.parse_args()

    def run():
        server = Server(a.source_container, a.sa_password)
        step(f"Cleaning the data source {SOURCE_DB} ({a.source_container})")
        server.check()
        if not server.database_exists(SOURCE_DB):
            raise EtlError(f"The database {SOURCE_DB} does not exist.")
        server.run_file(HERE / "clean_database_powermaster.sql", SOURCE_DB, show=True, title="remove the data from all PowerMaster tables")

    main_wrapper(run)


if __name__ == "__main__":
    main()
