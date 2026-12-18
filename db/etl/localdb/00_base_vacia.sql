/* =====================================================================================
   ETL RStudio · LocalDB · 00 — Base idce_bco_coop mínima para probar los ETL (nunca en el servidor)

   dbo.Ifi con dos entidades (BP. AUSTRO y BP. MACHALA), para que la validación 'V' tenga contra
   qué cruzar los RUC, y dbo.Cuenta y dbo.B11 vacías para sp_baseSis. Borrar después con db/fase3/localdb/99_borrar.sql.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
IF DB_ID(N'idce_bco_coop') IS NULL
    CREATE DATABASE idce_bco_coop;
GO
USE idce_bco_coop;
GO
IF OBJECT_ID(N'dbo.Ifi') IS NULL
BEGIN
    CREATE TABLE dbo.Ifi (IFIID int IDENTITY(1, 1) NOT NULL PRIMARY KEY, RUC varchar(15) NOT NULL,
                          Nombre varchar(256) NULL, TipoEntidad varchar(8) NULL, Segmento smallint NULL);
    INSERT INTO dbo.Ifi (RUC, Nombre, TipoEntidad, Segmento)
    VALUES ('0190055965001', 'BP. AUSTRO', 'BP', 2), ('0790002350001', 'BP. MACHALA', 'BP', 2);
END
GO
-- Vacías, con la forma del servidor: las llena localdb/04_pruebas_fase2_basesis.sql.
IF OBJECT_ID(N'dbo.Cuenta') IS NULL
    CREATE TABLE dbo.Cuenta (CuentaID numeric(9, 0) NOT NULL PRIMARY KEY, Nombre varchar(256) NULL);
IF OBJECT_ID(N'dbo.B11') IS NULL
    CREATE TABLE dbo.B11 (FechaID int NOT NULL, IFIID int NOT NULL, CuentaID int NOT NULL, Saldo money NULL);
GO
