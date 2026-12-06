-- ETL: ENABLE the constraints of the dimension tables again and validate the loaded rows.
-- WITH CHECK makes the constraints trusted (the optimizer can rely on them). Counterpart: disable_constraints_dimensions.sql.
-- Run it after the keys are created (create_clustered_indexes_dimensions.sql) and the indexes are rebuilt.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name) + N' WITH CHECK CHECK CONSTRAINT ALL;' + CHAR(10)
FROM sys.objects AS o
WHERE o.type = 'U' AND SCHEMA_NAME(o.schema_id) = 'dbo' AND o.name IN (N'Unit', N'Zone', N'Status', N'Weather', N'Date', N'Time');

EXEC (@sql);
GO
