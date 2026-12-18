/* =====================================================================================
   ETL RStudio · Fase 0 · 01 — Rol del ETL (etl_carga) y su usuario

   El script R se conecta con un usuario propio, nunca con `sa` (riesgo E7 del informe:
   dbo.sp_etl_bce guarda la contraseña de `sa` en texto plano). El rol etl_carga puede:
     - escribir y leer ObservacionesCargaTmp (R registra el resumen y sus errores);
     - leer BitacoraCargaData (la escriben los sp_<proceso>, no R);
     - en cada fase siguiente, su script agrega INSERT/SELECT sobre su Tmp* y EXECUTE sobre su
       sp_<proceso>. Ninguna fase le da permisos directos sobre B11, Ifi ni las tablas
       definitivas: los sp_<proceso> las modifican por encadenamiento de propiedad (dueño dbo).

   El encadenamiento de propiedad no cubre TRUNCATE: la opción 'T' de cada sp_<proceso> debe
   declararse WITH EXECUTE AS OWNER.

   Nadie del rol puede borrar ni cambiar filas de ObservacionesCargaTmp: es el registro de auditoría.

   Idempotente. Requiere 00_registro_carga.sql.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;
GO

IF OBJECT_ID(N'dbo.ObservacionesCargaTmp') IS NULL OR OBJECT_ID(N'dbo.BitacoraCargaData') IS NULL
    THROW 50100, N'Falta 00_registro_carga.sql: ejecutarlo antes.', 1;
GO

IF DATABASE_PRINCIPAL_ID(N'etl_carga') IS NULL
BEGIN
    CREATE ROLE etl_carga AUTHORIZATION dbo;
    PRINT N'Creado el rol etl_carga';
END
GO

GRANT SELECT, INSERT ON dbo.ObservacionesCargaTmp TO etl_carga;
GRANT SELECT         ON dbo.BitacoraCargaData     TO etl_carga;
DENY  UPDATE, DELETE ON dbo.ObservacionesCargaTmp TO etl_carga;
GO

/* -------------------------------------------------------------------------------------
   Usuario del ETL (ejecutar UNA vez, a mano, con una contraseña generada por ustedes).
   No dejar contraseñas en este archivo ni en el repositorio: el script R la lee de las
   variables de entorno ETL_SQL_USER / ETL_SQL_PASSWORD (ver tools/etl/r/.Renviron.example).

   USE master;
   CREATE LOGIN etl_df WITH PASSWORD = N'<contraseña fuerte>', CHECK_POLICY = ON;
   GO
   USE idce_bco_coop;
   CREATE USER etl_df FOR LOGIN etl_df WITH DEFAULT_SCHEMA = dbo;
   ALTER ROLE etl_carga ADD MEMBER etl_df;
   GO
   ------------------------------------------------------------------------------------- */

PRINT N'==> 01_seguridad_etl: OK';
GO
