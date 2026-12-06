-- ETL: clustered columnstore index of the fact table EnergyProduction (CCI_EnergyProduction).  Idempotent.
-- Created AFTER the load when it does not exist (a columnstore built over loaded data gets full, ordered row groups);
-- when it already exists the rows loaded in the meantime are compressed (REORGANIZE ... COMPRESS_ALL_ROW_GROUPS) instead.
-- The layout of the warehouse is detected: on the partition scheme PS_EnergyProduction_DateKey when it exists (EcoVoltDW_Part).
-- ORDER needs SQL Server 2022+.
USE [$(DwDb)];
GO

SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.EnergyProduction') AND name = N'CCI_EnergyProduction')
BEGIN
    IF EXISTS (SELECT 1 FROM sys.partition_schemes WHERE name = N'PS_EnergyProduction_DateKey')
        EXEC (N'CREATE CLUSTERED COLUMNSTORE INDEX CCI_EnergyProduction ON dbo.EnergyProduction ORDER (DateKey) ON PS_EnergyProduction_DateKey (DateKey);');
    ELSE
        EXEC (N'CREATE CLUSTERED COLUMNSTORE INDEX CCI_EnergyProduction ON dbo.EnergyProduction ORDER (DateKey);');
    SELECT 'CCI_EnergyProduction created' AS Step;
END
ELSE
BEGIN
    ALTER INDEX CCI_EnergyProduction ON dbo.EnergyProduction REORGANIZE WITH (COMPRESS_ALL_ROW_GROUPS = ON);
    SELECT 'CCI_EnergyProduction: delta rowgroups compressed' AS Step;
END;

SELECT rg.partition_number AS [Partition], rg.state_description AS RowgroupState, COUNT(*) AS Rowgroups, SUM(rg.total_rows) AS [Rows]
FROM sys.column_store_row_groups AS rg
WHERE rg.object_id = OBJECT_ID(N'dbo.EnergyProduction')
GROUP BY rg.partition_number, rg.state_description
ORDER BY rg.partition_number, rg.state_description;
GO
