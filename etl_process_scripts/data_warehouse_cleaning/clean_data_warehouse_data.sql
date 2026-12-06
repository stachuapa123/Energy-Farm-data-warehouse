-- Removes ALL DATA from the data warehouse (EcoVoltDW or EcoVoltDW_Part). The tables, indexes (also the columnstore indexes),
-- partition scheme, constraints, views and descriptions stay as they are; identity columns start from their seed again.
--
-- TRUNCATE TABLE is not allowed on a table that is referenced by a foreign key, so inside one transaction:
--   1. the definitions of all foreign keys are saved and the keys are dropped,
--   2. every user table is truncated (the fact table, the dimensions, the flat table); leftover temporary tables (temp_*) are dropped,
--   3. the foreign keys are created again (WITH CHECK, the tables are empty so they are trusted).
-- If anything fails the transaction is rolled back and the warehouse is left unchanged.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @drop NVARCHAR(MAX) = N'', @truncate NVARCHAR(MAX) = N'', @create NVARCHAR(MAX) = N'';

SELECT @drop += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(po.schema_id)) + N'.' + QUOTENAME(po.name)
              + N' DROP CONSTRAINT ' + QUOTENAME(fk.name) + N';' + CHAR(10),
       @create += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(po.schema_id)) + N'.' + QUOTENAME(po.name)
              + N' WITH CHECK ADD CONSTRAINT ' + QUOTENAME(fk.name)
              + N' FOREIGN KEY (' + c.ParentCols + N') REFERENCES ' + QUOTENAME(SCHEMA_NAME(ro.schema_id)) + N'.' + QUOTENAME(ro.name)
              + N' (' + c.RefCols + N');' + CHAR(10)
FROM sys.foreign_keys AS fk
JOIN sys.objects AS po ON po.object_id = fk.parent_object_id
JOIN sys.objects AS ro ON ro.object_id = fk.referenced_object_id
CROSS APPLY (SELECT STRING_AGG(QUOTENAME(pc.name), N', ') WITHIN GROUP (ORDER BY fkc.constraint_column_id) AS ParentCols,
                    STRING_AGG(QUOTENAME(rc.name), N', ') WITHIN GROUP (ORDER BY fkc.constraint_column_id) AS RefCols
             FROM sys.foreign_key_columns AS fkc
             JOIN sys.columns AS pc ON pc.object_id = fkc.parent_object_id AND pc.column_id = fkc.parent_column_id
             JOIN sys.columns AS rc ON rc.object_id = fkc.referenced_object_id AND rc.column_id = fkc.referenced_column_id
             WHERE fkc.constraint_object_id = fk.object_id) AS c;

SELECT @truncate += N'TRUNCATE TABLE ' + QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name) + N';' + CHAR(10)
FROM sys.objects AS o
WHERE o.type = 'U' AND o.is_ms_shipped = 0 AND o.name NOT LIKE N'temp[_]%';

-- temporary tables left by an ETL run (--keep-temporary-tables) are dropped, not truncated
DECLARE @droptemp NVARCHAR(MAX) = N'';
SELECT @droptemp += N'DROP TABLE ' + QUOTENAME(SCHEMA_NAME(schema_id)) + N'.' + QUOTENAME(name) + N';' + CHAR(10)
FROM sys.tables WHERE name LIKE N'temp[_]%';

BEGIN TRY
    BEGIN TRANSACTION;
    EXEC (@drop);
    EXEC (@truncate);
    EXEC (@droptemp);
    EXEC (@create);
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT o.name AS TableName, SUM(CASE WHEN p.index_id IN (0, 1) THEN p.rows ELSE 0 END) AS [Rows]
FROM sys.objects AS o
JOIN sys.partitions AS p ON p.object_id = o.object_id
WHERE o.type = 'U' AND o.is_ms_shipped = 0 AND o.name NOT LIKE N'temp[_]%'
GROUP BY o.name
ORDER BY o.name;
GO
