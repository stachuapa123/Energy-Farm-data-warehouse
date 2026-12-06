# ETL: PowerMaster + Weather_Data.csv -> EcoVoltDW

## Architecture

- There are two SQL Server containers:
  - `mssql-source-db` (host port 1434) holds the operational source database **PowerMaster**.
  - `mssql-db` (host port 1433) holds the warehouse: **EcoVoltDW**, or **EcoVoltDW_Part** for the partitioned version.
- The warehouse instance reads PowerMaster directly through the **linked server `POWERSRC`** (`create_link_to_data_source.sql`). Large reads use `OPENQUERY(POWERSRC, '...')`, so the source server joins and filters the readings before sending them. No temporary table and no intermediate (staging) database is made for the source database.
- The second source is a file, `Data/<snapshot>/Weather/Weather_Data.csv`. It is loaded into a temporary table `temp_Weather` in the warehouse.
- Python (`orchestration/`, standard library only) runs the T-SQL scripts (`etl/`) with `sqlcmd` inside the containers. Docker Compose mounts the repository at `/sql` and `Data/` at `/dw_data/sources` in both containers.
- The same pipeline handles the **initial** load (empty warehouse) and the **incremental** load (only readings that are not in the warehouse yet, plus new SCD2 versions). Every step is idempotent: a second run on unchanged sources adds nothing.

## Initial conditions

- `docker compose up -d` is running, with the containers of the source database and of the data warehouse.
- The warehouse has been created by `dw_creation_scripts/` (README.md of the repository; e.g. `./run.sh --reset without with`). The ETL needs its tables, the view `dbo.FlatTable` and the table `dbo.FlatTablePhysical`.
- Python 3.9+ and the `docker` command on the host. Run the commands from the `etl_process_scripts` folder. On Linux / WSL the interpreter is usually called `python3`.

## Procedure: initial load (T1) and incremental load (T2)

```sh
python orchestration/00_clean_data_warehouse.py                     # empty the warehouse (the sample data of bulk/ is removed)
python data_sources_cleaning/clean_datasources.py                   # only when PowerMaster already exists (a repeated test)
python orchestration/01_load_data_into_data_sources.py --create-database T1   # source system: state on 2025-01-01 (2024)
python orchestration/02_ETL.py --snapshot T1                        # INITIAL load
python orchestration/03_verify.py

python orchestration/01_load_data_into_data_sources.py T2           # source system: state on 2026-01-01
python orchestration/02_ETL.py --snapshot T2                        # INCREMENTAL load: new readings, SCD2 versions
python orchestration/03_verify.py --compare-with EcoVoltDW_Part     # + comparison with the warehouse loaded from bulk/
```

Use `--dw-db EcoVoltDW_Part` with `00_`, `02_` and `03_` for the partitioned warehouse.

`--compare-with` needs a reference warehouse loaded from `bulk/`, e.g. `EcoVoltDW_Part` built by `./run.sh --reset without with` before the ETL. In that case, clean and load only `EcoVoltDW` with the ETL.

## Testing end to end

The test simulates two ETL runs. The source system first holds the state on 2025-01-01 (snapshot T1) and the ETL loads it into an empty warehouse. Then the source moves on to 2026-01-01 (snapshot T2) and the ETL adds only what is new. After each run the result is verified. At the end it is compared with a reference warehouse loaded independently from `bulk/`.

### 1. Start the containers and create the warehouses (repository root, bash: Linux, WSL or Git Bash)

```sh
docker compose up -d                 # mssql-db (1433), mssql-source-db (1434), cube-core (4000)
./run.sh --reset without with        # EcoVoltDW = the ETL target, EcoVoltDW_Part = the reference; both filled from bulk/
```

`run.sh` ends with `All done.` Wait until SQL Server has started (about 10–20 s after `docker compose up`). The scripts stop with "Cannot reach SQL Server" while it is still starting.

### 2. Initial load (T1), from `etl_process_scripts/`

```sh
python orchestration/00_clean_data_warehouse.py
python data_sources_cleaning/clean_datasources.py                   # skip on a fresh setup: PowerMaster does not exist yet
python orchestration/01_load_data_into_data_sources.py --create-database T1
python orchestration/02_ETL.py --snapshot T1
python orchestration/03_verify.py
```

| Command | Expected output |
|---|---|
| `00_clean_data_warehouse.py` | every table has `0` rows |
| `01_load_data_into_data_sources.py … T1` | `Manufacturer 8`, `Zone 8`, `Model 15`, `Unit 39`, `ProductionLog 311016` inserted, `0` updated |
| `02_ETL.py --snapshot T1` | `ReadingsInSource 311016` (the linked server works); `DIM Date: days added 366`; `DIM Weather: rows added 1201`; `DIM Zone (SCD2) 8 0 0`; `DIM Unit (SCD2) 39 0 0`; `FACT EnergyProduction: rows inserted 311016`; `FlatTablePhysical: rows 311016` |
| `03_verify.py` | 31 rows `PASS`, then `ALL CHECKS PASSED 31` |

### 3. Incremental load (T2)

```sh
python orchestration/01_load_data_into_data_sources.py T2
python orchestration/02_ETL.py --snapshot T2
python orchestration/03_verify.py --compare-with EcoVoltDW_Part
```

| Command | Expected output |
|---|---|
| `01_load_data_into_data_sources.py T2` | `Manufacturer 0 1` (Siemens Gamesa renamed), `Zone 0 2` (two zones enlarged), `Model 1 0`, `Unit 3 0`, `ProductionLog 354816 0` |
| `02_ETL.py --snapshot T2` | `DIM Date: days added 365`; `DIM Zone (SCD2) 0 2 2 2025-01-01` (2 versions closed, 2 new, change date); `DIM Unit (SCD2) 3 3 3 2025-01-01` (3 new units, 3 versions closed, 3 new); `FACT EnergyProduction: rows inserted 354816 … 665832` |
| `03_verify.py --compare-with EcoVoltDW_Part` | `ALL CHECKS PASSED 31`; 16 comparison rows `PASS`; `rows 665832 665832 45 45 10 10` (facts, unit versions and zone versions: ETL vs reference) |

### 4. Repeat the run (idempotency)

Run `python orchestration/02_ETL.py --snapshot T2` again. Nothing is added: every dimension reports `0` new rows, Zone / Unit report `0 0 0 NULL`, and the fact load reports `rows inserted 0 NULL NULL 665832`. Only `FlatTablePhysical` is rewritten (it is always rebuilt from the view), with the same 665,832 rows.

### 5. Look at the results

Connect with SSMS, Azure Data Studio or VS Code mssql to `localhost,1433` (warehouse) or `localhost,1434` (PowerMaster). Use SQL Server authentication `sa` / `EcoVolt_Strong_Pass_2025` and tick *Trust server certificate*.

```sql
USE EcoVoltDW;

-- SCD2: the closed and the new versions
SELECT UnitID, ManufacturerName, ManufacturerCountry, ValidFrom, ValidTo, IsCurrent
FROM dbo.Unit WHERE UnitID IN ('WT-GDA-02', 'WT-SZC-03', 'WT-BYD-03') ORDER BY UnitID, ValidFrom;

SELECT ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent
FROM dbo.Zone WHERE ZoneID IN (1, 7) ORDER BY ZoneID, ValidFrom;

-- each fact points to the version valid at its reading: 2024 -> Siemens Gamesa, 2025 -> Siemens Energy
SELECT d.[Year], u.ManufacturerName, COUNT(*) AS Readings
FROM dbo.EnergyProduction AS f
JOIN dbo.Unit AS u ON u.UnitKey = f.UnitKey
JOIN dbo.[Date] AS d ON d.DateKey = f.DateKey
WHERE u.UnitID = 'WT-GDA-02'
GROUP BY d.[Year], u.ManufacturerName;

-- the flat table and the source read through the linked server
SELECT TOP 20 * FROM dbo.FlatTablePhysical ORDER BY ReadingDateTime DESC;
SELECT TOP 5 * FROM POWERSRC.PowerMaster.dbo.Unit;
```

The semantic layer reads the ETL result: open <http://localhost:4000> and run the queries of `queries/` (see the README of the repository).

### Notes

- `--keep-temporary-tables` leaves `temp_Weather` in the warehouse for inspection. The next ETL run or `00_clean_data_warehouse.py` removes it.
- Running the ETL with `--dw-db EcoVoltDW_Part` overwrites the reference warehouse (there is no `--compare-with` for it then). To restore the reference, start the test again from step 1: `./run.sh --reset` drops BOTH warehouses, whatever steps follow it.
- Every load step runs in a transaction: an error stops the ETL with `ERROR: …` and a non-zero exit code, and leaves the warehouse as it was before that step.

## The Python scripts

| Script | What it does | Flags |
|---|---|---|
| `orchestration/00_clean_data_warehouse.py` | runs `data_warehouse_cleaning/clean_data_warehouse_data.sql` in `mssql-db`: truncates every table (foreign keys are dropped and recreated in one transaction) and drops leftover `temp_*` tables; identities restart (Weather from 0) | `--dw-db`, `--dw-container`, `--sa-password` |
| `data_sources_cleaning/clean_datasources.py` | runs `clean_database_powermaster.sql` in `mssql-source-db`: deletes all rows of PowerMaster (children first, one transaction) | `--source-container`, `--sa-password` |
| `orchestration/01_load_data_into_data_sources.py SNAPSHOT...` | runs `load_data_into_datasources/load_database_powermaster.sql` in `mssql-source-db` for each named snapshot: BULK INSERT of its CSV files into `#tables`, then MERGE into PowerMaster (new rows inserted, changed rows updated, nothing deleted; one transaction). This is how the operational system changes between two ETL runs. `Data/T2_delta` is not used. | `--create-database` (runs `Schemas/PowerMaster_schema.sql` if PowerMaster is missing), `--source-container` |
| `orchestration/02_ETL.py` | runs the steps below in `mssql-db` | `--snapshot T1\|T2` (which weather file; default: the newest), `--steps A B`, `--skip A B`, `--list-steps`, `--keep-temporary-tables`, `--dw-db`, `--dw-container`, `--source-container`, `--source-host` |
| `orchestration/03_verify.py` | runs `verification/verify_data_warehouse.sql` (31 checks; the source is read through `POWERSRC`); with `--compare-with DB` also `verification/compare_with_reference.sql`. Exits non-zero on a failure. | `--compare-with DB`, `--dw-db` |

Groups usable in `--steps` / `--skip`: `extract`, `dimensions`, `facts`, `flat`, `cleanup`.

## The SQL scripts of the ETL (folder `etl/`, in the order of execution)

| Step | Script | What it does |
|---|---|---|
| extract | `create_link_to_data_source.sql` | (runs in `master`) creates the linked server `POWERSRC` to `mssql-source-db` again (MSOLEDBSQL provider, sa login) and checks that it reaches PowerMaster; the following scripts stop with a message if it is missing |
| | `create_load_temporary_tables_from_data_sources.sql` | `Weather_Data.csv` -> `temp_WeatherRaw` (text) -> `temp_Weather`: datetime converted (ISO 8601), measurements typed and categorized (temperature, wind, precipitation, cloud cover, sunshine; half-open intervals of the design), out-of-domain values rejected |
| dimensions | `disable_constraints_dimensions.sql` | check constraints NOCHECK, nonclustered indexes of the dimensions DISABLE |
| | `create_load_time_dimension.sql` | adds the missing hours (TimeKey = hour, TimeOfDay) |
| | `create_load_date_dimension.sql` | adds the missing days: whole years from the first to the last reading in PowerMaster (DateKey yyyymmdd, quarter, month, day of week Monday = 1, season) |
| | `create_load_status_dimension.sql` | adds the missing statuses (Operating, Fault, Maintenance; IsOperating); stops if the source holds an unknown status |
| | `create_load_weather_dimension.sql` | unknown member with key 0 (IDENTITY_INSERT), then all 1200 category combinations in a fixed order |
| | `load_zone_dimension.sql` | Zone SCD2 (see below) |
| | `load_unit_dimension.sql` | Unit SCD2: Unit ⋈ Model ⋈ Manufacturer, 9 tracked attributes |
| | `create_clustered_indexes_dimensions.sql` | primary keys, if missing |
| | `create_nonclustered_indexes_dimensions.sql` | business-key indexes, `(key, ValidFrom)` lookup indexes and the filtered unique "one current version" indexes: create if missing, rebuild if disabled |
| | `enable_constraints_dimensions.sql` | validates and trusts the constraints |
| facts | `disable_constraints_facts.sql` | foreign keys / checks NOCHECK, nonclustered indexes of EnergyProduction DISABLE |
| | `load_energy_production_fact.sql` | reads the readings with their unit's zone in one `OPENQUERY` (the source server joins ProductionLog and Unit), keeps those that are not in the warehouse yet and inserts them with every surrogate key looked up; rolls back if any lookup fails |
| | `create_clustered_columnstore_index_facts.sql` | ordered CCI (on the partition scheme when the warehouse is partitioned) or compression of the new rows |
| | `create_nonclustered_indexes_facts.sql` | PK, `UX_EnergyProduction_ProductionLogID` and the foreign-key indexes (with DateKey on the partitioned table): create or rebuild |
| | `create_foreign_keys_facts.sql` | the 6 foreign keys, if missing |
| | `enable_constraints_facts.sql` | validates and trusts the constraints |
| flat | `load_flat_table.sql` | TRUNCATE + ordered INSERT of `FlatTablePhysical` from the view `FlatTable` (fully rebuilt, because OldestWindTurbine and the daily weather classes can change for old readings) |
| cleanup | `delete_temporary_tables.sql` | drops every `temp_*` table (skipped with `--keep-temporary-tables`) |

## SCD2 (Zone, Unit)

- **New business key:** the first version is inserted. For Zone, ValidFrom is 1900-01-01. For Unit, ValidFrom is InstallationDateTime. ValidTo is 9999-12-31 and IsCurrent is 1.
- **Current version differs from the source:** it is closed (`ValidTo = @ChangeDate`, `IsCurrent = 0`) and a new version starts at `@ChangeDate`.
- **Change date:** the source keeps no change dates, so `@ChangeDate` is the time of the earliest reading of PowerMaster that is not in the warehouse yet (2025-01-01 00:00 for T2). Readings loaded earlier keep the old version. New readings are matched by time.
- **Fact lookup:** a fact gets the version with `ValidFrom <= LogDate < ValidTo`. The first version of each key is treated as open to the past.
- **T2 result:** manufacturer 2 (Siemens Gamesa, Spain → Siemens Energy, Germany) gives 3 new unit versions, Zones 1 and 7 (larger area) give 2 new zone versions, and 3 units are new.

## Temporary tables (`temp_`)

| Table | Made by | Used by | Dropped by |
|---|---|---|---|
| `temp_Weather` | `create_load_temporary_tables_from_data_sources.sql` | `load_energy_production_fact.sql` | `delete_temporary_tables.sql` |
| `temp_WeatherRaw` | `create_load_temporary_tables_from_data_sources.sql` | the same script | the same script |
| `temp_ZoneSource`, `temp_UnitSource` | `load_zone_dimension.sql`, `load_unit_dimension.sql` | the same script | the same script |
| `temp_NewReading` | `load_energy_production_fact.sql` | the same script | the same script |

## Verification results on the generated data (T1 → T2)

| Run | Facts | Unit versions | Zone versions | Checks |
|---|---|---|---|---|
| T1 (initial) | 311,016 | 39 | 8 | 31/31 PASS |
| T2 (incremental) | 665,832 | 45 | 10 | 31/31 PASS; identical to the bulk-loaded reference in all 8 tables |

The same results were obtained on `EcoVoltDW_Part`. A repeated run on unchanged sources inserts nothing.
