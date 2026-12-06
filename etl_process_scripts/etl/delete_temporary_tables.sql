-- ETL: removes ALL temporary objects of the ETL from the warehouse: every table whose name starts with "temp_".
--
-- Why a separate script: most load scripts drop their own temporary tables at their end. dbo.temp_Weather (the weather CSV, created by
-- create_load_temporary_tables_from_data_sources.sql) is read by load_energy_production_fact.sql, so no single load script can drop it.
-- The tables of any step that was interrupted by an error are removed here too.
--
-- 02_ETL.py runs this script as the last step; with --keep-temporary-tables it does not (and tells the other scripts to keep theirs).
-- It never touches any table without the prefix temp_. The warehouse tables are not modified.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

DECLARE @sql NVARCHAR(MAX) = N'', @n INT;

SELECT @sql += N'DROP TABLE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';' + CHAR(10)
FROM sys.tables
WHERE name LIKE N'temp[_]%';
SET @n = @@ROWCOUNT;
EXEC (@sql);

SELECT 'temporary tables dropped' AS Step, @n AS [Count],
       (SELECT COUNT(*) FROM sys.tables WHERE name LIKE N'temp[_]%') AS TemporaryTablesLeft;
GO
