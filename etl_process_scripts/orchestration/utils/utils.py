"""Helpers shared by the orchestration scripts (standard library only).

The scripts assume that Docker is already running with the containers from docker-compose.yml:
    mssql-db          SQL Server with the data warehouse EcoVoltDW (or EcoVoltDW_Part); the temporary tables temp_* of the ETL
                      live there too
    mssql-source-db   SQL Server with the source database PowerMaster (reached from mssql-db through the linked server POWERSRC)
Nothing here starts, stops or creates containers. sqlcmd runs INSIDE the containers. In both of them the repository is
mounted at /sql (read-only) and Data/ (the generator output: snapshots T1, T2) at /dw_data/sources.
"""
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ETL_DIR = Path(__file__).resolve().parent.parent.parent    # etl_process_scripts/
ROOT = ETL_DIR.parent                                      # the repository root (mounted at /sql)
DATA_DIR = ROOT / "Data"                                   # mounted at /dw_data/sources
SQLCMD = "/opt/mssql-tools18/bin/sqlcmd"
DEFAULT_PASSWORD = os.environ.get("MSSQL_SA_PASSWORD", "EcoVolt_Strong_Pass_2025")

DW_CONTAINER = "mssql-db"
SOURCE_CONTAINER = "mssql-source-db"
SOURCE_HOST = "mssql-source-db"          # name of the source instance on the docker network (used by the linked server)
DW_DB = "EcoVoltDW"
SOURCE_DB = "PowerMaster"
SOURCES_IN_CONTAINER = "/dw_data/sources"


class EtlError(Exception):
    pass


def step(text):
    print(f"\n=== {text}", flush=True)


def add_connection_args(ap, dw=True, source=False):
    if dw:
        ap.add_argument("--dw-container", default=DW_CONTAINER, help=f"container with the warehouse (default {DW_CONTAINER})")
        ap.add_argument("--dw-db", default=DW_DB,
                        help=f"the data warehouse database: EcoVoltDW or EcoVoltDW_Part (default {DW_DB})")
    if source:
        ap.add_argument("--source-container", default=SOURCE_CONTAINER, help=f"container with PowerMaster (default {SOURCE_CONTAINER})")
    ap.add_argument("--sa-password", default=DEFAULT_PASSWORD, help="password of the sa login (env MSSQL_SA_PASSWORD)")


def snapshots():
    """Names of the full source snapshots in Data/ (T1, T2, ...), in order. T2_delta is not a snapshot."""
    found = [p.name for p in DATA_DIR.iterdir() if p.is_dir() and re.fullmatch(r"T\d+", p.name)]
    return sorted(found, key=lambda s: int(s[1:]))


def check_snapshot(name):
    available = snapshots()
    if name not in available:
        raise EtlError(f"Snapshot '{name}' not found in {DATA_DIR} (available: {', '.join(available) or 'none'})")
    return name


def container_path(p) -> str:
    """Host path -> path inside the container (docker-compose.yml mounts the repository at /sql)."""
    try:
        rel = Path(p).resolve().relative_to(ROOT).as_posix()
    except ValueError:
        raise EtlError(f"Path is outside the repository mounted into the container: {p}")
    return "/sql/" + rel


class Server:
    """sqlcmd inside the container."""

    def __init__(self, container, password):
        self.container = container
        self.password = password
        self.log = "/tmp/etl_sqlcmd.log"

    def _docker(self, *args):
        try:
            return subprocess.run(["docker", *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
        except FileNotFoundError:
            raise EtlError("The docker command was not found.")

    def _sqlcmd(self):
        return ["exec", self.container, SQLCMD, "-S", "localhost", "-U", "sa", "-P", self.password, "-C", "-b", "-I"]

    def check(self):
        r = self._docker(*self._sqlcmd(), "-Q", "SELECT 1")
        if r.returncode != 0:
            raise EtlError(f"Cannot reach SQL Server in container '{self.container}' (is docker running and the container up?)\n"
                           f"{r.stdout}{r.stderr}".strip())

    def database_exists(self, name) -> bool:
        return self.query(f"SELECT CASE WHEN DB_ID(N'{name}') IS NULL THEN 0 ELSE 1 END") == "1"

    def run_file(self, file, database="master", variables=None, show=False, title=None):
        """Runs one .sql file (sqlcmd -I: QUOTED_IDENTIFIER ON, -b: stop at the first error)."""
        label = title or Path(file).name
        t0 = time.time()
        cmd = [*self._sqlcmd(), "-d", database, "-i", container_path(file), "-W", "-o", self.log]
        for k, v in (variables or {}).items():
            cmd += ["-v", f"{k}={v}"]
        rc = self._docker(*cmd).returncode
        out_lines = self._docker("exec", self.container, "cat", self.log).stdout.splitlines()
        out = [l for l in out_lines if l.strip() and not l.startswith("Changed database context") and "affected)" not in l]
        if rc != 0:
            print("\n".join(out[-40:]))
            raise EtlError(f"sqlcmd failed (exit code {rc}) while running: {label}")
        print(f"  ok  {label}  ({time.time() - t0:.1f}s)", flush=True)
        if show:
            for l in out:
                print("      " + l)
        return out

    def query(self, q, database="master") -> str:
        r = self._docker(*self._sqlcmd(), "-d", database, "-h", "-1", "-W", "-Q", f"SET NOCOUNT ON; {q}")
        if r.returncode != 0:
            raise EtlError(f"Query failed: {q}\n{r.stdout}{r.stderr}")
        return r.stdout.strip()


def main_wrapper(fn):
    t0 = time.time()
    try:
        fn()
    except EtlError as e:
        sys.exit(f"\nERROR: {e}")
    print(f"\nDone ({time.time() - t0:.0f}s)")
