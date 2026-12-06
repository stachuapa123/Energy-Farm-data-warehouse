-- EcoVolt DW (with_partitions, database EcoVoltDW_Part) - check queries for 03_0_bulk_load.sql.
-- Run after the script(s) above. Every query says what to expect (default sample data from bulk/).
USE EcoVoltDW_Part;
GO

-- =====================================================================================================
-- 03_0_bulk_load.sql
-- =====================================================================================================
-- 03_0.1 Rows per table. Expected: Date 731, Time 24, Status 3, Weather 1201, Zone 10, Unit 45, EnergyProduction 665832.
SELECT 'Date' AS TableName, COUNT(*) AS RowsCount FROM dbo.[Date] UNION ALL
SELECT 'Time',              COUNT(*)              FROM dbo.[Time] UNION ALL
SELECT 'Status',            COUNT(*)              FROM dbo.Status UNION ALL
SELECT 'Weather',           COUNT(*)              FROM dbo.Weather UNION ALL
SELECT 'Zone',              COUNT(*)              FROM dbo.Zone UNION ALL
SELECT 'Unit',              COUNT(*)              FROM dbo.Unit UNION ALL
SELECT 'EnergyProduction',  COUNT(*)              FROM dbo.EnergyProduction;

-- 03_0.2 Rows per yearly partition. Expected: partition 2 (2024) = 311016, partition 3 (2025) = 354816.
SELECT $PARTITION.PF_EnergyProduction_DateKey(DateKey) AS PartitionNumber,
       MIN(DateKey) AS FirstDateKey, MAX(DateKey) AS LastDateKey, COUNT(*) AS RowsCount
FROM dbo.EnergyProduction
GROUP BY $PARTITION.PF_EnergyProduction_DateKey(DateKey)
ORDER BY PartitionNumber;

-- 03_0.3 Every fact row points to existing dimension rows (the FKs come only in 04_0). Expected: all 0.
SELECT
    SUM(CASE WHEN d.DateKey    IS NULL THEN 1 ELSE 0 END) AS MissingDate,
    SUM(CASE WHEN t.TimeKey    IS NULL THEN 1 ELSE 0 END) AS MissingTime,
    SUM(CASE WHEN u.UnitKey    IS NULL THEN 1 ELSE 0 END) AS MissingUnit,
    SUM(CASE WHEN z.ZoneKey    IS NULL THEN 1 ELSE 0 END) AS MissingZone,
    SUM(CASE WHEN s.StatusKey  IS NULL THEN 1 ELSE 0 END) AS MissingStatus,
    SUM(CASE WHEN w.WeatherKey IS NULL THEN 1 ELSE 0 END) AS MissingWeather,
    SUM(CASE WHEN ep.WeatherKey = 0    THEN 1 ELSE 0 END) AS UnknownWeather
FROM dbo.EnergyProduction AS ep
LEFT JOIN dbo.[Date]  AS d ON d.DateKey    = ep.DateKey
LEFT JOIN dbo.[Time]  AS t ON t.TimeKey    = ep.TimeKey
LEFT JOIN dbo.Unit    AS u ON u.UnitKey    = ep.UnitKey
LEFT JOIN dbo.Zone    AS z ON z.ZoneKey    = ep.ZoneKey
LEFT JOIN dbo.Status  AS s ON s.StatusKey  = ep.StatusKey
LEFT JOIN dbo.Weather AS w ON w.WeatherKey = ep.WeatherKey;

-- 03_0.4 SCD2 versions. Expected: units WT-BYD-03, WT-GDA-02, WT-SZC-03 (Siemens Gamesa -> Siemens Energy)
--        and zones Gdansk, Poznan with 2 versions each; the new versions are valid from 2025-01-01.
SELECT 'Unit' AS Dimension, UnitID AS BusinessKey, ManufacturerName AS Attribute, ValidFrom, ValidTo, IsCurrent
FROM dbo.Unit
WHERE UnitID IN (SELECT UnitID FROM dbo.Unit GROUP BY UnitID HAVING COUNT(*) > 1)
UNION ALL
SELECT 'Zone', ZoneName, CAST(AreaSizeSqm AS VARCHAR(50)), ValidFrom, ValidTo, IsCurrent
FROM dbo.Zone
WHERE ZoneID IN (SELECT ZoneID FROM dbo.Zone GROUP BY ZoneID HAVING COUNT(*) > 1)
ORDER BY Dimension, BusinessKey, ValidFrom;

-- 03_0.5 Every reading points to the unit/zone version valid at its time. Expected: 0 and 0.
SELECT
    SUM(CASE WHEN r.ReadingTime <  u.ValidFrom OR r.ReadingTime >= u.ValidTo THEN 1 ELSE 0 END) AS WrongUnitVersion,
    SUM(CASE WHEN r.ReadingTime <  z.ValidFrom OR r.ReadingTime >= z.ValidTo THEN 1 ELSE 0 END) AS WrongZoneVersion
FROM dbo.EnergyProduction AS ep
JOIN dbo.[Date] AS d ON d.DateKey = ep.DateKey
JOIN dbo.Unit   AS u ON u.UnitKey = ep.UnitKey
JOIN dbo.Zone   AS z ON z.ZoneKey = ep.ZoneKey
CROSS APPLY (SELECT DATEADD(HOUR, ep.TimeKey, CAST(d.[Date] AS DATETIME)) AS ReadingTime) AS r;

-- 03_0.6 Plausible measures (generator README). Expected: capacity factor Wind ~0.27-0.28, Solar ~0.11-0.13;
--        availability Wind ~0.98, Solar ~0.996; no reading above its maximum possible energy (0).
SELECT u.UnitType,
       CAST(SUM(ep.EnergyProduced) / SUM(ep.MaxPossibleEnergy) AS DECIMAL(6,4)) AS CapacityFactor,
       CAST(1.0 * SUM(CAST(s.IsOperating AS INT)) / COUNT(*) AS DECIMAL(6,4))      AS Availability,
       SUM(CASE WHEN ep.EnergyProduced > ep.MaxPossibleEnergy THEN 1 ELSE 0 END)   AS AboveMaximum
FROM dbo.EnergyProduction AS ep
JOIN dbo.Unit   AS u ON u.UnitKey   = ep.UnitKey
JOIN dbo.Status AS s ON s.StatusKey = ep.StatusKey
GROUP BY u.UnitType;
GO
