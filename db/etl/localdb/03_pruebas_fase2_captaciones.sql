/* =====================================================================================
   ETL RStudio · LocalDB · 03 — Pruebas de captaciones (fase 2) (nunca en el servidor)

   Después de cargar captaciones.rds desde 2024-01 con tools/etl/r/etl_captaciones.R contra
   LocalDB. Al final vacía TmpCaptaciones (prueba de la opción 'T').
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
-- sqlcmd ejecuta todos los -i en la misma conexión: las # del script anterior chocarían al compilar.
DROP TABLE IF EXISTS #v, #r, #bd, #c;
GO
SET NOCOUNT ON;

DECLARE @ok int = 0, @total int = 0, @falla bit, @lote uniqueidentifier, @prueba uniqueidentifier = NEWID();

SELECT TOP 1 @lote = LoteCarga FROM dbo.ObservacionesCargaTmp
WHERE Proceso = 'CAPTACIONES' AND Tipo = 'RESUMEN_CARGA' ORDER BY ObservacionID DESC;

/* 1. 273 866 filas en 32 meses, de 2024-01 a 2026-08 */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.TmpCaptaciones) = 273866
   AND (SELECT COUNT(DISTINCT FechaID) FROM dbo.TmpCaptaciones) = 32
   AND (SELECT MIN(FechaID) FROM dbo.TmpCaptaciones) = 27058
   AND (SELECT MAX(FechaID) FROM dbo.TmpCaptaciones) = 28001
    BEGIN SET @ok += 1; PRINT N'OK 1 TmpCaptaciones: 273 866 filas, 32 meses, 2024-01 a 2026-08'; END
ELSE PRINT N'FALLA 1';

/* 2. Cuadre OK; único ERROR: 2026-08 sin cooperativas */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RESUMEN_CARGA'
           AND Filas = 273866 AND Detalle LIKE N'%cuadre OK%')
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Severidad = 'ERROR' AND Tipo <> 'RESUMEN_CARGA') = 1
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'MES_INCOMPLETO' AND Severidad = 'ERROR'
               AND FechaID = 28001 AND Clave = N'Sector=Sector Financiero Popular y Solidario')
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote
                   AND (ArchivoOrigen IS NULL OR FechaArchivo IS NULL OR HashArchivo IS NULL))
    BEGIN SET @ok += 1; PRINT N'OK 2 cuadre OK; único ERROR: 2026-08 sin cooperativas (MES_INCOMPLETO); todas las filas con el archivo'; END
ELSE PRINT N'FALLA 2';

/* 3. Tamaño -> Tamano, tildes y enteros */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.TmpCaptaciones WHERE Tamano = N'Banco Privado Pequeño')
   AND EXISTS (SELECT 1 FROM dbo.TmpCaptaciones WHERE name_final_canton = N'0115 - CAMILO PONCE ENRÍQUEZ')
   AND NOT EXISTS (SELECT 1 FROM dbo.TmpCaptaciones WHERE Tamano IS NULL)
    BEGIN SET @ok += 1; PRINT N'OK 3 Tamaño llega como Tamano y los textos conservan sus tildes'; END
ELSE PRINT N'FALLA 3';

/* 4. RUC_SIN_IFI: todos los RUC menos los 2 que hay en Ifi; cantones fuera de su provincia anotados */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RUC_SIN_IFI')
   = (SELECT COUNT(DISTINCT RUC) FROM dbo.TmpCaptaciones) - 2
   AND (SELECT SUM(Filas) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'CANTON_INVALIDO') = 223
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'MAPA_REPETIDO' AND Clave LIKE N'shp_pro=%')
    BEGIN SET @ok += 1; PRINT N'OK 4 RUC_SIN_IFI, 223 filas con cantón fuera de su provincia y mapa de provincia repetido'; END
ELSE PRINT N'FALLA 4';

/* 5. Mes sintético: clave duplicada (AVISO) */
INSERT INTO dbo.TmpCaptaciones (fecha, FechaID, cod_prov, cod_cant, name_final_prov, name_final_canton, shp_pro, shp_can,
                                RUC, IFI, Tamano, Sector, tipo_deposito, Saldo, Cuentas, Clientes)
VALUES ('2099-01-01', 54452, '01', '0101', N'01 - Azuay', N'0101 - CUENCA', 'ec-az', 'ec-01-cuenca', '0190055965001',
        N'BP. AUSTRO', N'Banco Privado Mediano', N'Sistema Financiero Privado', N'Dep. Ahorro', 100, 3, 2),
       ('2099-01-01', 54452, '01', '0101', N'01 - Azuay', N'0101 - CUENCA', 'ec-az', 'ec-01-cuenca', '0190055965001',
        N'BP. AUSTRO', N'Banco Privado Mediano', N'Sistema Financiero Privado', N'Dep. Ahorro', 50, 1, 1);
DROP TABLE IF EXISTS #v, #r;
CREATE TABLE #v (Severidad varchar(10), Tipo varchar(40), Observaciones int, Filas int);
INSERT INTO #v EXEC dbo.sp_captaciones @i_opcion = 'V', @i_loteCarga = @prueba, @i_fechaid = 54452;
CREATE TABLE #r (FechaID int, fecha date, Filas int, Saldo decimal(38,4), Cuentas bigint, Clientes bigint);
INSERT INTO #r EXEC dbo.sp_captaciones @i_opcion = 'R', @i_fechaid = 54452;
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'CLAVE_DUPLICADA' AND FechaID = 54452
           AND Filas = 2 AND ValorControl = 150)
   AND EXISTS (SELECT 1 FROM #r WHERE Filas = 2 AND Saldo = 150 AND Cuentas = 4 AND Clientes = 3)
    BEGIN SET @ok += 1; PRINT N'OK 5 V marca la clave duplicada (suma 150) y R suma Saldo, Cuentas y Clientes'; END
ELSE PRINT N'FALLA 5';
DELETE FROM dbo.TmpCaptaciones WHERE FechaID = 54452;

/* 6. Opción inválida */
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_captaciones @i_opcion = 'X', @i_loteCarga = @prueba; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50111 SET @falla = 1; END CATCH
IF @falla = 1 AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'ERROR_VALIDACION')
    BEGIN SET @ok += 1; PRINT N'OK 6 opción inválida: error 50111 registrado como ERROR_VALIDACION'; END
ELSE PRINT N'FALLA 6';

/* 7. El rol vacía la Tmp con 'T' */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
EXECUTE AS USER = N'etl_prueba';
    EXEC dbo.sp_captaciones @i_opcion = 'T';
REVERT;
SET @total += 1;
IF NOT EXISTS (SELECT 1 FROM dbo.TmpCaptaciones)
    BEGIN SET @ok += 1; PRINT N'OK 7 el rol vacía TmpCaptaciones con T'; END
ELSE PRINT N'FALLA 7';

ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;
DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba;

PRINT CONCAT(N'==> Fase 2 (captaciones): ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de captaciones.', 1;
GO
