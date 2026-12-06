-- ETL load: dimension Zone (SCD2).  One row per version of a zone (ZoneName, AreaSizeSqm).
-- Source: PowerMaster.dbo.Zone, read directly through the linked server POWERSRC. Target: EcoVoltDW.dbo.Zone.
-- A new zone gets its first version from 1900-01-01; a changed zone has its current version closed and a new one inserted.
--
-- The change date: PowerMaster keeps no history and no date of a change. A change found now happened after the last reading already
-- in the warehouse and is in force for every new reading, so @ChangeDate = the time of the earliest reading of PowerMaster that is not
-- in EnergyProduction yet (2025-01-01 00:00 for T2); with no new readings, one hour after the latest reading.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @ChangeDate DATETIME, @new INT, @closed INT, @versions INT;

IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    THROW 50020, 'The linked server POWERSRC does not exist - run the step link_source (create_link_to_data_source.sql) first.', 1;

-- the earliest reading that is not in the warehouse yet
SELECT @ChangeDate = MIN(p.LogDate)
FROM OPENQUERY(POWERSRC, 'SELECT ProductionLogID, LogDate FROM PowerMaster.dbo.ProductionLog') AS p
WHERE NOT EXISTS (SELECT 1 FROM dbo.EnergyProduction AS f WHERE f.ProductionLogID = p.ProductionLogID);
IF @ChangeDate IS NULL
    SELECT @ChangeDate = DATEADD(HOUR, 1, LastReading)
    FROM OPENQUERY(POWERSRC, 'SELECT MAX(LogDate) AS LastReading FROM PowerMaster.dbo.ProductionLog');
IF @ChangeDate IS NULL
    SET @ChangeDate = CAST(SYSUTCDATETIME() AS DATETIME);

DROP TABLE IF EXISTS dbo.temp_ZoneSource;
CREATE TABLE dbo.temp_ZoneSource (ZoneID INT NOT NULL PRIMARY KEY, ZoneName VARCHAR(15) NOT NULL, AreaSizeSqm INT NOT NULL);
INSERT dbo.temp_ZoneSource (ZoneID, ZoneName, AreaSizeSqm)
SELECT ZoneID, ZoneName COLLATE DATABASE_DEFAULT, AreaSizeSqm
FROM POWERSRC.PowerMaster.dbo.Zone;

DECLARE @changed TABLE (ZoneKey INT NOT NULL PRIMARY KEY, ZoneID INT NOT NULL);

BEGIN TRY
    BEGIN TRANSACTION;

    -- current versions whose attributes changed in the source
    INSERT @changed (ZoneKey, ZoneID)
    SELECT z.ZoneKey, z.ZoneID
    FROM dbo.Zone AS z
    JOIN dbo.temp_ZoneSource AS s ON s.ZoneID = z.ZoneID
    WHERE z.IsCurrent = 1
      AND (z.ZoneName <> s.ZoneName OR z.AreaSizeSqm <> s.AreaSizeSqm);

    IF EXISTS (SELECT 1 FROM @changed AS c JOIN dbo.Zone AS z ON z.ZoneKey = c.ZoneKey WHERE z.ValidFrom >= @ChangeDate)
        THROW 50021, 'A changed zone version would start before its current version - the change date is not after the version start.', 1;

    -- 1. close the changed versions
    UPDATE z SET ValidTo = @ChangeDate, IsCurrent = 0
    FROM dbo.Zone AS z
    JOIN @changed AS c ON c.ZoneKey = z.ZoneKey;
    SET @closed = @@ROWCOUNT;

    -- 2. the new versions of the changed zones
    INSERT dbo.Zone (ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent)
    SELECT s.ZoneID, s.ZoneName, s.AreaSizeSqm, @ChangeDate, '99991231', 1
    FROM dbo.temp_ZoneSource AS s
    JOIN @changed AS c ON c.ZoneID = s.ZoneID
    ORDER BY s.ZoneID;
    SET @versions = @@ROWCOUNT;

    -- 3. zones that are new to the warehouse
    INSERT dbo.Zone (ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent)
    SELECT s.ZoneID, s.ZoneName, s.AreaSizeSqm, '19000101', '99991231', 1
    FROM dbo.temp_ZoneSource AS s
    WHERE NOT EXISTS (SELECT 1 FROM dbo.Zone AS z WHERE z.ZoneID = s.ZoneID)
    ORDER BY s.ZoneID;
    SET @new = @@ROWCOUNT;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT 'DIM Zone (SCD2)' AS Step, @new AS NewZones, @closed AS VersionsClosed, @versions AS NewVersionsOfChangedZones,
       CASE WHEN @closed > 0 THEN @ChangeDate END AS ChangeDate, (SELECT COUNT(*) FROM dbo.Zone) AS RowsNow;

IF '$(KeepTemporary)' = '0'
    DROP TABLE IF EXISTS dbo.temp_ZoneSource;
GO
