-- ETL: reference dimension Status (generated prior to the facts).  The three statuses of the design (Operating, Fault, Maintenance).
-- Idempotent: only the missing statuses are added. A status of PowerMaster (read through POWERSRC) that is not in the dimension stops the ETL.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

DECLARE @StatusRows INT;
INSERT dbo.Status (OperationalStatus, IsOperating)
SELECT s.OperationalStatus, s.IsOperating
FROM (VALUES (1, 'Operating', 1), (2, 'Fault', 0), (3, 'Maintenance', 0)) AS s (Ord, OperationalStatus, IsOperating)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Status AS x WHERE x.OperationalStatus = s.OperationalStatus)
ORDER BY s.Ord;
SET @StatusRows = @@ROWCOUNT;

IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    THROW 50020, 'The linked server POWERSRC does not exist - run the step link_source (create_link_to_data_source.sql) first.', 1;

-- the statuses used in the source
IF EXISTS (SELECT 1 FROM OPENQUERY(POWERSRC, 'SELECT DISTINCT OperationalStatus FROM PowerMaster.dbo.ProductionLog') AS p
           WHERE NOT EXISTS (SELECT 1 FROM dbo.Status AS s WHERE s.OperationalStatus = p.OperationalStatus COLLATE DATABASE_DEFAULT))
    THROW 50011, 'PowerMaster.dbo.ProductionLog contains an OperationalStatus that is not in the Status dimension.', 1;

SELECT 'DIM Status: statuses added' AS Step, @StatusRows AS RowsAffected, (SELECT COUNT(*) FROM dbo.Status) AS RowsNow;
GO
