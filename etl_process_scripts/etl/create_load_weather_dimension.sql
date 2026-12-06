-- ETL: reference dimension Weather (generated prior to the facts).  All 1200 combinations of the five weather categories plus the
-- "unknown" member for readings without weather. Idempotent: only the missing combinations are added.
-- The unknown member must have the key 0 (the fact load and the flat table rely on it), so it is inserted with IDENTITY_INSERT.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @UnknownRows INT = 0, @WeatherRows INT;

IF NOT EXISTS (SELECT 1 FROM dbo.Weather WHERE WeatherKey = 0)
BEGIN
    SET IDENTITY_INSERT dbo.Weather ON;
    INSERT dbo.Weather (WeatherKey, AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory)
    VALUES (0, 'unknown', 'unknown', 'unknown', 'unknown', 'unknown');
    SET @UnknownRows = @@ROWCOUNT;
    SET IDENTITY_INSERT dbo.Weather OFF;
    -- the next generated key continues after the highest existing one (1 on an empty table)
    DECLARE @next INT = (SELECT MAX(WeatherKey) FROM dbo.Weather);
    DBCC CHECKIDENT ('dbo.Weather', RESEED, @next) WITH NO_INFOMSGS;
END;

INSERT dbo.Weather (AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory)
SELECT t.C, w.C, p.C, c.C, s.C
FROM       (VALUES (1, 'freezing'), (2, 'cold'), (3, 'moderate'), (4, 'warm'), (5, 'hot'))  AS t (O, C)
CROSS JOIN (VALUES (1, 'calm'), (2, 'light'), (3, 'moderate'), (4, 'strong'))               AS w (O, C)
CROSS JOIN (VALUES (1, 'none'), (2, 'light'), (3, 'moderate'), (4, 'heavy'))                AS p (O, C)
CROSS JOIN (VALUES (1, 'clear'), (2, 'partly cloudy'), (3, 'overcast'))                     AS c (O, C)
CROSS JOIN (VALUES (1, 'none'), (2, 'low'), (3, 'medium'), (4, 'high'), (5, 'full'))        AS s (O, C)
WHERE NOT EXISTS (SELECT 1 FROM dbo.Weather AS x
                  WHERE x.AvgTemperatureCategory = t.C AND x.AvgWindSpeedCategory = w.C AND x.PrecipitationCategory = p.C
                    AND x.CloudCoverCategory = c.C AND x.SunshineDurationCategory = s.C)
ORDER BY t.O, w.O, p.O, c.O, s.O;
SET @WeatherRows = @@ROWCOUNT;

SELECT 'DIM Weather: rows added' AS Step, @UnknownRows + @WeatherRows AS RowsAffected,
       (SELECT COUNT(*) FROM dbo.Weather) AS RowsNow;
GO
