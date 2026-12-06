-- ETL: clustered indexes (= primary keys) of the dimensions. Idempotent: a key that already exists is left alone.
USE [$(DwDb)];
GO

IF OBJECT_ID(N'dbo.Unit') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Unit') AND type = 'PK')
    ALTER TABLE dbo.Unit ADD CONSTRAINT PK_Unit PRIMARY KEY (UnitKey);
IF OBJECT_ID(N'dbo.Zone') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Zone') AND type = 'PK')
    ALTER TABLE dbo.Zone ADD CONSTRAINT PK_Zone PRIMARY KEY (ZoneKey);
IF OBJECT_ID(N'dbo.Status') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Status') AND type = 'PK')
    ALTER TABLE dbo.Status ADD CONSTRAINT PK_Status PRIMARY KEY (StatusKey);
IF OBJECT_ID(N'dbo.Weather') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Weather') AND type = 'PK')
    ALTER TABLE dbo.Weather ADD CONSTRAINT PK_Weather PRIMARY KEY (WeatherKey);
IF OBJECT_ID(N'dbo.Date') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Date') AND type = 'PK')
    ALTER TABLE dbo.[Date] ADD CONSTRAINT PK_Date PRIMARY KEY (DateKey);
IF OBJECT_ID(N'dbo.Time') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID(N'dbo.Time') AND type = 'PK')
    ALTER TABLE dbo.[Time] ADD CONSTRAINT PK_Time PRIMARY KEY (TimeKey);
GO
