-- ETL: the primary key and the nonclustered indexes of the fact table (the source key ProductionLogID and the foreign keys used for filtering).
-- Idempotent: a missing index is created, a DISABLED one (see disable_constraints_facts.sql) is rebuilt, an existing enabled one is
-- left alone. On the partitioned warehouse (EcoVoltDW_Part) a unique index must be aligned with the partitioning, so it includes DateKey.
USE [$(DwDb)];
GO

DECLARE @partitioned BIT = CASE WHEN EXISTS (SELECT 1 FROM sys.partition_schemes WHERE name = N'PS_EnergyProduction_DateKey') THEN 1 ELSE 0 END;

-- EnergyProduction.PK_EnergyProduction
IF NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND type = 'PK')
BEGIN
    IF @partitioned = 1
        ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT PK_EnergyProduction PRIMARY KEY NONCLUSTERED (EnergyProductionID, DateKey);
    ELSE
        ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT PK_EnergyProduction PRIMARY KEY NONCLUSTERED (EnergyProductionID);
END

-- EnergyProduction.UX_EnergyProduction_ProductionLogID
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'UX_EnergyProduction_ProductionLogID')
BEGIN
    IF @partitioned = 1
        CREATE UNIQUE NONCLUSTERED INDEX UX_EnergyProduction_ProductionLogID ON dbo.EnergyProduction (ProductionLogID, DateKey);
    ELSE
        CREATE UNIQUE NONCLUSTERED INDEX UX_EnergyProduction_ProductionLogID ON dbo.EnergyProduction (ProductionLogID);
END
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'UX_EnergyProduction_ProductionLogID' AND is_disabled = 1)
    ALTER INDEX UX_EnergyProduction_ProductionLogID ON dbo.EnergyProduction REBUILD;

-- EnergyProduction.IX_EnergyProduction_UnitKey
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_UnitKey')
    CREATE NONCLUSTERED INDEX IX_EnergyProduction_UnitKey ON dbo.EnergyProduction (UnitKey);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_UnitKey' AND is_disabled = 1)
    ALTER INDEX IX_EnergyProduction_UnitKey ON dbo.EnergyProduction REBUILD;

-- EnergyProduction.IX_EnergyProduction_ZoneKey
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_ZoneKey')
    CREATE NONCLUSTERED INDEX IX_EnergyProduction_ZoneKey ON dbo.EnergyProduction (ZoneKey);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_ZoneKey' AND is_disabled = 1)
    ALTER INDEX IX_EnergyProduction_ZoneKey ON dbo.EnergyProduction REBUILD;

-- EnergyProduction.IX_EnergyProduction_WeatherKey
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_WeatherKey')
    CREATE NONCLUSTERED INDEX IX_EnergyProduction_WeatherKey ON dbo.EnergyProduction (WeatherKey);
ELSE IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'IX_EnergyProduction_WeatherKey' AND is_disabled = 1)
    ALTER INDEX IX_EnergyProduction_WeatherKey ON dbo.EnergyProduction REBUILD;
GO
