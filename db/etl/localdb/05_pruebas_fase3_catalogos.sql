/* =====================================================================================
   ETL RStudio · LocalDB · 05 — Pruebas de la fase 3: catálogos y opción 'C' (nunca en el servidor)

   Después de aplicar 40_catalogos_definitivas.sql (dos veces) y de cargar colocaciones.rds y
   captaciones.rds desde 2024-01 con sus scripts R contra LocalDB. Va antes de 02 y 03, que
   vacían las Tmp. Al final deja los catálogos como los deja 40 (solo la provincia 99 y el cantón
   9901) y borra sus filas de BitacoraCargaData.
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

DECLARE @ok int = 0, @total int = 0, @falla bit, @prueba uniqueidentifier = NEWID(), @desde int;
SELECT @desde = ISNULL(MAX(BitacoraID), 0) FROM dbo.BitacoraCargaData;

/* 1. 40 deja los catálogos con lo propio, las 3 correcciones y las tablas definitivas vacías */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.Provincia) = 1 AND EXISTS (SELECT 1 FROM dbo.Provincia WHERE ProvinciaID = '99' AND Origen = 'PROPIO')
   AND (SELECT COUNT(*) FROM dbo.Canton) = 1 AND EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '9901' AND Origen = 'PROPIO')
   AND (SELECT COUNT(*) FROM dbo.CorreccionGeografica) = 3
   AND NOT EXISTS (SELECT 1 FROM dbo.TipoCredito) AND NOT EXISTS (SELECT 1 FROM dbo.TipoDeposito)
   AND NOT EXISTS (SELECT 1 FROM dbo.colocaciones) AND NOT EXISTS (SELECT 1 FROM dbo.captaciones)
    BEGIN SET @ok += 1; PRINT N'OK 1 40 aplicado dos veces: provincia 99, cantón 9901, 3 correcciones, definitivas vacías'; END
ELSE PRINT N'FALLA 1';

/* 2. Correcciones fila a fila */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.fnGeoCorregido('COLOCACIONES', '13', '1402', N'1302 - BOLÍVAR') WHERE ProvinciaID = '13' AND CantonID = '1302' AND CorreccionID IS NOT NULL)
   AND EXISTS (SELECT 1 FROM dbo.fnGeoCorregido('COLOCACIONES', '14', '1402', N'1402 - GUALAQUIZA') WHERE ProvinciaID = '14' AND CantonID = '1402' AND CorreccionID IS NULL)
   AND EXISTS (SELECT 1 FROM dbo.fnGeoCorregido('CAPTACIONES', '08', '2302', N'2302 - LA CONCORDIA') WHERE ProvinciaID = '23' AND CantonID = '2302')
   AND EXISTS (SELECT 1 FROM dbo.fnGeoCorregido('COLOCACIONES', '99', 'NA', N'NA - LAS GOLONDRINAS') WHERE ProvinciaID = '99' AND CantonID = '9901')
   AND EXISTS (SELECT 1 FROM dbo.fnGeoCorregido('COLOCACIONES', '01', '0101', N'0101 - CUENCA') WHERE ProvinciaID = '01' AND CantonID = '0101' AND CorreccionID IS NULL)
    BEGIN SET @ok += 1; PRINT N'OK 2 fnGeoCorregido: 1402 Bolívar -> 1302, Gualaquiza intacto, La Concordia 08 -> 23, Las Golondrinas -> 9901'; END
ELSE PRINT N'FALLA 2';

/* 3. C de colocaciones: 24 provincias y 221 cantones nuevos, 7 tipos de crédito, sin rechazos */
DROP TABLE IF EXISTS #c;
CREATE TABLE #c (TablaDestino sysname, Estado varchar(30), FilasLeidas int, FilasInsertadas int, FilasActualizadas int, FilasRechazadas int);
INSERT INTO #c EXEC dbo.sp_colocaciones @i_opcion = 'C', @i_loteCarga = @prueba;
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.Provincia) = 25 AND (SELECT COUNT(*) FROM dbo.Canton) = 222 AND (SELECT COUNT(*) FROM dbo.TipoCredito) = 7
   AND EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'Provincia'   AND Estado = 'COMPLETADO' AND FilasInsertadas = 24  AND FilasRechazadas = 0
               AND FilasLeidas = (SELECT COUNT(*) FROM dbo.TmpColocaciones))
   AND EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'Canton'      AND Estado = 'COMPLETADO' AND FilasInsertadas = 221 AND FilasRechazadas = 0)
   AND EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'TipoCredito' AND Estado = 'COMPLETADO' AND FilasInsertadas = 7)
   AND (SELECT COUNT(*) FROM dbo.BitacoraCargaData WHERE LoteCarga = @prueba AND Proceso = 'COLOCACIONES' AND FechaFin IS NOT NULL) = 3
    BEGIN SET @ok += 1; PRINT N'OK 3 C colocaciones: 25 provincias, 222 cantones, 7 tipos de crédito, 0 rechazos, 3 filas en la bitácora'; END
ELSE PRINT N'FALLA 3';

/* 4. Nombres y mapas: los de la mayoría, sin el prefijo del código, y lo propio intacto */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '1302' AND ProvinciaID = '13' AND Nombre = N'BOLÍVAR' AND CodigoMapa = 'ec-13-bolivar')
   AND EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '1402' AND ProvinciaID = '14' AND Nombre = N'GUALAQUIZA' AND CodigoMapa = 'ec-14-gualaquiza')
   AND EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '2302' AND ProvinciaID = '23' AND Nombre = N'LA CONCORDIA')
   AND EXISTS (SELECT 1 FROM dbo.Provincia WHERE ProvinciaID = '23' AND Nombre LIKE N'Santo Domingo%' AND CodigoMapa = 'ec-sd')
   AND EXISTS (SELECT 1 FROM dbo.Provincia WHERE ProvinciaID = '01' AND Nombre = N'Azuay')
   AND EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '9901' AND Nombre = N'LAS GOLONDRINAS' AND Origen = 'PROPIO' AND FechaActualizacion IS NULL)
   AND NOT EXISTS (SELECT 1 FROM dbo.Canton WHERE Nombre LIKE N'[0-9N][0-9A]% - %')
   AND NOT EXISTS (SELECT 1 FROM dbo.Provincia WHERE Nombre LIKE N'%' + NCHAR(160) + N'%')
   AND NOT EXISTS (SELECT 1 FROM dbo.Canton WHERE Nombre LIKE N'%' + NCHAR(160) + N'%')
    BEGIN SET @ok += 1; PRINT N'OK 4 Bolívar 1302 con su mapa, Gualaquiza 1402, La Concordia en 23 (ec-sd), sin prefijos ni espacios no separables, 9901 intacto'; END
ELSE PRINT N'FALLA 4';

/* 5. C de captaciones: 5 tipos de depósito; ningún cantón nuevo */
DELETE FROM #c;
INSERT INTO #c EXEC dbo.sp_captaciones @i_opcion = 'C', @i_loteCarga = @prueba;
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.TipoDeposito) = 5 AND (SELECT COUNT(*) FROM dbo.Canton) = 222
   AND EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'TipoDeposito' AND Estado = 'COMPLETADO' AND FilasInsertadas = 5)
   AND EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'Canton' AND FilasInsertadas = 0 AND FilasRechazadas = 0)
    BEGIN SET @ok += 1; PRINT N'OK 5 C captaciones: 5 tipos de depósito y los mismos 222 cantones'; END
ELSE PRINT N'FALLA 5';

/* 6. Repetir C no inserta nada */
DELETE FROM #c;
INSERT INTO #c EXEC dbo.sp_colocaciones @i_opcion = 'C', @i_loteCarga = @prueba;
SET @total += 1;
IF NOT EXISTS (SELECT 1 FROM #c WHERE FilasInsertadas > 0 OR FilasActualizadas > 0)
    BEGIN SET @ok += 1; PRINT N'OK 6 C repetida: 0 insertadas y 0 actualizadas'; END
ELSE PRINT N'FALLA 6';

/* 7. Una fila con un cantón que no se puede corregir se rechaza y la bitácora lo marca */
INSERT INTO dbo.TmpColocaciones (fecha, FechaID, cod_pro, cod_can, name_pro, name_cant, hc_prov, hc_cant, RUC, name_credito, VENCER, DEVENGA, VENCIDA, TOTAL)
VALUES ('2099-01-01', 54452, '07', '#N/D', N'07 - El Oro', N'#N/D', 'ec-eo', NULL, '0190055965001', N'Consumo', 1, 0, 0, 1);
DELETE FROM #c;
INSERT INTO #c EXEC dbo.sp_colocaciones @i_opcion = 'C', @i_loteCarga = @prueba;
DELETE FROM dbo.TmpColocaciones WHERE FechaID = 54452;
SET @total += 1;
IF EXISTS (SELECT 1 FROM #c WHERE TablaDestino = 'Canton' AND Estado = 'COMPLETADO_CON_OBSERVACIONES' AND FilasRechazadas = 1 AND FilasInsertadas = 0)
   AND (SELECT COUNT(*) FROM dbo.Canton) = 222
    BEGIN SET @ok += 1; PRINT N'OK 7 cantón #N/D: 1 fila rechazada, COMPLETADO_CON_OBSERVACIONES, ningún cantón nuevo'; END
ELSE PRINT N'FALLA 7';

/* 8. El rol ejecuta C pero no escribe los catálogos directamente */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
DELETE FROM #c;
EXECUTE AS USER = N'etl_prueba';
    INSERT INTO #c EXEC dbo.sp_captaciones @i_opcion = 'C', @i_loteCarga = @prueba;
    SET @falla = 0;
    BEGIN TRY INSERT INTO dbo.Canton (CantonID, ProvinciaID, Nombre) VALUES ('0199', '01', N'PRUEBA'); END TRY
    BEGIN CATCH SET @falla = 1; END CATCH
REVERT;
SET @total += 1;
IF (SELECT COUNT(*) FROM #c) = 3 AND @falla = 1
    BEGIN SET @ok += 1; PRINT N'OK 8 el rol ejecuta C (EXECUTE AS OWNER) y no inserta en Canton directamente'; END
ELSE PRINT N'FALLA 8';
ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;

/* 9. sp_catalogosEtl no se ejecuta suelto */
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_catalogosEtl @i_proceso = 'COLOCACIONES'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50120 SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 9 sp_catalogosEtl sin #geo: error 50120'; END ELSE PRINT N'FALLA 9';

/* 10. Las restricciones rechazan un cantón que no empieza por su provincia */
SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.Canton (CantonID, ProvinciaID, Nombre) VALUES ('0201', '01', N'PRUEBA'); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 10 CK_Canton_ID rechaza 0201 en la provincia 01'; END ELSE PRINT N'FALLA 10';

DELETE FROM dbo.Canton WHERE Origen = 'RDS';
DELETE FROM dbo.Provincia WHERE Origen = 'RDS';
DELETE FROM dbo.TipoCredito;
DELETE FROM dbo.TipoDeposito;
DELETE FROM dbo.BitacoraCargaData WHERE BitacoraID > @desde;
DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba;

PRINT CONCAT(N'==> Fase 3 (catálogos): ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de la fase 3.', 1;
GO
