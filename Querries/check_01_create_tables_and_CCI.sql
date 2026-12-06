-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 01_0_create_tables.sql, 01_01_fact_CCI_partitioned.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 01_0_create_tables.sql
-- =====================================================================================================
-- 01_0.1 All 7 tables exist. Expected: Date, EnergyProduction, Status, Time, Unit, Weather, Zone.
SELECT name AS TableName, create_date
FROM sys.tables
WHERE name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
ORDER BY name;

-- 01_0.2 Number of columns per table. Expected: Date 9, EnergyProduction 15, Status 3, Time 3, Unit 14, Weather 6, Zone 7.
SELECT t.name AS TableName, COUNT(*) AS ColumnsCount
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
GROUP BY t.name
ORDER BY t.name;

-- 01_0.3 Identity (surrogate) keys. Expected: EnergyProductionID, StatusKey, UnitKey, ZoneKey with seed 1;
--        WeatherKey with seed 0 (0 = the "unknown" member). DateKey and TimeKey are not identities.
SELECT OBJECT_NAME(object_id) AS TableName, name AS ColumnName, seed_value, increment_value
FROM sys.identity_columns
WHERE OBJECT_NAME(object_id) IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
ORDER BY TableName;

-- 01_0.4 CHECK constraints per table. Expected: Date 7, EnergyProduction 4, Status 1, Time 2, Unit 4, Weather 5, Zone 3 (26 in total).
SELECT OBJECT_NAME(parent_object_id) AS TableName, COUNT(*) AS CheckConstraints
FROM sys.check_constraints
GROUP BY OBJECT_NAME(parent_object_id)
ORDER BY TableName;

-- 01_0.5 Data types of the weather measures. Expected: CloudCover decimal(1,0), SunshineDuration decimal(2,0)
--        (DECIMAL, so that AVG() is not truncated), AvgTemperature decimal(5,2), AvgWindSpeed decimal(5,2), Precipitation decimal(6,2).
SELECT c.name AS ColumnName, ty.name AS DataType, c.precision, c.scale, c.is_nullable
FROM sys.columns AS c
JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
WHERE c.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND c.name IN (N'AvgTemperature', N'AvgWindSpeed', N'Precipitation', N'CloudCover', N'SunshineDuration')
ORDER BY c.column_id;

-- 01_0.6 EnergyProduction is stored on the partition scheme, partitioned by DateKey.
--        Expected: 1 row, data space PS_EnergyProduction_DateKey (PARTITION_SCHEME), partition column DateKey.
SELECT i.name AS IndexName, i.type_desc, ds.name AS DataSpace, ds.type_desc AS DataSpaceType, c.name AS PartitionColumn
FROM sys.indexes AS i
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.partition_ordinal = 1
LEFT JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND i.index_id IN (0, 1);
GO

-- =====================================================================================================
-- 01_01_fact_CCI_partitioned.sql
-- =====================================================================================================
-- 01_01.1 The clustered columnstore index exists. Expected: 1 row CCI_EnergyProduction, CLUSTERED COLUMNSTORE.
SELECT name, index_id, type_desc, is_disabled
FROM sys.indexes
WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND name = N'CCI_EnergyProduction';

-- 01_01.2 The table is no longer a heap. Expected: 1 row with index_id 1, CLUSTERED COLUMNSTORE (no HEAP row).
SELECT index_id, type_desc
FROM sys.indexes
WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND index_id IN (0, 1);

-- 01_01.3 The CCI is created on the partition scheme. Expected: PS_EnergyProduction_DateKey, PARTITION_SCHEME.
SELECT i.name AS IndexName, ds.name AS DataSpace, ds.type_desc AS DataSpaceType
FROM sys.indexes AS i
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
WHERE i.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND i.name = N'CCI_EnergyProduction';

-- 01_01.4 The CCI is ordered by DateKey (ORDER clause, SQL Server 2022+). Expected: 1 row DateKey, column_store_order_ordinal = 1.
SELECT c.name AS ColumnName, ic.column_store_order_ordinal
FROM sys.index_columns AS ic
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE ic.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND ic.index_id = 1
  AND ic.column_store_order_ordinal > 0;

-- 01_01.5 The partitioning column of the CCI. Expected: DateKey with partition_ordinal = 1.
SELECT c.name AS ColumnName, ic.partition_ordinal
FROM sys.index_columns AS ic
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE ic.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND ic.index_id = 1
  AND ic.partition_ordinal > 0;

-- 01_01.6 The CCI has one partition per range of the function. Expected: 5 partitions
--         (before the load all with 0 rows; after 03_0: partition 2 = 311016, partition 3 = 354816).
SELECT partition_number, rows, data_compression_desc
FROM sys.partitions
WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND index_id = 1
ORDER BY partition_number;
GO
