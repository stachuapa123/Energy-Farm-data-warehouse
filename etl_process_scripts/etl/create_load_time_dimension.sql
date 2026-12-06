-- ETL: reference dimension Time (generated prior to the facts).  The 24 hours of a day. Idempotent: only the missing hours are added.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

DECLARE @TimeRows INT;
INSERT dbo.[Time] (TimeKey, [Hour], TimeOfDay)
SELECT h.Hr, h.Hr,
       CASE WHEN h.Hr <= 5  THEN 'night'
            WHEN h.Hr <= 11 THEN 'morning'
            WHEN h.Hr <= 17 THEN 'afternoon'
            ELSE 'evening' END
FROM (SELECT TOP (24) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS TINYINT) AS Hr FROM sys.all_objects) AS h
WHERE NOT EXISTS (SELECT 1 FROM dbo.[Time] AS t WHERE t.TimeKey = h.Hr)
ORDER BY h.Hr;
SET @TimeRows = @@ROWCOUNT;

SELECT 'DIM Time: hours added' AS Step, @TimeRows AS RowsAffected, (SELECT COUNT(*) FROM dbo.[Time]) AS RowsNow;
GO
