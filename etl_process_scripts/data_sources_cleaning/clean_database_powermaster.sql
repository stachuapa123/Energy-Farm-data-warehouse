-- Removes ALL DATA from the source database PowerMaster. The database and its tables stay.
-- Rows are deleted in the order of the foreign keys (children first) inside one transaction: if anything fails nothing is deleted.
USE PowerMaster;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRANSACTION;
DELETE FROM dbo.ProductionLog;
DELETE FROM dbo.Unit;
DELETE FROM dbo.Model;
DELETE FROM dbo.Zone;
DELETE FROM dbo.Manufacturer;
COMMIT TRANSACTION;

SELECT 'Manufacturer' AS [Table], COUNT(*) AS [Rows] FROM dbo.Manufacturer
UNION ALL SELECT 'Model', COUNT(*) FROM dbo.Model
UNION ALL SELECT 'Zone', COUNT(*) FROM dbo.Zone
UNION ALL SELECT 'Unit', COUNT(*) FROM dbo.Unit
UNION ALL SELECT 'ProductionLog', COUNT(*) FROM dbo.ProductionLog;
GO
