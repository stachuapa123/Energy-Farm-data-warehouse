-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 05_0_flat_table_view.sql, 06_0_flat_table.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 05_0_flat_table_view.sql
-- =====================================================================================================
-- 05_0.1 The view exists. Expected: 1 row dbo.FlatTable.
SELECT SCHEMA_NAME(schema_id) AS SchemaName, name AS ViewName, create_date, modify_date
FROM sys.views
WHERE name = N'FlatTable';

-- 05_0.2 Columns and descriptions of the view. Expected: 50 columns, 50 described (+ 1 view description).
SELECT COUNT(*) AS Columns, COUNT(ep.major_id) AS Described
FROM sys.columns AS c
LEFT JOIN sys.extended_properties AS ep
       ON ep.class = 1 AND ep.major_id = c.object_id AND ep.minor_id = c.column_id AND ep.name = N'MS_Description'
WHERE c.object_id = OBJECT_ID(N'dbo.FlatTable');

-- 05_0.3 The view returns exactly the fact rows. Expected: both lines 665832 rows and the same total energy.
SELECT 'EnergyProduction' AS Source, COUNT(*) AS RowsCount, SUM(EnergyProduced) AS TotalEnergyKWh FROM dbo.EnergyProduction
UNION ALL
SELECT 'FlatTable (view)', COUNT(*), SUM(EnergyProduced) FROM dbo.FlatTable;

-- 05_0.4 Age attributes are consistent. Expected: OlderUnit = Yes only with 5-10 years / over 10 years,
--        No only with under 1 year / 1-5 years.
SELECT OlderUnit, AgeCategory, MIN(UnitAge) AS MinAge, MAX(UnitAge) AS MaxAge, COUNT(*) AS Readings
FROM dbo.FlatTable
GROUP BY OlderUnit, AgeCategory
ORDER BY OlderUnit, MinAge;

-- 05_0.5 Exactly one oldest wind turbine, flagged on all its versions. Expected: 1 row (WT-OLS-01, installed 2009-06-09).
SELECT UnitID, UnitType, MIN(InstallationDateTime) AS InstalledOn, COUNT(*) AS Readings
FROM dbo.FlatTable
WHERE OldestWindTurbine = 'Yes'
GROUP BY UnitID, UnitType;

-- 05_0.6 The daily weather classes follow their rules. Expected: all 0
--        (Sunny < 2 oktas, Cloudy > 6 oktas, strong >= 9 m/s, OptimalWeatherDay as defined, no Unknown days).
SELECT
    SUM(CASE WHEN SkyConditionOfDay = 'Sunny'  AND DailyCloudCover >= 2 THEN 1 ELSE 0 END) AS WrongSunny,
    SUM(CASE WHEN SkyConditionOfDay = 'Cloudy' AND DailyCloudCover <= 6 THEN 1 ELSE 0 END) AS WrongCloudy,
    SUM(CASE WHEN DailyWindSpeedCategory = 'strong' AND DailyWindSpeed < 9 THEN 1 ELSE 0 END) AS WrongStrongWind,
    SUM(CASE WHEN OptimalWeatherDay = 'Yes'
              AND NOT ((UnitType = 'Wind'  AND DailyWindSpeedCategory = 'strong')
                    OR (UnitType = 'Solar' AND SkyConditionOfDay = 'Sunny')) THEN 1 ELSE 0 END) AS WrongOptimalDay,
    SUM(CASE WHEN SkyConditionOfDay = 'Unknown' THEN 1 ELSE 0 END) AS UnknownDays
FROM dbo.FlatTable;
GO

-- =====================================================================================================
-- 06_0_flat_table.sql
-- =====================================================================================================
-- 06_0.1 The physical flat table exists on the partition scheme. Expected: FlatTablePhysical,
--        CCI_FlatTablePhysical (CLUSTERED COLUMNSTORE) on PS_EnergyProduction_DateKey.
SELECT i.name AS IndexName, i.type_desc, ds.name AS DataSpace, ds.type_desc AS DataSpaceType
FROM sys.indexes AS i
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
WHERE i.object_id = OBJECT_ID(N'dbo.FlatTablePhysical');

-- 06_0.2 The CCI is ordered by DateKey and partitioned by DateKey. Expected: DateKey with
--        column_store_order_ordinal = 1 and partition_ordinal = 1.
SELECT c.name AS ColumnName, ic.column_store_order_ordinal, ic.partition_ordinal
FROM sys.index_columns AS ic
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE ic.object_id = OBJECT_ID(N'dbo.FlatTablePhysical')
  AND ic.index_id = 1
  AND (ic.column_store_order_ordinal > 0 OR ic.partition_ordinal > 0);

-- 06_0.3 Rows per yearly partition. Expected: partition 2 = 311016 (loaded first), partition 3 = 354816 (the increment).
SELECT $PARTITION.PF_EnergyProduction_DateKey(DateKey) AS PartitionNumber,
       MIN(DateKey) AS FirstDateKey, MAX(DateKey) AS LastDateKey, COUNT(*) AS RowsCount
FROM dbo.FlatTablePhysical
GROUP BY $PARTITION.PF_EnergyProduction_DateKey(DateKey)
ORDER BY PartitionNumber;

-- 06_0.4 Rowgroups after the REORGANIZE of the 2025 increment. Expected: all COMPRESSED, no OPEN delta store.
SELECT partition_number, row_group_id, state_desc, total_rows
FROM sys.dm_db_column_store_row_group_physical_stats
WHERE object_id = OBJECT_ID(N'dbo.FlatTablePhysical')
ORDER BY partition_number, row_group_id;

-- 06_0.5 The table holds the same data as the view. Expected: 0 and 0 (no row differs in either direction).
WITH v AS (SELECT ProductionLogID, DateKey, [Hour], UnitID, ZoneName, OperationalStatus, AgeCategory, OlderUnit,
                  OldestWindTurbine, SkyConditionOfDay, DailyWindSpeedCategory, OptimalWeatherDay,
                  EnergyProduced, MaxPossibleEnergy
           FROM dbo.FlatTable),
     t AS (SELECT ProductionLogID, DateKey, [Hour], UnitID, ZoneName, OperationalStatus, AgeCategory, OlderUnit,
                  OldestWindTurbine, SkyConditionOfDay, DailyWindSpeedCategory, OptimalWeatherDay,
                  EnergyProduced, MaxPossibleEnergy
           FROM dbo.FlatTablePhysical)
SELECT (SELECT COUNT(*) FROM (SELECT * FROM v EXCEPT SELECT * FROM t) AS a) AS OnlyInView,
       (SELECT COUNT(*) FROM (SELECT * FROM t EXCEPT SELECT * FROM v) AS b) AS OnlyInTable;

-- 06_0.6 Storage of the columnstore compared with the fact. Expected: FlatTablePhysical only a few MB despite
--        50 columns (repeated texts compress well); 2 non-empty partitions each.
SELECT OBJECT_NAME(ps.object_id) AS TableName, ps.partition_number, ps.row_count,
       CAST(ps.used_page_count * 8 / 1024.0 AS DECIMAL(10,2)) AS UsedMB
FROM sys.dm_db_partition_stats AS ps
WHERE ps.object_id IN (OBJECT_ID(N'dbo.FlatTablePhysical'), OBJECT_ID(N'dbo.EnergyProduction'))
  AND ps.index_id = 1
  AND ps.row_count > 0
ORDER BY TableName, ps.partition_number;
GO
