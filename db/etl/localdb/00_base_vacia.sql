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
-- Catálogo mínimo, vacío, para sp_baseSisIndicadores 'I': lo llena localdb/07_pruebas_fase2_inventario.sql.
IF OBJECT_ID(N'dbo.Cuadro') IS NULL
    CREATE TABLE dbo.Cuadro (CuadroID varchar(16) NOT NULL PRIMARY KEY, Titulo nvarchar(200) NOT NULL, Activo bit NOT NULL DEFAULT (1));
IF OBJECT_ID(N'dbo.CuadroFila') IS NULL
    CREATE TABLE dbo.CuadroFila (CuadroFilaID int NOT NULL PRIMARY KEY, CuadroID varchar(16) NOT NULL REFERENCES dbo.Cuadro (CuadroID),
                                 Codigo varchar(64) NULL, Calculo varchar(8) NOT NULL);
IF OBJECT_ID(N'dbo.CuadroFilaTermino') IS NULL
    CREATE TABLE dbo.CuadroFilaTermino (CuadroFilaTerminoID int IDENTITY(1, 1) NOT NULL PRIMARY KEY,
                                        CuadroFilaID int NOT NULL REFERENCES dbo.CuadroFila (CuadroFilaID) ON DELETE CASCADE,
                                        Rol char(1) NOT NULL DEFAULT ('N'), Fuente varchar(10) NOT NULL, CuentaID int NULL,
                                        IndicadorCodigo varchar(32) NULL, Factor float NOT NULL DEFAULT (1));
IF OBJECT_ID(N'dbo.IndicadorFin') IS NULL
    CREATE TABLE dbo.IndicadorFin (IndicadorFinID int NOT NULL PRIMARY KEY, Codigo varchar(32) NULL, Nombre varchar(256) NULL);
GO
