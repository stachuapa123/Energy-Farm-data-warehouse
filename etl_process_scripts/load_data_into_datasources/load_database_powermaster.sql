-- Loads one full snapshot of the generator (Data/T1 or Data/T2) into the EXISTING database PowerMaster.
-- The snapshots are full copies (not dumps of the changes), so the snapshot is merged: new rows are inserted and changed rows updated,
-- as the operational system would have done; nothing is deleted. All of it in ONE transaction: if anything fails PowerMaster is left
-- as it was. Loading the same snapshot twice changes nothing.
--
-- sqlcmd variable:  SourceDir   folder of the snapshot's PowerMaster CSV files as seen by the container (e.g. /dw_data/sources/T1/PowerMaster/)
-- Workarounds: the text columns of the #tables are COLLATE DATABASE_DEFAULT (#tables live in tempdb with the server collation, PowerMaster
-- is Polish_CI_AS); SQL Server for Linux accepts only CODEPAGE = 'RAW'.
USE PowerMaster;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DROP TABLE IF EXISTS #Manufacturer, #Zone, #Model, #Unit, #ProductionLog;
CREATE TABLE #Manufacturer (ManufacturerID INT NOT NULL PRIMARY KEY, ManufacturerName VARCHAR(50) COLLATE DATABASE_DEFAULT NOT NULL, Country VARCHAR(30) COLLATE DATABASE_DEFAULT NOT NULL);
CREATE TABLE #Zone (ZoneID INT NOT NULL PRIMARY KEY, ZoneName VARCHAR(15) COLLATE DATABASE_DEFAULT NOT NULL, AreaSizeSqm INT NOT NULL);
CREATE TABLE #Model (ModelID INT NOT NULL PRIMARY KEY, ManufacturerID INT NOT NULL, ModelName VARCHAR(50) COLLATE DATABASE_DEFAULT NOT NULL, UnitType VARCHAR(20) COLLATE DATABASE_DEFAULT NOT NULL,
                     ExpectedLifespanYears INT NOT NULL, MaxPowerCapacity DECIMAL(8,2) NOT NULL);
CREATE TABLE #Unit (UnitID VARCHAR(10) COLLATE DATABASE_DEFAULT NOT NULL PRIMARY KEY, ModelID INT NOT NULL, ZoneID INT NOT NULL, InstallationDate DATETIME NOT NULL);
CREATE TABLE #ProductionLog (ProductionLogID INT NOT NULL PRIMARY KEY, UnitID VARCHAR(10) COLLATE DATABASE_DEFAULT NOT NULL, LogDate DATETIME NOT NULL,
                             EnergyProduced DECIMAL(10,3) NOT NULL, OperationalStatus VARCHAR(15) COLLATE DATABASE_DEFAULT NOT NULL);

DECLARE @dir  NVARCHAR(400) = N'$(SourceDir)';
DECLARE @opts NVARCHAR(400) = N''' WITH (FORMAT = ''CSV'', FIRSTROW = 2, FIELDTERMINATOR = '','', ROWTERMINATOR = ''0x0a'', CODEPAGE = ''RAW'', TABLOCK);';
EXEC (N'BULK INSERT #Manufacturer  FROM ''' + @dir + N'Manufacturer.csv'  + @opts);
EXEC (N'BULK INSERT #Zone          FROM ''' + @dir + N'Zone.csv'          + @opts);
EXEC (N'BULK INSERT #Model         FROM ''' + @dir + N'Model.csv'         + @opts);
EXEC (N'BULK INSERT #Unit          FROM ''' + @dir + N'Unit.csv'          + @opts);
EXEC (N'BULK INSERT #ProductionLog FROM ''' + @dir + N'ProductionLog.csv' + @opts);

DECLARE @changes TABLE ([Table] VARCHAR(20) NOT NULL, [Action] NVARCHAR(10) NOT NULL);
DECLARE @newReadings INT = 0;

BEGIN TRY
    BEGIN TRANSACTION;

    SET IDENTITY_INSERT dbo.Manufacturer ON;
    MERGE dbo.Manufacturer AS t
    USING #Manufacturer AS s ON t.ManufacturerID = s.ManufacturerID
    WHEN MATCHED AND (t.ManufacturerName <> s.ManufacturerName OR t.Country <> s.Country) THEN
        UPDATE SET ManufacturerName = s.ManufacturerName, Country = s.Country
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (ManufacturerID, ManufacturerName, Country) VALUES (s.ManufacturerID, s.ManufacturerName, s.Country)
    OUTPUT 'Manufacturer', $action INTO @changes;
    SET IDENTITY_INSERT dbo.Manufacturer OFF;

    SET IDENTITY_INSERT dbo.Zone ON;
    MERGE dbo.Zone AS t
    USING #Zone AS s ON t.ZoneID = s.ZoneID
    WHEN MATCHED AND (t.ZoneName <> s.ZoneName OR t.AreaSizeSqm <> s.AreaSizeSqm) THEN
        UPDATE SET ZoneName = s.ZoneName, AreaSizeSqm = s.AreaSizeSqm
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (ZoneID, ZoneName, AreaSizeSqm) VALUES (s.ZoneID, s.ZoneName, s.AreaSizeSqm)
    OUTPUT 'Zone', $action INTO @changes;
    SET IDENTITY_INSERT dbo.Zone OFF;

    SET IDENTITY_INSERT dbo.Model ON;
    MERGE dbo.Model AS t
    USING #Model AS s ON t.ModelID = s.ModelID
    WHEN MATCHED AND (t.ManufacturerID <> s.ManufacturerID OR t.ModelName <> s.ModelName OR t.UnitType <> s.UnitType
                      OR t.ExpectedLifespanYears <> s.ExpectedLifespanYears OR t.MaxPowerCapacity <> s.MaxPowerCapacity) THEN
        UPDATE SET ManufacturerID = s.ManufacturerID, ModelName = s.ModelName, UnitType = s.UnitType,
                   ExpectedLifespanYears = s.ExpectedLifespanYears, MaxPowerCapacity = s.MaxPowerCapacity
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (ModelID, ManufacturerID, ModelName, UnitType, ExpectedLifespanYears, MaxPowerCapacity)
        VALUES (s.ModelID, s.ManufacturerID, s.ModelName, s.UnitType, s.ExpectedLifespanYears, s.MaxPowerCapacity)
    OUTPUT 'Model', $action INTO @changes;
    SET IDENTITY_INSERT dbo.Model OFF;

    MERGE dbo.Unit AS t
    USING #Unit AS s ON t.UnitID = s.UnitID
    WHEN MATCHED AND (t.ModelID <> s.ModelID OR t.ZoneID <> s.ZoneID OR t.InstallationDate <> s.InstallationDate) THEN
        UPDATE SET ModelID = s.ModelID, ZoneID = s.ZoneID, InstallationDate = s.InstallationDate
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (UnitID, ModelID, ZoneID, InstallationDate) VALUES (s.UnitID, s.ModelID, s.ZoneID, s.InstallationDate)
    OUTPUT 'Unit', $action INTO @changes;

    SET IDENTITY_INSERT dbo.ProductionLog ON;
    INSERT dbo.ProductionLog WITH (TABLOCK) (ProductionLogID, UnitID, LogDate, EnergyProduced, OperationalStatus)
    SELECT s.ProductionLogID, s.UnitID, s.LogDate, s.EnergyProduced, s.OperationalStatus
    FROM #ProductionLog AS s
    WHERE NOT EXISTS (SELECT 1 FROM dbo.ProductionLog AS t WHERE t.ProductionLogID = s.ProductionLogID)
    ORDER BY s.ProductionLogID;
    SET @newReadings = @@ROWCOUNT;
    SET IDENTITY_INSERT dbo.ProductionLog OFF;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

DROP TABLE IF EXISTS #Manufacturer, #Zone, #Model, #Unit, #ProductionLog;

SELECT t.[Table],
       CASE WHEN t.[Table] = 'ProductionLog' THEN @newReadings
            ELSE SUM(CASE WHEN c.[Action] = N'INSERT' THEN 1 ELSE 0 END) END AS RowsInserted,
       SUM(CASE WHEN c.[Action] = N'UPDATE' THEN 1 ELSE 0 END) AS RowsUpdated,
       MAX(t.RowsNow) AS RowsNow
FROM (VALUES ('Manufacturer', (SELECT COUNT(*) FROM dbo.Manufacturer)), ('Zone', (SELECT COUNT(*) FROM dbo.Zone)),
             ('Model', (SELECT COUNT(*) FROM dbo.Model)), ('Unit', (SELECT COUNT(*) FROM dbo.Unit)),
             ('ProductionLog', (SELECT COUNT(*) FROM dbo.ProductionLog))) AS t ([Table], RowsNow)
LEFT JOIN @changes AS c ON c.[Table] = t.[Table]
GROUP BY t.[Table]
ORDER BY MIN(CASE t.[Table] WHEN 'Manufacturer' THEN 1 WHEN 'Zone' THEN 2 WHEN 'Model' THEN 3 WHEN 'Unit' THEN 4 ELSE 5 END);
GO
