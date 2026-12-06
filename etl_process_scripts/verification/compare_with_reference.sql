-- ADDITIONAL VERIFICATION: compares the warehouse loaded by the ETL ($(DwDb)) with a reference warehouse ($(RefDb)) loaded independently
-- from bulk/*.csv (built by Generator/export_bulk.py, a separate implementation of the same mapping in Python/pandas).
-- Surrogate keys are not compared (they depend on the order of the inserts): every row is compared through its business keys, with
-- EXCEPT in both directions. Read-only. Ends with an error when any comparison fails.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

DECLARE @r TABLE (Id INT IDENTITY(1,1) NOT NULL, [Table] VARCHAR(20) NOT NULL, Direction VARCHAR(30) NOT NULL, DifferentRows BIGINT NOT NULL);

-- Date, Time: the keys are business keys (yyyymmdd, hour)
INSERT @r SELECT 'Date', 'ETL except reference', COUNT_BIG(*) FROM (SELECT * FROM dbo.[Date] EXCEPT SELECT * FROM [$(RefDb)].dbo.[Date]) AS d;
INSERT @r SELECT 'Date', 'reference except ETL', COUNT_BIG(*) FROM (SELECT * FROM [$(RefDb)].dbo.[Date] EXCEPT SELECT * FROM dbo.[Date]) AS d;
INSERT @r SELECT 'Time', 'ETL except reference', COUNT_BIG(*) FROM (SELECT * FROM dbo.[Time] EXCEPT SELECT * FROM [$(RefDb)].dbo.[Time]) AS d;
INSERT @r SELECT 'Time', 'reference except ETL', COUNT_BIG(*) FROM (SELECT * FROM [$(RefDb)].dbo.[Time] EXCEPT SELECT * FROM dbo.[Time]) AS d;

-- Status, Weather: compared without the surrogate key (Weather: the unknown member must be 0 in both)
INSERT @r SELECT 'Status', 'ETL except reference', COUNT_BIG(*) FROM (
    SELECT OperationalStatus, IsOperating FROM dbo.Status EXCEPT SELECT OperationalStatus, IsOperating FROM [$(RefDb)].dbo.Status) AS d;
INSERT @r SELECT 'Status', 'reference except ETL', COUNT_BIG(*) FROM (
    SELECT OperationalStatus, IsOperating FROM [$(RefDb)].dbo.Status EXCEPT SELECT OperationalStatus, IsOperating FROM dbo.Status) AS d;
INSERT @r SELECT 'Weather', 'ETL except reference', COUNT_BIG(*) FROM (
    SELECT CASE WHEN WeatherKey = 0 THEN 0 ELSE 1 END AS K, AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory FROM dbo.Weather
    EXCEPT
    SELECT CASE WHEN WeatherKey = 0 THEN 0 ELSE 1 END, AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory FROM [$(RefDb)].dbo.Weather) AS d;
INSERT @r SELECT 'Weather', 'reference except ETL', COUNT_BIG(*) FROM (
    SELECT CASE WHEN WeatherKey = 0 THEN 0 ELSE 1 END AS K, AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory FROM [$(RefDb)].dbo.Weather
    EXCEPT
    SELECT CASE WHEN WeatherKey = 0 THEN 0 ELSE 1 END, AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory FROM dbo.Weather) AS d;

-- Zone, Unit (SCD2): every version with its validity
INSERT @r SELECT 'Zone', 'ETL except reference', COUNT_BIG(*) FROM (
    SELECT ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent FROM dbo.Zone
    EXCEPT SELECT ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent FROM [$(RefDb)].dbo.Zone) AS d;
INSERT @r SELECT 'Zone', 'reference except ETL', COUNT_BIG(*) FROM (
    SELECT ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent FROM [$(RefDb)].dbo.Zone
    EXCEPT SELECT ZoneID, ZoneName, AreaSizeSqm, ValidFrom, ValidTo, IsCurrent FROM dbo.Zone) AS d;
INSERT @r SELECT 'Unit', 'ETL except reference', COUNT_BIG(*) FROM (
    SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
           InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent FROM dbo.Unit
    EXCEPT
    SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
           InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent FROM [$(RefDb)].dbo.Unit) AS d;
INSERT @r SELECT 'Unit', 'reference except ETL', COUNT_BIG(*) FROM (
    SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
           InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent FROM [$(RefDb)].dbo.Unit
    EXCEPT
    SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
           InstallationDateTime, ExpectedLifespanYears, ValidFrom, ValidTo, IsCurrent FROM dbo.Unit) AS d;

-- EnergyProduction: every reading with its keys translated to business keys (the unit / zone VERSION is identified by its ValidFrom)
;WITH E AS (
    SELECT f.ProductionLogID, f.DateKey, f.TimeKey, u.UnitID, u.ValidFrom AS UnitVersion, z.ZoneID, z.ValidFrom AS ZoneVersion,
           s.OperationalStatus, w.AvgTemperatureCategory, w.AvgWindSpeedCategory, w.PrecipitationCategory, w.CloudCoverCategory,
           w.SunshineDurationCategory, f.EnergyProduced, f.MaxPossibleEnergy, f.AvgTemperature, f.AvgWindSpeed, f.Precipitation,
           f.CloudCover, f.SunshineDuration
    FROM dbo.EnergyProduction AS f
    JOIN dbo.Unit AS u ON u.UnitKey = f.UnitKey JOIN dbo.Zone AS z ON z.ZoneKey = f.ZoneKey
    JOIN dbo.Status AS s ON s.StatusKey = f.StatusKey JOIN dbo.Weather AS w ON w.WeatherKey = f.WeatherKey),
R AS (
    SELECT f.ProductionLogID, f.DateKey, f.TimeKey, u.UnitID, u.ValidFrom AS UnitVersion, z.ZoneID, z.ValidFrom AS ZoneVersion,
           s.OperationalStatus, w.AvgTemperatureCategory, w.AvgWindSpeedCategory, w.PrecipitationCategory, w.CloudCoverCategory,
           w.SunshineDurationCategory, f.EnergyProduced, f.MaxPossibleEnergy, f.AvgTemperature, f.AvgWindSpeed, f.Precipitation,
           f.CloudCover, f.SunshineDuration
    FROM [$(RefDb)].dbo.EnergyProduction AS f
    JOIN [$(RefDb)].dbo.Unit AS u ON u.UnitKey = f.UnitKey JOIN [$(RefDb)].dbo.Zone AS z ON z.ZoneKey = f.ZoneKey
    JOIN [$(RefDb)].dbo.Status AS s ON s.StatusKey = f.StatusKey JOIN [$(RefDb)].dbo.Weather AS w ON w.WeatherKey = f.WeatherKey)
INSERT @r
SELECT 'EnergyProduction', 'ETL except reference', (SELECT COUNT_BIG(*) FROM (SELECT * FROM E EXCEPT SELECT * FROM R) AS d)
UNION ALL
SELECT 'EnergyProduction', 'reference except ETL', (SELECT COUNT_BIG(*) FROM (SELECT * FROM R EXCEPT SELECT * FROM E) AS d);

-- FlatTablePhysical: no surrogate keys at all, compared column by column
IF OBJECT_ID(N'dbo.FlatTablePhysical', N'U') IS NOT NULL AND OBJECT_ID(N'[$(RefDb)].dbo.FlatTablePhysical', N'U') IS NOT NULL
BEGIN
    INSERT @r SELECT 'FlatTablePhysical', 'ETL except reference', COUNT_BIG(*) FROM (
        SELECT * FROM dbo.FlatTablePhysical EXCEPT SELECT * FROM [$(RefDb)].dbo.FlatTablePhysical) AS d;
    INSERT @r SELECT 'FlatTablePhysical', 'reference except ETL', COUNT_BIG(*) FROM (
        SELECT * FROM [$(RefDb)].dbo.FlatTablePhysical EXCEPT SELECT * FROM dbo.FlatTablePhysical) AS d;
END;

SELECT r.[Table], r.Direction, r.DifferentRows, CASE WHEN r.DifferentRows = 0 THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @r AS r ORDER BY r.Id;

SELECT 'rows' AS [Count], (SELECT COUNT_BIG(*) FROM dbo.EnergyProduction) AS EtlFacts,
       (SELECT COUNT_BIG(*) FROM [$(RefDb)].dbo.EnergyProduction) AS ReferenceFacts,
       (SELECT COUNT(*) FROM dbo.Unit) AS EtlUnitVersions, (SELECT COUNT(*) FROM [$(RefDb)].dbo.Unit) AS ReferenceUnitVersions,
       (SELECT COUNT(*) FROM dbo.Zone) AS EtlZoneVersions, (SELECT COUNT(*) FROM [$(RefDb)].dbo.Zone) AS ReferenceZoneVersions;

IF EXISTS (SELECT 1 FROM @r WHERE DifferentRows <> 0)
    THROW 50091, 'The ETL result differs from the reference warehouse - see the rows marked FAIL.', 1;
GO
