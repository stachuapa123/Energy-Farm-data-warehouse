-- ETL: ENABLE the constraints of the fact table again and validate the loaded rows.
-- WITH CHECK makes the constraints trusted (the optimizer can rely on them). Counterpart: disable_constraints_facts.sql.
-- Run it after the keys / foreign keys are created (create_foreign_keys_facts.sql) and the indexes are rebuilt.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name) + N' WITH CHECK CHECK CONSTRAINT ALL;' + CHAR(10)
FROM sys.objects AS o
WHERE o.type = 'U' AND SCHEMA_NAME(o.schema_id) = 'dbo' AND o.name = N'EnergyProduction';

EXEC (@sql);
GO
