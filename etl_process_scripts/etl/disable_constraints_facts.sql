-- ETL: DISABLE the constraints and the nonclustered indexes of the fact table before it is loaded.
--   * foreign keys and check constraints -> NOCHECK (validated again by enable_constraints_facts.sql)
--   * every nonclustered rowstore index -> DISABLE (rebuilt afterwards by create_nonclustered_indexes_facts.sql)
-- The clustered columnstore index and the primary key stay. Works on whatever exists.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name) + N' NOCHECK CONSTRAINT ALL;' + CHAR(10)
FROM sys.objects AS o
WHERE o.type = 'U' AND SCHEMA_NAME(o.schema_id) = 'dbo' AND o.name = N'EnergyProduction';

SELECT @sql += N'ALTER INDEX ' + QUOTENAME(i.name) + N' ON ' + QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name) + N' DISABLE;' + CHAR(10)
FROM sys.indexes AS i
JOIN sys.objects AS o ON o.object_id = i.object_id
WHERE o.type = 'U' AND SCHEMA_NAME(o.schema_id) = 'dbo' AND o.name = N'EnergyProduction'
  AND i.type = 2 AND i.is_primary_key = 0 AND i.is_unique_constraint = 0 AND i.is_disabled = 0;

EXEC (@sql);
GO
