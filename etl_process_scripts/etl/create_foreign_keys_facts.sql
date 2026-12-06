-- ETL: foreign keys of the fact table to the dimensions. Idempotent.
USE [$(DwDb)];
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Date')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Date FOREIGN KEY (DateKey) REFERENCES dbo.[Date] (DateKey);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Time')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Time FOREIGN KEY (TimeKey) REFERENCES dbo.[Time] (TimeKey);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Unit')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Unit FOREIGN KEY (UnitKey) REFERENCES dbo.Unit (UnitKey);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Zone')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Zone FOREIGN KEY (ZoneKey) REFERENCES dbo.Zone (ZoneKey);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Status')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Status FOREIGN KEY (StatusKey) REFERENCES dbo.Status (StatusKey);
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'FK_EnergyProduction_Weather')
    ALTER TABLE dbo.EnergyProduction ADD CONSTRAINT FK_EnergyProduction_Weather FOREIGN KEY (WeatherKey) REFERENCES dbo.Weather (WeatherKey);
GO
