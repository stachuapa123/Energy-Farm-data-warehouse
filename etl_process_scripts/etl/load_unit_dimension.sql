-- ETL load: dimension Unit (SCD2).  One row per version of a unit together with its model and manufacturer.
-- Source: PowerMaster.dbo.Unit + Model + Manufacturer, read directly through the linked server POWERSRC. Target: EcoVoltDW.dbo.Unit.
-- A new unit gets its first version from its InstallationDateTime; a change of any attribute (in the sample data: the manufacturer
-- Siemens Gamesa, Spain -> Siemens Energy, Germany) closes the current version and inserts a new one from @ChangeDate
-- (the same change date as in load_zone_dimension.sql).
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

DROP TABLE IF EXISTS dbo.temp_UnitSource;
CREATE TABLE dbo.temp_UnitSource (
    UnitID                 VARCHAR(10)   NOT NULL PRIMARY KEY,
    ManufacturerID         INT           NOT NULL,
    ManufacturerName       VARCHAR(50)   NOT NULL,
    ManufacturerCountry    VARCHAR(30)   NOT NULL,
    ModelID                INT           NOT NULL,
    ModelName              VARCHAR(50)   NOT NULL,
    UnitType               VARCHAR(20)   NOT NULL,
    MaxPowerCapacity       DECIMAL(8,2)  NOT NULL,
    InstallationDateTime   DATETIME      NOT NULL,
    ExpectedLifespanYears  INT           NOT NULL
);
INSERT dbo.temp_UnitSource (UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType,
                            MaxPowerCapacity, InstallationDateTime, ExpectedLifespanYears)
SELECT u.UnitID COLLATE DATABASE_DEFAULT, mf.ManufacturerID, mf.ManufacturerName COLLATE DATABASE_DEFAULT, mf.Country COLLATE DATABASE_DEFAULT,
       m.ModelID, m.ModelName COLLATE DATABASE_DEFAULT, m.UnitType COLLATE DATABASE_DEFAULT,
       m.MaxPowerCapacity, u.InstallationDate, m.ExpectedLifespanYears
FROM POWERSRC.PowerMaster.dbo.Unit AS u
JOIN POWERSRC.PowerMaster.dbo.Model AS m ON m.ModelID = u.ModelID
JOIN POWERSRC.PowerMaster.dbo.Manufacturer AS mf ON mf.ManufacturerID = m.ManufacturerID;

DECLARE @changed TABLE (UnitKey INT NOT NULL PRIMARY KEY, UnitID VARCHAR(10) NOT NULL);

BEGIN TRY
    BEGIN TRANSACTION;

    -- current versions whose attributes changed in the source
    INSERT @changed (UnitKey, UnitID)
    SELECT u.UnitKey, u.UnitID
    FROM dbo.Unit AS u
    JOIN dbo.temp_UnitSource AS s ON s.UnitID = u.UnitID
    WHERE u.IsCurrent = 1
      AND EXISTS (SELECT s.ManufacturerID, s.ManufacturerName, s.ManufacturerCountry, s.ModelID, s.ModelName, s.UnitType,
                         s.MaxPowerCapacity, s.InstallationDateTime, s.ExpectedLifespanYears
                  EXCEPT
                  SELECT u.ManufacturerID, u.ManufacturerName, u.ManufacturerCountry, u.ModelID, u.ModelName, u.UnitType,
                         u.MaxPowerCapacity, u.InstallationDateTime, u.ExpectedLifespanYears);

    IF EXISTS (SELECT 1 FROM @changed AS c JOIN dbo.Unit AS u ON u.UnitKey = c.UnitKey WHERE u.ValidFrom >= @ChangeDate)
        THROW 50022, 'A changed unit version would start before its current version - the change date is not after the version start.', 1;

    -- 1. close the changed versions
    UPDATE u SET ValidTo = @ChangeDate, IsCurrent = 0
    FROM dbo.Unit AS u
    JOIN @changed AS c ON c.UnitKey = u.UnitKey;
    SET @closed = @@ROWCOUNT;

    -- 2. the new versions of the changed units
    INSERT dbo.Unit (UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType,
                     MaxPowerCapacity, InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent)
    SELECT s.UnitID, s.ManufacturerID, s.ManufacturerName, s.ManufacturerCountry, s.ModelID, s.ModelName, s.UnitType,
           s.MaxPowerCapacity, s.InstallationDateTime, s.ExpectedLifespanYears, @ChangeDate, '99991231', 1
    FROM dbo.temp_UnitSource AS s
    JOIN @changed AS c ON c.UnitID = s.UnitID
    ORDER BY s.UnitID;
    SET @versions = @@ROWCOUNT;

    -- 3. units that are new to the warehouse
    INSERT dbo.Unit (UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType,
                     MaxPowerCapacity, InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent)
    SELECT s.UnitID, s.ManufacturerID, s.ManufacturerName, s.ManufacturerCountry, s.ModelID, s.ModelName, s.UnitType,
           s.MaxPowerCapacity, s.InstallationDateTime, s.ExpectedLifespanYears, s.InstallationDateTime, '99991231', 1
    FROM dbo.temp_UnitSource AS s
    WHERE NOT EXISTS (SELECT 1 FROM dbo.Unit AS u WHERE u.UnitID = s.UnitID)
    ORDER BY s.UnitID;
    SET @new = @@ROWCOUNT;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT 'DIM Unit (SCD2)' AS Step, @new AS NewUnits, @closed AS VersionsClosed, @versions AS NewVersionsOfChangedUnits,
       CASE WHEN @closed > 0 THEN @ChangeDate END AS ChangeDate, (SELECT COUNT(*) FROM dbo.Unit) AS RowsNow;

IF '$(KeepTemporary)' = '0'
    DROP TABLE IF EXISTS dbo.temp_UnitSource;
GO
