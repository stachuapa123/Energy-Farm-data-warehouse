-- ETL: reference dimension Date (generated prior to the facts).  Idempotent: only the missing days are added.
--   Every calendar day from 1 Jan of the year of the earliest reading to 31 Dec of the year of the latest reading
--   (PowerMaster.dbo.ProductionLog, read through the linked server POWERSRC). DayOfWeekNo: Monday = 1 ... Sunday = 7.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    THROW 50020, 'The linked server POWERSRC does not exist - run the step link_source (create_link_to_data_source.sql) first.', 1;

DECLARE @From DATE, @To DATE, @DateRows INT;
SELECT @From = DATEFROMPARTS(YEAR(FirstReading), 1, 1),
       @To   = DATEFROMPARTS(YEAR(LastReading), 12, 31)
FROM OPENQUERY(POWERSRC, 'SELECT MIN(LogDate) AS FirstReading, MAX(LogDate) AS LastReading FROM PowerMaster.dbo.ProductionLog');

IF @From IS NULL
BEGIN
    SELECT 'DIM Date: no readings in PowerMaster - nothing to add' AS Step;
    RETURN;
END;

;WITH Days AS (
    SELECT TOP (DATEDIFF(DAY, @From, @To) + 1)
           DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, @From) AS D
    FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b
)
INSERT dbo.[Date] (DateKey, [Date], [Year], QuarterNo, [Month], MonthNo, DayOfWeek, DayOfWeekNo, Season)
SELECT CONVERT(INT, CONVERT(CHAR(8), d.D, 112)),
       d.D,
       YEAR(d.D),
       DATEPART(QUARTER, d.D),
       CHOOSE(MONTH(d.D), 'January','February','March','April','May','June','July','August','September','October','November','December'),
       MONTH(d.D),
       CHOOSE(w.No, 'Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'),
       w.No,
       CASE WHEN md.MD BETWEEN 321 AND 620  THEN 'Spring'
            WHEN md.MD BETWEEN 621 AND 922  THEN 'Summer'
            WHEN md.MD BETWEEN 923 AND 1220 THEN 'Autumn'
            ELSE 'Winter' END
FROM Days AS d
CROSS APPLY (SELECT DATEDIFF(DAY, '19000101', d.D) % 7 + 1 AS No) AS w          -- 1900-01-01 was a Monday
CROSS APPLY (SELECT MONTH(d.D) * 100 + DAY(d.D) AS MD) AS md
WHERE NOT EXISTS (SELECT 1 FROM dbo.[Date] AS x WHERE x.[Date] = d.D)
ORDER BY d.D;
SET @DateRows = @@ROWCOUNT;

SELECT 'DIM Date: days added' AS Step, @DateRows AS RowsAffected, @From AS DateFrom, @To AS DateTo,
       (SELECT COUNT(*) FROM dbo.[Date]) AS RowsNow;
GO
