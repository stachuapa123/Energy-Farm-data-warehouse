-- EXTRACT of the FILE data source: Data/<Snapshot>/Weather/Weather_Data.csv -> dbo.temp_WeatherRaw -> dbo.temp_Weather.
-- PowerMaster gets no temporary tables: the load scripts read it through the linked server POWERSRC.
-- temp_Weather: one row per (ZoneID, hour) with the measurements and their categories (the bins of the relational design);
-- it is read by load_energy_production_fact.sql and dropped by delete_temporary_tables.sql.
USE [$(DwDb)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DROP TABLE IF EXISTS dbo.temp_WeatherRaw, dbo.temp_Weather;

CREATE TABLE dbo.temp_WeatherRaw (
    [Datetime]        CHAR(19)     NOT NULL,   -- yyyy-MM-ddTHH:mm:ss, start of the hour, UTC
    ZoneID            INT          NOT NULL,
    AvgTemperature    DECIMAL(4,1) NOT NULL,
    AvgWindSpeed      DECIMAL(4,1) NOT NULL,
    Precipitation     DECIMAL(5,1) NOT NULL,
    CloudCover        TINYINT      NOT NULL,
    SunshineDuration  TINYINT      NOT NULL
);

DECLARE @file NVARCHAR(400) = N'$(SourceDir)/$(Snapshot)/Weather/Weather_Data.csv';
EXEC (N'BULK INSERT dbo.temp_WeatherRaw FROM ''' + @file + N''' WITH (FORMAT = ''CSV'', FIRSTROW = 2, ROWTERMINATOR = ''0x0a'', TABLOCK);');

CREATE TABLE dbo.temp_Weather (
    ZoneID                    INT           NOT NULL,
    ReadingTime               DATETIME      NOT NULL,
    AvgTemperature            DECIMAL(5,2)  NOT NULL,
    AvgWindSpeed              DECIMAL(5,2)  NOT NULL,
    Precipitation             DECIMAL(6,2)  NOT NULL,
    CloudCover                DECIMAL(1,0)  NOT NULL,
    SunshineDuration          DECIMAL(2,0)  NOT NULL,
    AvgTemperatureCategory    VARCHAR(10)   NOT NULL,
    AvgWindSpeedCategory      VARCHAR(10)   NOT NULL,
    PrecipitationCategory     VARCHAR(10)   NOT NULL,
    CloudCoverCategory        VARCHAR(15)   NOT NULL,
    SunshineDurationCategory  VARCHAR(10)   NOT NULL,
    PRIMARY KEY (ZoneID, ReadingTime)
);

-- out-of-range values of the file are rejected before they reach the warehouse
IF EXISTS (SELECT 1 FROM dbo.temp_WeatherRaw WHERE CloudCover > 8 OR SunshineDuration > 60 OR Precipitation < 0 OR AvgWindSpeed < 0)
    THROW 50010, 'Weather_Data.csv contains values out of their domain (cloud cover 0-8, sunshine 0-60, precipitation and wind >= 0).', 1;

INSERT dbo.temp_Weather WITH (TABLOCK)
      (ZoneID, ReadingTime, AvgTemperature, AvgWindSpeed, Precipitation, CloudCover, SunshineDuration,
       AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory)
SELECT r.ZoneID,
       CONVERT(DATETIME, r.[Datetime], 126),          -- ISO 8601, independent of DATEFORMAT
       r.AvgTemperature, r.AvgWindSpeed, r.Precipitation, r.CloudCover, r.SunshineDuration,
       CASE WHEN r.AvgTemperature < 0  THEN 'freezing'
            WHEN r.AvgTemperature < 10 THEN 'cold'
            WHEN r.AvgTemperature < 20 THEN 'moderate'
            WHEN r.AvgTemperature < 30 THEN 'warm'
            ELSE 'hot' END,
       CASE WHEN r.AvgWindSpeed < 3 THEN 'calm'
            WHEN r.AvgWindSpeed < 6 THEN 'light'
            WHEN r.AvgWindSpeed < 9 THEN 'moderate'
            ELSE 'strong' END,
       CASE WHEN r.Precipitation = 0    THEN 'none'
            WHEN r.Precipitation < 2.5  THEN 'light'
            WHEN r.Precipitation <= 7.6 THEN 'moderate'
            ELSE 'heavy' END,
       CASE WHEN r.CloudCover <= 2 THEN 'clear'
            WHEN r.CloudCover <= 5 THEN 'partly cloudy'
            ELSE 'overcast' END,
       CASE WHEN r.SunshineDuration = 0  THEN 'none'
            WHEN r.SunshineDuration <= 20 THEN 'low'
            WHEN r.SunshineDuration <= 40 THEN 'medium'
            WHEN r.SunshineDuration < 60  THEN 'high'
            ELSE 'full' END
FROM dbo.temp_WeatherRaw AS r;

SELECT '$(Snapshot)/Weather/Weather_Data.csv -> temp_Weather' AS Step, COUNT(*) AS [Rows],
       MIN(ReadingTime) AS FirstHour, MAX(ReadingTime) AS LastHour, COUNT(DISTINCT ZoneID) AS Zones
FROM dbo.temp_Weather;

IF '$(KeepTemporary)' = '0'
    DROP TABLE IF EXISTS dbo.temp_WeatherRaw;
GO
