-- ETL: nonclustered indexes of the dimensions.  Idempotent: a missing index is created, a DISABLED one (see
-- disable_constraints_dimensions.sql) is rebuilt, an existing enabled one is left alone.
--   business keys: unique for Status / Date / Time / Weather; NOT unique for the SCD2 tables Unit, Zone (the business key repeats
--                  across versions), which get a filtered UNIQUE index WHERE IsCurrent = 1 instead
USE [$(DwDb)];
GO

-- Status.UX_Status_OperationalStatus
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Status') AND name = N'UX_Status_OperationalStatus')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Status_OperationalStatus ON dbo.Status (OperationalStatus);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Status') AND name = N'UX_Status_OperationalStatus' AND is_disabled = 1)
    ALTER INDEX UX_Status_OperationalStatus ON dbo.Status REBUILD;

-- Date.UX_Date_Date
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Date') AND name = N'UX_Date_Date')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Date_Date ON dbo.[Date] ([Date]);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Date') AND name = N'UX_Date_Date' AND is_disabled = 1)
    ALTER INDEX UX_Date_Date ON dbo.[Date] REBUILD;

-- Time.UX_Time_Hour
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Time') AND name = N'UX_Time_Hour')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Time_Hour ON dbo.[Time] ([Hour]);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Time') AND name = N'UX_Time_Hour' AND is_disabled = 1)
    ALTER INDEX UX_Time_Hour ON dbo.[Time] REBUILD;

-- Weather.UX_Weather_Categories
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Weather') AND name = N'UX_Weather_Categories')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Weather_Categories
        ON dbo.Weather (AvgTemperatureCategory, AvgWindSpeedCategory, PrecipitationCategory, CloudCoverCategory, SunshineDurationCategory);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Weather') AND name = N'UX_Weather_Categories' AND is_disabled = 1)
    ALTER INDEX UX_Weather_Categories ON dbo.Weather REBUILD;

-- Unit.IX_Unit_UnitID_ValidFrom
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Unit') AND name = N'IX_Unit_UnitID_ValidFrom')
    CREATE NONCLUSTERED INDEX IX_Unit_UnitID_ValidFrom ON dbo.Unit (UnitID, ValidFrom) INCLUDE (ValidTo, MaxPowerCapacity);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Unit') AND name = N'IX_Unit_UnitID_ValidFrom' AND is_disabled = 1)
    ALTER INDEX IX_Unit_UnitID_ValidFrom ON dbo.Unit REBUILD;

-- Zone.IX_Zone_ZoneID_ValidFrom
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Zone') AND name = N'IX_Zone_ZoneID_ValidFrom')
    CREATE NONCLUSTERED INDEX IX_Zone_ZoneID_ValidFrom ON dbo.Zone (ZoneID, ValidFrom) INCLUDE (ValidTo);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Zone') AND name = N'IX_Zone_ZoneID_ValidFrom' AND is_disabled = 1)
    ALTER INDEX IX_Zone_ZoneID_ValidFrom ON dbo.Zone REBUILD;

-- Unit.UX_Unit_UnitID_Current (filtered: at most one current version of a unit)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Unit') AND name = N'UX_Unit_UnitID_Current')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Unit_UnitID_Current ON dbo.Unit (UnitID) WHERE IsCurrent = 1;
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Unit') AND name = N'UX_Unit_UnitID_Current' AND is_disabled = 1)
    ALTER INDEX UX_Unit_UnitID_Current ON dbo.Unit REBUILD;

-- Zone.UX_Zone_ZoneID_Current (filtered: at most one current version of a zone)
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Zone') AND name = N'UX_Zone_ZoneID_Current')
    CREATE UNIQUE NONCLUSTERED INDEX UX_Zone_ZoneID_Current ON dbo.Zone (ZoneID) WHERE IsCurrent = 1;
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Zone') AND name = N'UX_Zone_ZoneID_Current' AND is_disabled = 1)
    ALTER INDEX UX_Zone_ZoneID_Current ON dbo.Zone REBUILD;
GO
