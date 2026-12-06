-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 02_0_extended_properties.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 02_0_extended_properties.sql
-- =====================================================================================================
-- 02_0.1 The helper procedure exists. Expected: 1 row dbo.SetDesc.
SELECT SCHEMA_NAME(schema_id) AS SchemaName, name AS ProcedureName, create_date
FROM sys.procedures
WHERE name = N'SetDesc';

-- 02_0.2 Number of descriptions. Expected: 64 = 7 table descriptions + 57 column descriptions.
SELECT COUNT(*) AS Descriptions,
       SUM(CASE WHEN ep.minor_id = 0 THEN 1 ELSE 0 END) AS TableDescriptions,
       SUM(CASE WHEN ep.minor_id > 0 THEN 1 ELSE 0 END) AS ColumnDescriptions
FROM sys.extended_properties AS ep
JOIN sys.tables AS t ON t.object_id = ep.major_id
WHERE ep.class = 1 AND ep.name = N'MS_Description';

-- 02_0.3 Every table has a description. Expected: 7 rows, none NULL.
SELECT t.name AS TableName, CAST(ep.value AS NVARCHAR(400)) AS TableDescription
FROM sys.tables AS t
LEFT JOIN sys.extended_properties AS ep
       ON ep.class = 1 AND ep.major_id = t.object_id AND ep.minor_id = 0 AND ep.name = N'MS_Description'
WHERE t.name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
ORDER BY t.name;

-- 02_0.4 Described columns per table. Expected: Described = Columns for every table.
SELECT t.name AS TableName,
       COUNT(c.column_id) AS Columns,
       COUNT(ep.major_id) AS Described
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
LEFT JOIN sys.extended_properties AS ep
       ON ep.class = 1 AND ep.major_id = c.object_id AND ep.minor_id = c.column_id AND ep.name = N'MS_Description'
WHERE t.name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
GROUP BY t.name
ORDER BY t.name;

-- 02_0.5 Columns without a description. Expected: 0 rows.
SELECT t.name AS TableName, c.name AS ColumnName
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time', N'EnergyProduction')
  AND NOT EXISTS (SELECT 1 FROM sys.extended_properties AS ep
                  WHERE ep.class = 1 AND ep.major_id = c.object_id AND ep.minor_id = c.column_id
                    AND ep.name = N'MS_Description');

-- 02_0.6 The descriptions of the fact table, as SSMS shows them. Expected: 15 rows with readable texts.
SELECT c.name AS ColumnName, CAST(ep.value AS NVARCHAR(400)) AS ColumnDescription
FROM sys.columns AS c
JOIN sys.extended_properties AS ep
  ON ep.class = 1 AND ep.major_id = c.object_id AND ep.minor_id = c.column_id AND ep.name = N'MS_Description'
WHERE c.object_id = OBJECT_ID(N'dbo.EnergyProduction')
ORDER BY c.column_id;
GO
