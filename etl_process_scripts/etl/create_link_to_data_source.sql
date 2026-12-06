-- ETL: the connection from the data warehouse instance to the source database PowerMaster (instance "mssql-source-db").
-- It is a LINKED SERVER named POWERSRC; the load scripts read PowerMaster through it directly (POWERSRC.PowerMaster.dbo.<table>,
-- or OPENQUERY for the large reads of ProductionLog), so no temporary table is ever created for the data of the source database.
-- Idempotent: an existing link is dropped and created again. The link is a setting of the SQL Server instance, not a table:
-- it is not removed by delete_temporary_tables.sql and it is created once for all the following scripts.
--
-- sqlcmd variables:  SourceHost / SourceUser / SourcePassword   the instance with PowerMaster (docker service name, e.g. mssql-source-db)
USE master;
GO

IF EXISTS (SELECT 1 FROM sys.servers WHERE name = N'POWERSRC')
    EXEC sp_dropserver @server = N'POWERSRC', @droplogins = N'droplogins';
EXEC sp_addlinkedserver @server = N'POWERSRC', @srvproduct = N'', @provider = N'MSOLEDBSQL', @datasrc = N'$(SourceHost)',
                        @provstr = N'TrustServerCertificate=yes;Encrypt=optional';
EXEC sp_addlinkedsrvlogin @rmtsrvname = N'POWERSRC', @useself = N'False', @locallogin = NULL,
                          @rmtuser = N'$(SourceUser)', @rmtpassword = N'$(SourcePassword)';
GO

-- the link must reach the database PowerMaster
SELECT 'linked server POWERSRC -> $(SourceHost)' AS Step, COUNT(*) AS ReadingsInSource FROM POWERSRC.PowerMaster.dbo.ProductionLog;
GO
