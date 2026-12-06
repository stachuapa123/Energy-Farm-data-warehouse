-- ETL load: fact EnergyProduction.  One row per reading of ProductionLog that is not yet in the warehouse (by ProductionLogID).
-- Sources: PowerMaster, read through the linked server POWERSRC (OPENQUERY makes the source server join ProductionLog and Unit
-- in one query), and dbo.temp_Weather (extract step). Target: EcoVoltDW.dbo.EnergyProduction. Needs ALL dimensions loaded.
-- The surrogate keys are looked up in the dimensions; Unit / Zone: the version valid at the reading. If any key cannot be
-- resolved the whole load is rolled back. A reading without weather gets the "unknown" member 0 and NULL measurements.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    THROW 50020, 'The linked server POWERSRC does not exist - run the step link_source (create_link_to_data_source.sql) first.', 1;
IF OBJECT_ID(N'dbo.temp_Weather') IS NULL
    THROW 50030, 'dbo.temp_Weather not found - run the step extract (create_load_temporary_tables_from_data_sources.sql) first.', 1;

DECLARE @expected INT, @n INT, @noWeather INT;

-- ---------------------------------------------------------------- the new readings
DROP TABLE IF EXISTS dbo.temp_NewReading;
CREATE TABLE dbo.temp_NewReading (
    ProductionLogID    INT            NOT NULL PRIMARY KEY,
    UnitID             VARCHAR(10)    NOT NULL,
    ZoneID             INT            NOT NULL,
    LogDate            DATETIME       NOT NULL,
    EnergyProduced     DECIMAL(10,3)  NOT NULL,
    OperationalStatus  VARCHAR(15)    NOT NULL
);
INSERT dbo.temp_NewReading WITH (TABLOCK) (ProductionLogID, UnitID, ZoneID, LogDate, EnergyProduced, OperationalStatus)
SELECT p.ProductionLogID, p.UnitID COLLATE DATABASE_DEFAULT, p.ZoneID, p.LogDate, p.EnergyProduced, p.OperationalStatus COLLATE DATABASE_DEFAULT
FROM OPENQUERY(POWERSRC, 'SELECT p.ProductionLogID, p.UnitID, u.ZoneID, p.LogDate, p.EnergyProduced, p.OperationalStatus
                          FROM PowerMaster.dbo.ProductionLog AS p JOIN PowerMaster.dbo.Unit AS u ON u.UnitID = p.UnitID') AS p
WHERE NOT EXISTS (SELECT 1 FROM dbo.EnergyProduction AS f WHERE f.ProductionLogID = p.ProductionLogID);
SET @expected = @@ROWCOUNT;

SELECT @noWeather = COUNT(*)
FROM dbo.temp_NewReading AS r
WHERE NOT EXISTS (SELECT 1 FROM dbo.temp_Weather AS w WHERE w.ZoneID = r.ZoneID AND w.ReadingTime = r.LogDate);

BEGIN TRY
    BEGIN TRANSACTION;

    -- the first version of a unit / zone is treated as open to the past (a reading logged before the recorded installation
    -- time still finds its unit); otherwise the version with ValidFrom <= LogDate < ValidTo
    ;WITH UnitVersion AS (
        SELECT UnitKey, UnitID, MaxPowerCapacity, ValidTo,
               CASE WHEN ValidFrom = MIN(ValidFrom) OVER (PARTITION BY UnitID) THEN CAST('19000101' AS DATETIME) ELSE ValidFrom END AS EffectiveFrom
        FROM dbo.Unit
    ),
    ZoneVersion AS (
        SELECT ZoneKey, ZoneID, ValidTo,
               CASE WHEN ValidFrom = MIN(ValidFrom) OVER (PARTITION BY ZoneID) THEN CAST('19000101' AS DATETIME) ELSE ValidFrom END AS EffectiveFrom
        FROM dbo.Zone
    )
    INSERT dbo.EnergyProduction WITH (TABLOCK)
          (DateKey, TimeKey, UnitKey, ZoneKey, StatusKey, WeatherKey, ProductionLogID,
           EnergyProduced, MaxPossibleEnergy,
           AvgTemperature, AvgWindSpeed, Precipitation, CloudCover, SunshineDuration)
    SELECT d.DateKey, t.TimeKey, uv.UnitKey, zv.ZoneKey, s.StatusKey, ISNULL(w.WeatherKey, 0), r.ProductionLogID,
           r.EnergyProduced, CAST(uv.MaxPowerCapacity * 1 AS DECIMAL(10,3)),          -- kW x 1 h
           tw.AvgTemperature, tw.AvgWindSpeed, tw.Precipitation, tw.CloudCover, tw.SunshineDuration
    FROM dbo.temp_NewReading AS r
    JOIN dbo.[Date]   AS d  ON d.[Date] = CAST(r.LogDate AS DATE)
    JOIN dbo.[Time]   AS t  ON t.[Hour] = DATEPART(HOUR, r.LogDate)
    JOIN UnitVersion  AS uv ON uv.UnitID = r.UnitID AND uv.EffectiveFrom <= r.LogDate AND r.LogDate < uv.ValidTo
    JOIN ZoneVersion  AS zv ON zv.ZoneID = r.ZoneID AND zv.EffectiveFrom <= r.LogDate AND r.LogDate < zv.ValidTo
    JOIN dbo.Status   AS s  ON s.OperationalStatus = r.OperationalStatus
    LEFT JOIN dbo.temp_Weather AS tw ON tw.ZoneID = r.ZoneID AND tw.ReadingTime = r.LogDate
    LEFT JOIN dbo.Weather      AS w  ON w.AvgTemperatureCategory   = tw.AvgTemperatureCategory
                                    AND w.AvgWindSpeedCategory     = tw.AvgWindSpeedCategory
                                    AND w.PrecipitationCategory    = tw.PrecipitationCategory
                                    AND w.CloudCoverCategory       = tw.CloudCoverCategory
                                    AND w.SunshineDurationCategory = tw.SunshineDurationCategory
    WHERE tw.ZoneID IS NULL OR w.WeatherKey IS NOT NULL      -- a missing Weather row is caught by the row count below
    ORDER BY d.DateKey, t.TimeKey, r.UnitID;
    SET @n = @@ROWCOUNT;

    IF @n <> @expected
        THROW 50031, 'Some readings could not be resolved to dimension keys (Date, Time, Unit or Zone version, Status or Weather lookup failed).', 1;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

SELECT 'FACT EnergyProduction: rows inserted' AS Step, @n AS RowsAffected,
       (SELECT MIN(LogDate) FROM dbo.temp_NewReading) AS FirstReading, (SELECT MAX(LogDate) FROM dbo.temp_NewReading) AS LastReading,
       (SELECT COUNT_BIG(*) FROM dbo.EnergyProduction) AS RowsNow;
IF @noWeather > 0
    SELECT 'WARNING: readings without weather (WeatherKey 0 = unknown) - is the weather file of the same snapshot?' AS Step,
           @noWeather AS RowsAffected;

IF '$(KeepTemporary)' = '0'
    DROP TABLE IF EXISTS dbo.temp_NewReading;
GO
