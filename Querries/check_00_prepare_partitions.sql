-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 00_prepare_partitions.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 00_prepare_partitions.sql
-- =====================================================================================================
-- 00.1 The database exists. Expected: 1 row (EcoVoltDW_Part, ONLINE).
SELECT name, state_desc, compatibility_level, collation_name, create_date
FROM sys.databases
WHERE name = N'EcoVoltDW_Part';

-- 00.2 The partition function exists. Expected: RANGE, boundary_value_on_right = 1 (RANGE RIGHT), fanout = 5 partitions.
SELECT name, type_desc, boundary_value_on_right, fanout
FROM sys.partition_functions
WHERE name = N'PF_EnergyProduction_DateKey';

-- 00.3 The boundary values. Expected: 4 rows - 20240101, 20250101, 20260101, 20270101.
SELECT prv.boundary_id, prv.value AS BoundaryValue
FROM sys.partition_range_values AS prv
JOIN sys.partition_functions AS pf ON pf.function_id = prv.function_id
WHERE pf.name = N'PF_EnergyProduction_DateKey'
ORDER BY prv.boundary_id;

-- 00.4 The partition scheme uses the function. Expected: 1 row PS_EnergyProduction_DateKey -> PF_EnergyProduction_DateKey.
SELECT ps.name AS PartitionScheme, pf.name AS PartitionFunction
FROM sys.partition_schemes AS ps
JOIN sys.partition_functions AS pf ON pf.function_id = ps.function_id
WHERE ps.name = N'PS_EnergyProduction_DateKey';

-- 00.5 Every partition is mapped to a filegroup. Expected: 5 rows, all PRIMARY.
SELECT dds.destination_id AS PartitionNumber, fg.name AS FileGroupName
FROM sys.partition_schemes AS ps
JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id
JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
WHERE ps.name = N'PS_EnergyProduction_DateKey'
ORDER BY dds.destination_id;

-- 00.6 Which partition a DateKey goes to. Expected: 20231231 -> 1, 2024 dates -> 2, 2025 dates -> 3,
--      20260101 -> 4, 20270101 -> 5 (with RANGE RIGHT the 1st of January belongs to its own year).
SELECT v.DateKey, $PARTITION.PF_EnergyProduction_DateKey(v.DateKey) AS PartitionNumber
FROM (VALUES (20231231), (20240101), (20241231), (20250101), (20251231), (20260101), (20270101)) AS v(DateKey)
ORDER BY v.DateKey;
GO
