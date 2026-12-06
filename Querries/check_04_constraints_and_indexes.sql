-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 04_0_dimensions_constraints_and_indexes.sql, 04_0_facts_constraints_and_indexes.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 04_0_dimensions_constraints_and_indexes.sql
-- =====================================================================================================
-- 04_0d.1 Primary keys of the dimensions. Expected: 6 rows PK_Date, PK_Status, PK_Time, PK_Unit, PK_Weather, PK_Zone (CLUSTERED).
SELECT kc.name AS PrimaryKey, OBJECT_NAME(kc.parent_object_id) AS TableName, i.type_desc
FROM sys.key_constraints AS kc
JOIN sys.indexes AS i ON i.object_id = kc.parent_object_id AND i.index_id = kc.unique_index_id
WHERE kc.type = 'PK'
  AND OBJECT_NAME(kc.parent_object_id) <> N'EnergyProduction'
ORDER BY TableName;

-- 04_0d.2 Business key indexes. Expected: UX_Date_Date, UX_Status_OperationalStatus, UX_Time_Hour, UX_Weather_Categories,
--         IX_Unit_UnitID_ValidFrom, IX_Zone_ZoneID_ValidFrom, UX_Unit_UnitID_Current and UX_Zone_ZoneID_Current
--         (the last two filtered: ([IsCurrent]=(1))); all is_disabled = 0 after the rebuild section.
SELECT OBJECT_NAME(object_id) AS TableName, name AS IndexName, is_unique, has_filter, filter_definition, is_disabled
FROM sys.indexes
WHERE OBJECT_NAME(object_id) IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time')
  AND type_desc = 'NONCLUSTERED'
  AND is_primary_key = 0
ORDER BY TableName, IndexName;

-- 04_0d.3 Columns of the business key indexes (key / included). Expected e.g. IX_Unit_UnitID_ValidFrom: UnitID, ValidFrom
--         as keys and ValidTo, MaxPowerCapacity included; UX_Weather_Categories: the 5 category columns.
SELECT OBJECT_NAME(ic.object_id) AS TableName, i.name AS IndexName, c.name AS ColumnName,
       ic.key_ordinal, ic.is_included_column
FROM sys.index_columns AS ic
JOIN sys.indexes AS i ON i.object_id = ic.object_id AND i.index_id = ic.index_id
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE OBJECT_NAME(ic.object_id) IN (N'Unit', N'Zone', N'Weather')
  AND i.type_desc = 'NONCLUSTERED'
ORDER BY TableName, IndexName, ic.is_included_column, ic.key_ordinal;

-- 04_0d.4 The filtered unique indexes hold: one current version per business key. Expected: 0 rows.
SELECT 'Unit' AS Dimension, UnitID AS BusinessKey, SUM(CAST(IsCurrent AS INT)) AS CurrentVersions
FROM dbo.Unit GROUP BY UnitID HAVING SUM(CAST(IsCurrent AS INT)) <> 1
UNION ALL
SELECT 'Zone', CAST(ZoneID AS VARCHAR(10)), SUM(CAST(IsCurrent AS INT))
FROM dbo.Zone GROUP BY ZoneID HAVING SUM(CAST(IsCurrent AS INT)) <> 1;

-- 04_0d.5 The dimensions are not partitioned (small tables on PRIMARY). Expected: every dimension index on PRIMARY, ROWS_FILEGROUP.
SELECT OBJECT_NAME(i.object_id) AS TableName, i.name AS IndexName, ds.name AS DataSpace, ds.type_desc AS DataSpaceType
FROM sys.indexes AS i
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
WHERE OBJECT_NAME(i.object_id) IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time')
ORDER BY TableName, i.index_id;

-- 04_0d.6 Size of the dimension indexes. Expected: small numbers (Weather and Date the largest, a few pages each).
SELECT OBJECT_NAME(ps.object_id) AS TableName, i.name AS IndexName, ps.row_count, ps.used_page_count
FROM sys.dm_db_partition_stats AS ps
JOIN sys.indexes AS i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
WHERE OBJECT_NAME(ps.object_id) IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time')
ORDER BY TableName, i.index_id;
GO

-- =====================================================================================================
-- 04_0_facts_constraints_and_indexes.sql
-- =====================================================================================================
-- 04_0f.1 All indexes of the fact table. Expected: CCI_EnergyProduction (CLUSTERED COLUMNSTORE), PK_EnergyProduction,
--         UX_EnergyProduction_ProductionLogID, IX_EnergyProduction_UnitKey / _ZoneKey / _WeatherKey (NONCLUSTERED);
--         all on PS_EnergyProduction_DateKey (aligned) and is_disabled = 0 after the rebuild section.
SELECT i.name AS IndexName, i.type_desc, i.is_unique, i.is_primary_key, i.is_disabled,
       ds.name AS DataSpace, ds.type_desc AS DataSpaceType
FROM sys.indexes AS i
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
WHERE i.object_id = OBJECT_ID(N'dbo.EnergyProduction')
ORDER BY i.index_id;

-- 04_0f.2 Aligned unique indexes contain the partitioning column. Expected: PK_EnergyProduction = (EnergyProductionID, DateKey),
--         UX_EnergyProduction_ProductionLogID = (ProductionLogID, DateKey).
SELECT i.name AS IndexName, c.name AS ColumnName, ic.key_ordinal
FROM sys.indexes AS i
JOIN sys.index_columns AS ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns AS c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND i.is_unique = 1
  AND ic.key_ordinal > 0
ORDER BY i.name, ic.key_ordinal;

-- 04_0f.3 Foreign keys of the fact. Expected: 6 rows (Date, Time, Unit, Zone, Status, Weather), is_disabled = 0 and
--         is_not_trusted = 0 after the re-enable section (WITH CHECK CHECK CONSTRAINT ALL).
SELECT fk.name AS ForeignKey, OBJECT_NAME(fk.referenced_object_id) AS ReferencedTable,
       fk.is_disabled, fk.is_not_trusted
FROM sys.foreign_keys AS fk
WHERE fk.parent_object_id = OBJECT_ID(N'dbo.EnergyProduction')
ORDER BY fk.name;

-- 04_0f.4 Columnstore rowgroups. Expected: only COMPRESSED rowgroups (no OPEN delta stores after REORGANIZE),
--         partition 2 with 311016 rows and partition 3 with 354816 rows in total.
SELECT partition_number, row_group_id, state_desc, total_rows, deleted_rows, trim_reason_desc
FROM sys.dm_db_column_store_row_group_physical_stats
WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction')
ORDER BY partition_number, row_group_id;

-- 04_0f.5 Segment metadata of DateKey: each partition's segments cover only its own year (min/max are the
--         encoded values of the segment). Expected: one or more segments per partition 2 and 3.
SELECT p.partition_number, s.segment_id, s.row_count, s.min_data_id, s.max_data_id
FROM sys.column_store_segments AS s
JOIN sys.partitions AS p ON p.hobt_id = s.hobt_id
JOIN sys.columns    AS c ON c.object_id = p.object_id AND c.column_id = s.column_id
WHERE p.object_id = OBJECT_ID(N'dbo.EnergyProduction')
  AND c.name = N'DateKey'
ORDER BY p.partition_number, s.segment_id;

-- 04_0f.6 The unique index really prevents duplicates. Expected: 0 rows (no ProductionLogID loaded twice).
SELECT ProductionLogID, COUNT(*) AS Occurrences
FROM dbo.EnergyProduction
GROUP BY ProductionLogID
HAVING COUNT(*) > 1;
GO
