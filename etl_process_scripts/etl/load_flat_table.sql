-- ETL load: the physical flat table dbo.FlatTablePhysical (a copy of the view dbo.FlatTable stored with a clustered columnstore index).
-- The flat table is rebuilt completely (TRUNCATE + one ordered INSERT ... SELECT), because OldestWindTurbine and the daily weather
-- classes can change for readings that were loaded earlier. Run after the facts are loaded. The view and the table are created by
-- dw_creation_scripts/ (05_*flat_table_view.sql, 06_*flat_table.sql), not by the ETL.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

IF OBJECT_ID(N'dbo.FlatTable', N'V') IS NULL
    THROW 50050, 'The view dbo.FlatTable does not exist - create it with dw_creation_scripts/*/05_*flat_table_view.sql first.', 1;
IF OBJECT_ID(N'dbo.FlatTablePhysical', N'U') IS NULL
    THROW 50051, 'The table dbo.FlatTablePhysical does not exist - create it with dw_creation_scripts/*/06_*flat_table.sql first.', 1;

TRUNCATE TABLE dbo.FlatTablePhysical;

INSERT INTO dbo.FlatTablePhysical WITH (TABLOCK) (
    ProductionLogID, DateKey, ReadingDateTime,
    EnergyProduced, MaxPossibleEnergy, AvgTemperature, AvgWindSpeed, Precipitation, CloudCover, SunshineDuration,
    UnitID, UnitType, ModelID, ModelName, ManufacturerID, ManufacturerName, ManufacturerCountry, MaxPowerCapacity,
    InstallationDateTime, ExpectedLifespanYears, UnitAge, AgeCategory, OlderUnit, OldestWindTurbine, UnitDayKey,
    ZoneID, ZoneName, AreaSizeSqm,
    OperationalStatus, IsOperating,
    AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory,
    DailyCloudCover, DailyWindSpeed, SkyConditionOfDay, DailyWindSpeedCategory, OptimalWeatherDay,
    [Date], [Year], QuarterNo, [Month], MonthNo, [DayOfWeek], DayOfWeekNo, Season,
    [Hour], TimeOfDay
)
SELECT
    ProductionLogID, DateKey, ReadingDateTime,
    EnergyProduced, MaxPossibleEnergy, AvgTemperature, AvgWindSpeed, Precipitation, CloudCover, SunshineDuration,
    UnitID, UnitType, ModelID, ModelName, ManufacturerID, ManufacturerName, ManufacturerCountry, MaxPowerCapacity,
    InstallationDateTime, ExpectedLifespanYears, UnitAge, AgeCategory, OlderUnit, OldestWindTurbine, UnitDayKey,
    ZoneID, ZoneName, AreaSizeSqm,
    OperationalStatus, IsOperating,
    AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory,
    DailyCloudCover, DailyWindSpeed, SkyConditionOfDay, DailyWindSpeedCategory, OptimalWeatherDay,
    [Date], [Year], QuarterNo, [Month], MonthNo, [DayOfWeek], DayOfWeekNo, Season,
    [Hour], TimeOfDay
FROM dbo.FlatTable
ORDER BY DateKey, ReadingDateTime, UnitID;

-- compress the rows that are still in delta rowgroups
IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.FlatTablePhysical') AND name = N'CCI_FlatTablePhysical')
    ALTER INDEX CCI_FlatTablePhysical ON dbo.FlatTablePhysical REORGANIZE WITH (COMPRESS_ALL_ROW_GROUPS = ON);

SELECT 'FlatTablePhysical: rows' AS Step, COUNT_BIG(*) AS RowsNow, (SELECT COUNT_BIG(*) FROM dbo.EnergyProduction) AS FactRows
FROM dbo.FlatTablePhysical;
GO
