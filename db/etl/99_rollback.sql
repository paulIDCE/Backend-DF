/* =====================================================================================
   ETL RStudio · 99 — Volver atrás los objetos de los ETL de los .rds

   Fase 3: borra dbo.colocaciones y dbo.captaciones (con sus datos), dbo.sp_catalogosEtl,
   dbo.fnGeoCorregido, dbo.CorreccionGeografica, dbo.Canton, dbo.Provincia, dbo.TipoCredito y
   dbo.TipoDeposito. Las opciones 'C' de sp_colocaciones y sp_captaciones quedan sin efecto
   (fallan con el error 50112) hasta volver a ejecutar 40_catalogos_definitivas.sql.
   Fase 2: borra dbo.sp_baseSisIndicadores, dbo.TmpBaseSisInventario, dbo.sp_baseSis,
   dbo.TmpBaseSis, dbo.TmpBaseSisEntidad, dbo.sp_captaciones y dbo.TmpCaptaciones.
   Fase 1: borra dbo.sp_colocaciones y dbo.TmpColocaciones.
   Fase 0: borra el rol etl_carga (si no tiene miembros) y las tablas de registro
   ObservacionesCargaTmp y BitacoraCargaData, con todo su historial.

   Las fases siguientes agregan aquí sus Tmp*, sp_<proceso> y tablas definitivas, por encima de
   esta sección, para que se borren antes que las tablas de registro.

   No toca B11, Ifi, IfiPeriodo, IndicadorFin, IndicadorData, B11Temp ni sp_etl_bce.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

/* ---------- Fase 3 ---------- */
DROP TABLE IF EXISTS dbo.colocaciones;
DROP TABLE IF EXISTS dbo.captaciones;
DROP PROCEDURE IF EXISTS dbo.sp_catalogosEtl;
DROP FUNCTION IF EXISTS dbo.fnGeoCorregido;
DROP TABLE IF EXISTS dbo.CorreccionGeografica;
DROP TABLE IF EXISTS dbo.Canton;
DROP TABLE IF EXISTS dbo.Provincia;
DROP TABLE IF EXISTS dbo.TipoCredito;
DROP TABLE IF EXISTS dbo.TipoDeposito;
GO

/* ---------- Fase 2 ---------- */
DROP PROCEDURE IF EXISTS dbo.sp_baseSisIndicadores;
DROP TABLE IF EXISTS dbo.TmpBaseSisInventario;
DROP PROCEDURE IF EXISTS dbo.sp_baseSis;
DROP TABLE IF EXISTS dbo.TmpBaseSis;
DROP TABLE IF EXISTS dbo.TmpBaseSisEntidad;
DROP PROCEDURE IF EXISTS dbo.sp_captaciones;
DROP TABLE IF EXISTS dbo.TmpCaptaciones;
GO

/* ---------- Fase 1 ---------- */
DROP PROCEDURE IF EXISTS dbo.sp_colocaciones;
DROP TABLE IF EXISTS dbo.TmpColocaciones;
GO

/* ---------- Fase 0 ---------- */
IF DATABASE_PRINCIPAL_ID(N'etl_carga') IS NOT NULL
BEGIN
    IF EXISTS (SELECT 1 FROM sys.database_role_members WHERE role_principal_id = DATABASE_PRINCIPAL_ID(N'etl_carga'))
        PRINT N'El rol etl_carga tiene miembros: se conserva. Quitar los miembros (ALTER ROLE etl_carga DROP MEMBER ...) y repetir.';
    ELSE
    BEGIN
        DROP ROLE etl_carga;
        PRINT N'Borrado el rol etl_carga';
    END
END
GO
DROP TABLE IF EXISTS dbo.BitacoraCargaData;
DROP TABLE IF EXISTS dbo.ObservacionesCargaTmp;
GO

PRINT N'==> 99_rollback (ETL RStudio): OK';
GO
