/* =====================================================================================
   ETL RStudio · LocalDB · 02 — Pruebas de la fase 1 (nunca en el servidor)

   Después de cargar colocaciones.rds desde 2024-01 con tools/etl/r/etl_colocaciones.R contra
   LocalDB. Al final vacía TmpColocaciones (prueba de la opción 'T').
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

DECLARE @ok int = 0, @total int = 0, @falla bit, @n int, @lote uniqueidentifier, @prueba uniqueidentifier = NEWID();

SELECT TOP 1 @lote = LoteCarga FROM dbo.ObservacionesCargaTmp
WHERE Proceso = 'COLOCACIONES' AND Tipo = 'RESUMEN_CARGA' ORDER BY ObservacionID DESC;

/* 1. La carga dejó 535 067 filas en 32 meses, de 2024-01 a 2026-08 */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.TmpColocaciones) = 535067
   AND (SELECT COUNT(DISTINCT FechaID) FROM dbo.TmpColocaciones) = 32
   AND (SELECT MIN(FechaID) FROM dbo.TmpColocaciones) = 27058
   AND (SELECT MAX(FechaID) FROM dbo.TmpColocaciones) = 28001
    BEGIN SET @ok += 1; PRINT N'OK 1 TmpColocaciones: 535 067 filas, 32 meses, 2024-01 a 2026-08'; END
ELSE PRINT N'FALLA 1';

/* 2. Resumen con cuadre OK; el único ERROR es 2026-08 sin cooperativas (MES_INCOMPLETO) */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RESUMEN_CARGA'
           AND Filas = 535067 AND LEN(HashArchivo) = 64 AND Detalle LIKE N'%cuadre OK%')
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Severidad = 'ERROR' AND Tipo <> 'RESUMEN_CARGA') = 1
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'MES_INCOMPLETO' AND Severidad = 'ERROR'
               AND FechaID = 28001 AND Clave = N'Sector=Sector Financiero Popular y Solidario' AND Filas = 0)
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote
                   AND (ArchivoOrigen IS NULL OR FechaArchivo IS NULL OR HashArchivo IS NULL))
    BEGIN SET @ok += 1; PRINT N'OK 2 RESUMEN_CARGA con cuadre OK; único ERROR: 2026-08 sin cooperativas (MES_INCOMPLETO); todas las filas con el archivo'; END
ELSE PRINT N'FALLA 2';

/* 3. RUC_SIN_IFI: todos los RUC menos los 2 que hay en Ifi */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RUC_SIN_IFI')
   = (SELECT COUNT(DISTINCT RUC) FROM dbo.TmpColocaciones) - 2
    BEGIN SET @ok += 1; PRINT N'OK 3 RUC_SIN_IFI = RUC distintos - 2 de Ifi'; END
ELSE PRINT N'FALLA 3';

/* 4. Hallazgos conocidos del .rds desde 2024: cantón 1402 también llamado "1302 - BOLÍVAR", provincia 99 */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'CANTON_VARIOS_NOMBRES' AND Clave = N'cod_can=1402')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'PROVINCIA_INVALIDA')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'TOTAL_NO_CUADRA')
    BEGIN SET @ok += 1; PRINT N'OK 4 cantón 1402, provincia inválida y TOTAL que no cuadra quedan anotados'; END
ELSE PRINT N'FALLA 4';

/* 5. Mes sintético: clave duplicada (AVISO) y campo vacío (ERROR), con @i_fechaid */
INSERT INTO dbo.TmpColocaciones (fecha, FechaID, cod_pro, cod_can, name_pro, name_cant, hc_prov, hc_cant, RUC,
                                 name_efi, Tamanio, Sector, name_credito, VENCER, DEVENGA, VENCIDA, TOTAL)
VALUES ('2099-01-01', 54452, '01', '0101', N'01 - Azuay', N'0101 - CUENCA', 'ec-az', 'ec-01-cuenca', '0190055965001',
        N'BP. AUSTRO', N'Banco Privado Mediano', N'Sector Financiero Privado', N'Consumo', 10, 1, 1, 12),
       ('2099-01-01', 54452, '01', '0101', N'01 - Azuay', N'0101 - CUENCA', 'ec-az', 'ec-01-cuenca', '0190055965001',
        N'BP. AUSTRO', N'Banco Privado Mediano', N'Sector Financiero Privado', N'Consumo', 5, 0, 0, 5),
       ('2099-01-01', 54452, '01', '0101', N'01 - Azuay', N'0101 - CUENCA', 'ec-az', 'ec-01-cuenca', NULL,
        NULL, NULL, NULL, N'Consumo', 1, 0, 0, 1);
CREATE TABLE #v (Severidad varchar(10), Tipo varchar(40), Observaciones int, Filas int);
INSERT INTO #v EXEC dbo.sp_colocaciones @i_opcion = 'V', @i_loteCarga = @prueba, @i_fechaid = 54452;
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'CLAVE_DUPLICADA' AND Severidad = 'AVISO'
           AND FechaID = 54452 AND Filas = 2 AND ValorControl = 17 AND Origen = 'SQL')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'CAMPO_VACIO' AND Severidad = 'ERROR' AND Filas = 1)
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND FechaID <> 54452)
   AND EXISTS (SELECT 1 FROM #v WHERE Tipo = 'CAMPO_VACIO' AND Severidad = 'ERROR')
    BEGIN SET @ok += 1; PRINT N'OK 5 V con @i_fechaid: CLAVE_DUPLICADA (suma 17) y CAMPO_VACIO ERROR, solo de ese mes'; END
ELSE PRINT N'FALLA 5';

/* 6. BD devuelve las dos filas repetidas del mes sintético */
SELECT TOP 0 *, CAST(0 AS int) AS Repeticiones INTO #bd FROM dbo.TmpColocaciones;
INSERT INTO #bd EXEC dbo.sp_colocaciones @i_opcion = 'BD', @i_fechaid = 54452;
SET @total += 1;
IF (SELECT COUNT(*) FROM #bd WHERE Repeticiones = 2) = 2
    BEGIN SET @ok += 1; PRINT N'OK 6 BD devuelve las 2 filas repetidas'; END
ELSE PRINT N'FALLA 6';

/* 7. R por mes */
CREATE TABLE #r (FechaID int, fecha date, Filas int, VENCER decimal(38,4), DEVENGA decimal(38,4), VENCIDA decimal(38,4), TOTAL decimal(38,4));
INSERT INTO #r EXEC dbo.sp_colocaciones @i_opcion = 'R', @i_fechaid = 54452;
SET @total += 1;
IF EXISTS (SELECT 1 FROM #r WHERE FechaID = 54452 AND Filas = 3 AND TOTAL = 18 AND VENCER = 16) AND (SELECT COUNT(*) FROM #r) = 1
    BEGIN SET @ok += 1; PRINT N'OK 7 R devuelve filas y sumas del mes'; END
ELSE PRINT N'FALLA 7';
DELETE FROM dbo.TmpColocaciones WHERE FechaID = 54452;

/* 8. Opción inválida: error 50111 y ERROR_VALIDACION en el lote */
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_colocaciones @i_opcion = 'X', @i_loteCarga = @prueba; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50111 SET @falla = 1; END CATCH
IF @falla = 1 AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'ERROR_VALIDACION' AND Severidad = 'ERROR')
    BEGIN SET @ok += 1; PRINT N'OK 8 opción inválida: error 50111 registrado como ERROR_VALIDACION'; END
ELSE PRINT N'FALLA 8';

/* 9. V sin lote */
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_colocaciones @i_opcion = 'V'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50110 SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 9 V sin @i_loteCarga: error 50110'; END ELSE PRINT N'FALLA 9';

/* 10-12. Rol etl_carga: inserta en la Tmp, no la borra directo, la vacía con 'T' */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
EXECUTE AS USER = N'etl_prueba';
    SET @total += 1; SET @falla = 0;
    BEGIN TRY
        INSERT INTO dbo.TmpColocaciones (fecha, FechaID, RUC, TOTAL) VALUES ('2099-02-01', 54480, '0190055965001', 1);
    END TRY BEGIN CATCH SET @falla = 1; END CATCH
    IF @falla = 0 BEGIN SET @ok += 1; PRINT N'OK 10 el rol inserta en TmpColocaciones'; END ELSE PRINT N'FALLA 10';

    SET @total += 1; SET @falla = 0;
    BEGIN TRY DELETE FROM dbo.TmpColocaciones WHERE FechaID = 54480; END TRY BEGIN CATCH SET @falla = 1; END CATCH
    IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 11 el rol no borra TmpColocaciones directamente'; END ELSE PRINT N'FALLA 11';

    EXEC dbo.sp_colocaciones @i_opcion = 'T';
REVERT;
SET @total += 1;
IF NOT EXISTS (SELECT 1 FROM dbo.TmpColocaciones)
    BEGIN SET @ok += 1; PRINT N'OK 12 el rol vacía TmpColocaciones con T (EXECUTE AS OWNER)'; END
ELSE PRINT N'FALLA 12';

ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;
DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba;

PRINT CONCAT(N'==> Fase 1: ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de la fase 1.', 1;
GO
