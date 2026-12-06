-- VERIFICATION of the loaded warehouse against the source PowerMaster (read once through the linked server POWERSRC) and against
-- the rules of the relational design: source reconciliation, generated dimensions, SCD2 consistency, surrogate-key lookups, weather
-- categories, the flat table and the state of the constraints. Read-only. Prints one row per check and ends with an error when any
-- check fails, so 03_verify.py exits with a non-zero code.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

DECLARE @r TABLE (Id INT IDENTITY(1,1) NOT NULL, Area VARCHAR(12) NOT NULL, [Check] VARCHAR(100) NOT NULL,
                  Expected VARCHAR(40) NOT NULL, Actual VARCHAR(40) NULL);

-- ---------------------------------------------------------------- the source, read once through the linked server POWERSRC
IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    THROW 50020, 'The linked server POWERSRC does not exist - run 02_ETL.py --steps link_source first.', 1;
DROP TABLE IF EXISTS #SrcLog, #SrcUnit, #SrcModel, #SrcManufacturer, #SrcZone;
SELECT * INTO #SrcLog FROM OPENQUERY(POWERSRC, 'SELECT ProductionLogID, UnitID, LogDate, EnergyProduced, OperationalStatus FROM PowerMaster.dbo.ProductionLog');
CREATE UNIQUE CLUSTERED INDEX CX_SrcLog ON #SrcLog (ProductionLogID);
SELECT * INTO #SrcUnit FROM OPENQUERY(POWERSRC, 'SELECT UnitID, ModelID, ZoneID, InstallationDate FROM PowerMaster.dbo.Unit');
SELECT * INTO #SrcModel FROM OPENQUERY(POWERSRC, 'SELECT ModelID, ManufacturerID, ModelName, UnitType, ExpectedLifespanYears, MaxPowerCapacity FROM PowerMaster.dbo.Model');
SELECT * INTO #SrcManufacturer FROM OPENQUERY(POWERSRC, 'SELECT ManufacturerID, ManufacturerName, Country FROM PowerMaster.dbo.Manufacturer');
SELECT * INTO #SrcZone FROM OPENQUERY(POWERSRC, 'SELECT ZoneID, ZoneName, AreaSizeSqm FROM PowerMaster.dbo.Zone');

-- ---------------------------------------------------------------- source reconciliation
DECLARE @srcRows BIGINT, @srcEnergy DECIMAL(19,3), @dwRows BIGINT, @dwEnergy DECIMAL(19,3);
SELECT @srcRows = COUNT_BIG(*), @srcEnergy = SUM(EnergyProduced) FROM #SrcLog;
SELECT @dwRows = COUNT_BIG(*), @dwEnergy = SUM(EnergyProduced) FROM dbo.EnergyProduction;

INSERT @r (Area, [Check], Expected, Actual) VALUES
('source', 'fact rows = readings in PowerMaster', CAST(@srcRows AS VARCHAR(40)), CAST(@dwRows AS VARCHAR(40))),
('source', 'SUM(EnergyProduced) = PowerMaster', CAST(@srcEnergy AS VARCHAR(40)), CAST(@dwEnergy AS VARCHAR(40))),
('source', 'readings loaded more than once', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT ProductionLogID FROM dbo.EnergyProduction GROUP BY ProductionLogID HAVING COUNT(*) > 1) AS d)),
('source', 'readings of PowerMaster missing in the fact', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM #SrcLog AS p
     WHERE NOT EXISTS (SELECT 1 FROM dbo.EnergyProduction AS f WHERE f.ProductionLogID = p.ProductionLogID))),
('source', 'facts whose energy / status differ from PowerMaster', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.EnergyProduction AS f
     JOIN dbo.Status AS s ON s.StatusKey = f.StatusKey
     JOIN #SrcLog AS p ON p.ProductionLogID = f.ProductionLogID
     WHERE p.EnergyProduced <> f.EnergyProduced OR p.OperationalStatus COLLATE DATABASE_DEFAULT <> s.OperationalStatus));

-- ---------------------------------------------------------------- generated dimensions
DECLARE @dMin DATE, @dMax DATE;
SELECT @dMin = MIN([Date]), @dMax = MAX([Date]) FROM dbo.[Date];
INSERT @r (Area, [Check], Expected, Actual) VALUES
('generated', 'Date: continuous days (rows = days between min and max)', CAST(DATEDIFF(DAY, @dMin, @dMax) + 1 AS VARCHAR(40)),
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.[Date])),
('generated', 'Date: DateKey = yyyymmdd of Date', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.[Date] WHERE DateKey <> CONVERT(INT, CONVERT(CHAR(8), [Date], 112)))),
('generated', 'Date: reading days missing in Date', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT DISTINCT CAST(LogDate AS DATE) AS D FROM #SrcLog) AS p
     WHERE NOT EXISTS (SELECT 1 FROM dbo.[Date] AS d WHERE d.[Date] = p.D))),
('generated', 'Time: 24 hours, TimeKey = Hour', '24',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.[Time] WHERE TimeKey = [Hour] AND [Hour] BETWEEN 0 AND 23)),
('generated', 'Status: Operating / Fault / Maintenance', '3',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.Status
     WHERE (OperationalStatus = 'Operating' AND IsOperating = 1) OR (OperationalStatus IN ('Fault', 'Maintenance') AND IsOperating = 0))),
('generated', 'Weather: 1200 combinations + unknown', '1201',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT DISTINCT AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory,
                                                       CloudCoverCategory, SunshineDurationCategory FROM dbo.Weather) AS w)),
('generated', 'Weather: key 0 is the unknown member', '1',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.Weather WHERE WeatherKey = 0 AND AvgTemperatureCategory = 'unknown'
     AND AvgWindSpeedCategory = 'unknown' AND PrecipitationCategory = 'unknown' AND CloudCoverCategory = 'unknown'
     AND SunshineDurationCategory = 'unknown'));

-- ---------------------------------------------------------------- SCD2
;WITH Src AS (SELECT ZoneID, ZoneName COLLATE DATABASE_DEFAULT AS ZoneName, AreaSizeSqm FROM #SrcZone),
      Seq AS (SELECT ZoneID, ValidFrom, ValidTo, IsCurrent,
                     LEAD(ValidFrom) OVER (PARTITION BY ZoneID ORDER BY ValidFrom) AS NextFrom FROM dbo.Zone)
INSERT @r (Area, [Check], Expected, Actual)
SELECT 'SCD2', 'Zone: keys with exactly one current version = zones in source',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM Src),
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT ZoneID FROM dbo.Zone GROUP BY ZoneID HAVING SUM(CAST(IsCurrent AS INT)) = 1) AS z)
UNION ALL
SELECT 'SCD2', 'Zone: current versions different from the source', '0',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT ZoneID, ZoneName, AreaSizeSqm FROM Src
                                                   EXCEPT SELECT ZoneID, ZoneName, AreaSizeSqm FROM dbo.Zone WHERE IsCurrent = 1) AS d)
UNION ALL
SELECT 'SCD2', 'Zone: gaps / overlaps / wrong IsCurrent between versions', '0',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM Seq
        WHERE (NextFrom IS NOT NULL AND (ValidTo <> NextFrom OR IsCurrent = 1))
           OR (NextFrom IS NULL AND (ValidTo <> '99991231' OR IsCurrent = 0)));

;WITH Src AS (SELECT u.UnitID COLLATE DATABASE_DEFAULT AS UnitID, mf.ManufacturerID, mf.ManufacturerName COLLATE DATABASE_DEFAULT AS ManufacturerName,
                     mf.Country COLLATE DATABASE_DEFAULT AS ManufacturerCountry, m.ModelID, m.ModelName COLLATE DATABASE_DEFAULT AS ModelName,
                     m.UnitType COLLATE DATABASE_DEFAULT AS UnitType, m.MaxPowerCapacity, u.InstallationDate AS InstallationDateTime,
                     m.ExpectedLifespanYears
              FROM #SrcUnit AS u
              JOIN #SrcModel AS m ON m.ModelID = u.ModelID
              JOIN #SrcManufacturer AS mf ON mf.ManufacturerID = m.ManufacturerID),
      Seq AS (SELECT UnitID, ValidFrom, ValidTo, IsCurrent,
                     LEAD(ValidFrom) OVER (PARTITION BY UnitID ORDER BY ValidFrom) AS NextFrom FROM dbo.Unit)
INSERT @r (Area, [Check], Expected, Actual)
SELECT 'SCD2', 'Unit: keys with exactly one current version = units in source',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM Src),
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT UnitID FROM dbo.Unit GROUP BY UnitID HAVING SUM(CAST(IsCurrent AS INT)) = 1) AS u)
UNION ALL
SELECT 'SCD2', 'Unit: current versions different from the source', '0',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (
            SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
                   InstallationDateTime, ExpectedLifespanYears FROM Src
            EXCEPT
            SELECT UnitID, ManufacturerID, ManufacturerName, ManufacturerCountry, ModelID, ModelName, UnitType, MaxPowerCapacity,
                   InstallationDateTime, ExpectedLifespanYears FROM dbo.Unit WHERE IsCurrent = 1) AS d)
UNION ALL
SELECT 'SCD2', 'Unit: gaps / overlaps / wrong IsCurrent between versions', '0',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM Seq
        WHERE (NextFrom IS NOT NULL AND (ValidTo <> NextFrom OR IsCurrent = 1))
           OR (NextFrom IS NULL AND (ValidTo <> '99991231' OR IsCurrent = 0)))
UNION ALL
SELECT 'SCD2', 'Unit: versions with a ValidFrom not before ValidTo', '0',
       (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM dbo.Unit WHERE ValidFrom >= ValidTo);

-- ---------------------------------------------------------------- surrogate-key lookups of the facts
;WITH UnitVersion AS (
    SELECT UnitKey, UnitID, MaxPowerCapacity, ValidTo,
           CASE WHEN ValidFrom = MIN(ValidFrom) OVER (PARTITION BY UnitID) THEN CAST('19000101' AS DATETIME) ELSE ValidFrom END AS EffectiveFrom
    FROM dbo.Unit),
ZoneVersion AS (
    SELECT ZoneKey, ZoneID, ValidTo,
           CASE WHEN ValidFrom = MIN(ValidFrom) OVER (PARTITION BY ZoneID) THEN CAST('19000101' AS DATETIME) ELSE ValidFrom END AS EffectiveFrom
    FROM dbo.Zone),
F AS (
    SELECT f.ProductionLogID, f.MaxPossibleEnergy, p.LogDate, p.UnitID COLLATE DATABASE_DEFAULT AS SourceUnitID, pu.ZoneID AS SourceZoneID,
           DATEADD(HOUR, t.[Hour], CAST(d.[Date] AS DATETIME)) AS FactTime,
           uv.UnitID, uv.MaxPowerCapacity, uv.EffectiveFrom AS UFrom, uv.ValidTo AS UTo,
           zv.ZoneID, zv.EffectiveFrom AS ZFrom, zv.ValidTo AS ZTo
    FROM dbo.EnergyProduction AS f
    JOIN dbo.[Date] AS d ON d.DateKey = f.DateKey
    JOIN dbo.[Time] AS t ON t.TimeKey = f.TimeKey
    JOIN UnitVersion AS uv ON uv.UnitKey = f.UnitKey
    JOIN ZoneVersion AS zv ON zv.ZoneKey = f.ZoneKey
    JOIN #SrcLog AS p ON p.ProductionLogID = f.ProductionLogID
    JOIN #SrcUnit AS pu ON pu.UnitID = p.UnitID)
INSERT @r (Area, [Check], Expected, Actual)
SELECT 'lookups', 'facts whose DateKey / TimeKey is not the reading time', '0',
       CAST(SUM(CASE WHEN FactTime <> LogDate THEN 1 ELSE 0 END) AS VARCHAR(40)) FROM F
UNION ALL
SELECT 'lookups', 'facts pointing to another unit / a version not valid then', '0',
       CAST(SUM(CASE WHEN UnitID <> SourceUnitID OR NOT (UFrom <= LogDate AND LogDate < UTo) THEN 1 ELSE 0 END) AS VARCHAR(40)) FROM F
UNION ALL
SELECT 'lookups', 'facts pointing to another zone / a version not valid then', '0',
       CAST(SUM(CASE WHEN ZoneID <> SourceZoneID OR NOT (ZFrom <= LogDate AND LogDate < ZTo) THEN 1 ELSE 0 END) AS VARCHAR(40)) FROM F
UNION ALL
SELECT 'lookups', 'MaxPossibleEnergy <> MaxPowerCapacity x 1 h', '0',
       CAST(SUM(CASE WHEN MaxPossibleEnergy <> MaxPowerCapacity THEN 1 ELSE 0 END) AS VARCHAR(40)) FROM F;

-- ---------------------------------------------------------------- weather
INSERT @r (Area, [Check], Expected, Actual)
SELECT 'weather', 'WeatherKey 0 <=> no measurements', '0',
       CAST(COUNT(*) AS VARCHAR(40))
FROM dbo.EnergyProduction
WHERE (WeatherKey = 0 AND (AvgTemperature IS NOT NULL OR AvgWindSpeed IS NOT NULL OR Precipitation IS NOT NULL
                           OR CloudCover IS NOT NULL OR SunshineDuration IS NOT NULL))
   OR (WeatherKey <> 0 AND (AvgTemperature IS NULL OR AvgWindSpeed IS NULL OR Precipitation IS NULL
                            OR CloudCover IS NULL OR SunshineDuration IS NULL));

INSERT @r (Area, [Check], Expected, Actual)
SELECT 'weather', 'categories of WeatherKey disagree with the measurements', '0',
       CAST(COUNT(*) AS VARCHAR(40))
FROM dbo.EnergyProduction AS f
JOIN dbo.Weather AS w ON w.WeatherKey = f.WeatherKey
WHERE f.WeatherKey <> 0
  AND (w.AvgTemperatureCategory <> CASE WHEN f.AvgTemperature < 0 THEN 'freezing' WHEN f.AvgTemperature < 10 THEN 'cold'
                                        WHEN f.AvgTemperature < 20 THEN 'moderate' WHEN f.AvgTemperature < 30 THEN 'warm' ELSE 'hot' END
    OR w.AvgWindSpeedCategory <> CASE WHEN f.AvgWindSpeed < 3 THEN 'calm' WHEN f.AvgWindSpeed < 6 THEN 'light'
                                      WHEN f.AvgWindSpeed < 9 THEN 'moderate' ELSE 'strong' END
    OR w.PrecipitationCategory <> CASE WHEN f.Precipitation = 0 THEN 'none' WHEN f.Precipitation < 2.5 THEN 'light'
                                       WHEN f.Precipitation <= 7.6 THEN 'moderate' ELSE 'heavy' END
    OR w.CloudCoverCategory <> CASE WHEN f.CloudCover <= 2 THEN 'clear' WHEN f.CloudCover <= 5 THEN 'partly cloudy' ELSE 'overcast' END
    OR w.SunshineDurationCategory <> CASE WHEN f.SunshineDuration = 0 THEN 'none' WHEN f.SunshineDuration <= 20 THEN 'low'
                                          WHEN f.SunshineDuration <= 40 THEN 'medium' WHEN f.SunshineDuration < 60 THEN 'high' ELSE 'full' END);

INSERT @r (Area, [Check], Expected, Actual)
SELECT 'weather', 'readings without weather (info: unknown member)', 'info', CAST(COUNT(*) AS VARCHAR(40))
FROM dbo.EnergyProduction WHERE WeatherKey = 0;

-- ---------------------------------------------------------------- flat table
IF OBJECT_ID(N'dbo.FlatTablePhysical', N'U') IS NOT NULL
BEGIN
    INSERT @r (Area, [Check], Expected, Actual) VALUES
    ('flat', 'FlatTablePhysical rows = fact rows', CAST(@dwRows AS VARCHAR(40)),
        (SELECT CAST(COUNT_BIG(*) AS VARCHAR(40)) FROM dbo.FlatTablePhysical)),
    ('flat', 'view FlatTable EXCEPT FlatTablePhysical', '0',
        (SELECT CAST(COUNT_BIG(*) AS VARCHAR(40)) FROM (SELECT * FROM dbo.FlatTable EXCEPT SELECT * FROM dbo.FlatTablePhysical) AS d)),
    ('flat', 'FlatTablePhysical EXCEPT view FlatTable', '0',
        (SELECT CAST(COUNT_BIG(*) AS VARCHAR(40)) FROM (SELECT * FROM dbo.FlatTablePhysical EXCEPT SELECT * FROM dbo.FlatTable) AS d));
END;

-- ---------------------------------------------------------------- constraints and indexes
INSERT @r (Area, [Check], Expected, Actual) VALUES
('constraints', 'disabled indexes', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM sys.indexes AS i JOIN sys.objects AS o ON o.object_id = i.object_id
     WHERE o.type = 'U' AND o.is_ms_shipped = 0 AND i.is_disabled = 1)),
('constraints', 'foreign keys of EnergyProduction (enabled, trusted)', '6',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM sys.foreign_keys
     WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND is_disabled = 0 AND is_not_trusted = 0)),
('constraints', 'disabled or untrusted constraints', '0',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM (SELECT is_disabled, is_not_trusted FROM sys.foreign_keys
                                               UNION ALL SELECT is_disabled, is_not_trusted FROM sys.check_constraints) AS c
     WHERE c.is_disabled = 1 OR c.is_not_trusted = 1)),
('constraints', 'temporary tables left (info)', 'info',
    (SELECT CAST(COUNT(*) AS VARCHAR(40)) FROM sys.tables WHERE name LIKE N'temp[_]%'));

SELECT Area, [Check], Expected, Actual,
       CASE WHEN Expected = 'info' THEN 'info' WHEN Expected = ISNULL(Actual, '0') THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @r ORDER BY Id;

DECLARE @failed INT = (SELECT COUNT(*) FROM @r WHERE Expected <> 'info' AND Expected <> ISNULL(Actual, '0'));
SELECT CASE WHEN @failed = 0 THEN 'ALL CHECKS PASSED' ELSE CONCAT(@failed, ' CHECK(S) FAILED') END AS Summary,
       (SELECT COUNT(*) FROM @r WHERE Expected <> 'info') AS Checks;
IF @failed > 0
    THROW 50090, 'Verification failed - see the rows marked FAIL.', 1;
GO
