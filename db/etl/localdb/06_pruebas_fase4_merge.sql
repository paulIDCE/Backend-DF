/* =====================================================================================
   ETL RStudio · LocalDB · 06 — Pruebas de la fase 4: opción 'M' de colocaciones y captaciones
   (nunca en el servidor)

   Después de 40_catalogos_definitivas.sql y de cargar colocaciones.rds y captaciones.rds con
   --hasta=2026-07 contra LocalDB (sin el 2026-08 incompleto, que es ERROR). Va después de 05 y
   antes de 02 y 03, que vacían las Tmp. Llena los catálogos con 'C' y da de alta en Ifi las
   entidades de las Tmp salvo las dos de segundo piso (como en el servidor). Al final deja las
   definitivas vacías, los catálogos como los deja 40, Ifi con sus 2 filas y la Tmp como estaba.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
-- sqlcmd ejecuta todos los -i en la misma conexión: las # del script anterior chocarían al compilar.
DROP TABLE IF EXISTS #v, #r, #bd, #c, #b, #ifiPrueba, #copia, #antes;
GO
SET NOCOUNT ON;

DECLARE @ok int = 0, @total int = 0, @falla int, @desde int, @obsDesde int, @lote uniqueidentifier, @loteCap uniqueidentifier,
        @mes int, @primerMes int, @ruc varchar(20), @filas int;
SELECT @desde = ISNULL(MAX(BitacoraID), 0) FROM dbo.BitacoraCargaData;
SELECT @obsDesde = ISNULL(MAX(ObservacionID), 0) FROM dbo.ObservacionesCargaTmp;
SELECT TOP (1) @lote = LoteCarga FROM dbo.ObservacionesCargaTmp WHERE Proceso = 'COLOCACIONES' ORDER BY FechaRegistro DESC, ObservacionID DESC;
SELECT TOP (1) @loteCap = LoteCarga FROM dbo.ObservacionesCargaTmp WHERE Proceso = 'CAPTACIONES' ORDER BY FechaRegistro DESC, ObservacionID DESC;
SELECT @primerMes = MIN(FechaID), @mes = MAX(FechaID) FROM dbo.TmpColocaciones;

IF EXISTS (SELECT 1 FROM dbo.colocaciones) OR EXISTS (SELECT 1 FROM dbo.captaciones) OR NOT EXISTS (SELECT 1 FROM dbo.TmpColocaciones)
    OR NOT EXISTS (SELECT 1 FROM dbo.TmpCaptaciones)
    THROW 50092, N'06: hacen falta las Tmp cargadas y las definitivas vacías.', 1;

CREATE TABLE #c (TablaDestino sysname, Estado varchar(30), FilasLeidas int, FilasInsertadas int, FilasActualizadas int, FilasRechazadas int);
INSERT INTO #c EXEC dbo.sp_colocaciones @i_opcion = 'C';
INSERT INTO #c EXEC dbo.sp_captaciones  @i_opcion = 'C';

CREATE TABLE #ifiPrueba (IFIID int PRIMARY KEY);
INSERT INTO dbo.Ifi (RUC, Nombre, TipoEntidad)
OUTPUT inserted.IFIID INTO #ifiPrueba (IFIID)
SELECT r.RUC, 'PRUEBA 06', 'XX'
FROM (SELECT RUC FROM dbo.TmpColocaciones UNION SELECT RUC FROM dbo.TmpCaptaciones) AS r
WHERE r.RUC NOT IN ('1791708040001', '1768168480001') AND NOT EXISTS (SELECT 1 FROM dbo.Ifi AS i WHERE i.RUC = r.RUC);

CREATE TABLE #b (TablaDestino sysname, Estado varchar(30), LoteCarga uniqueidentifier, DesdeFechaID int, HastaFechaID int,
                 FilasLeidas int, FilasInsertadas int, FilasActualizadas int, FilasEliminadas int, FilasRechazadas int,
                 TotalOrigen decimal(38, 4), TotalDestino decimal(38, 4));

/* 1. M de colocaciones: todas las filas leídas, solo las de segundo piso rechazadas, totales que cuadran */
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE TablaDestino = 'colocaciones' AND Estado = 'COMPLETADO_CON_OBSERVACIONES' AND LoteCarga = @lote
              AND DesdeFechaID = @primerMes AND HastaFechaID = @mes
              AND FilasLeidas = (SELECT COUNT(*) FROM dbo.TmpColocaciones)
              AND FilasRechazadas = (SELECT COUNT(*) FROM dbo.TmpColocaciones WHERE RUC IN ('1791708040001', '1768168480001'))
              AND FilasInsertadas = (SELECT COUNT(*) FROM dbo.colocaciones) AND FilasActualizadas = 0 AND FilasEliminadas = 0
              AND TotalOrigen = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones)
              AND TotalDestino = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones WHERE RUC NOT IN ('1791708040001', '1768168480001')))
   AND (SELECT COUNT(*) FROM dbo.BitacoraCargaData WHERE BitacoraID > @desde AND TablaDestino = 'colocaciones' AND FechaFin IS NOT NULL) = 1
    BEGIN SET @ok += 1; PRINT N'OK 1 M colocaciones: filas leídas = Tmp, rechazadas = segundo piso, TotalDestino = Tmp sin ellas'; END
ELSE PRINT N'FALLA 1';

/* 2. Por mes y tipo de crédito, la definitiva es igual a la Tmp (sin las rechazadas) */
SET @total += 1;
IF NOT EXISTS (
    SELECT t.FechaID, t.name_credito, SUM(t.VENCER), SUM(t.DEVENGA), SUM(t.VENCIDA), SUM(t.TOTAL)
    FROM dbo.TmpColocaciones AS t WHERE t.RUC NOT IN ('1791708040001', '1768168480001') GROUP BY t.FechaID, t.name_credito
    EXCEPT
    SELECT c.FechaID, tc.Nombre, SUM(c.PorVencer), SUM(c.Devenga), SUM(c.Vencida), SUM(c.Total)
    FROM dbo.colocaciones AS c JOIN dbo.TipoCredito AS tc ON tc.TipoCreditoID = c.TipoCreditoID GROUP BY c.FechaID, tc.Nombre)
    BEGIN SET @ok += 1; PRINT N'OK 2 colocaciones cuadra con la Tmp por mes y tipo de crédito en las 4 medidas'; END
ELSE PRINT N'FALLA 2';

/* 3. Correcciones: el 1402 "1302 - BOLÍVAR" y La Concordia 08 quedan en su cantón corregido */
SET @total += 1;
IF (SELECT SUM(Total) FROM dbo.colocaciones WHERE CantonID = '1302')
     = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones WHERE RUC NOT IN ('1791708040001', '1768168480001')
        AND (cod_can = '1302' OR (cod_can = '1402' AND name_cant = N'1302 - BOLÍVAR')))
   AND (SELECT SUM(Total) FROM dbo.colocaciones WHERE CantonID = '2302')
     = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones WHERE RUC NOT IN ('1791708040001', '1768168480001') AND cod_can = '2302')
   AND EXISTS (SELECT 1 FROM dbo.TmpColocaciones WHERE cod_can = '1402' AND name_cant = N'1302 - BOLÍVAR')
    BEGIN SET @ok += 1; PRINT N'OK 3 cantón 1302 incluye las filas del 1402 "1302 - BOLÍVAR"; 2302 completo en Santo Domingo'; END
ELSE PRINT N'FALLA 3';

/* 4. Repetir M no cambia nada */
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE FilasInsertadas = 0 AND FilasActualizadas = 0 AND FilasEliminadas = 0)
    BEGIN SET @ok += 1; PRINT N'OK 4 M repetida: 0 insertadas, 0 actualizadas, 0 eliminadas'; END
ELSE PRINT N'FALLA 4';

/* 5. Cambios en la Tmp: una fila cambia, una entidad desaparece de un mes, una clave se repite */
SELECT * INTO #copia FROM dbo.TmpColocaciones;
SELECT TOP (1) @ruc = RUC FROM dbo.TmpColocaciones
WHERE FechaID = @mes AND RUC NOT IN ('1791708040001', '1768168480001', '0190055965001', '0790002350001')
GROUP BY RUC ORDER BY COUNT(*), RUC;
SELECT @filas = COUNT(*) FROM dbo.colocaciones AS c JOIN dbo.Ifi AS i ON i.IFIID = c.IFIID WHERE c.FechaID = @mes AND i.RUC = @ruc;
DELETE FROM dbo.TmpColocaciones WHERE FechaID = @mes AND RUC = @ruc;
WITH x AS (SELECT TOP (1) * FROM dbo.TmpColocaciones WHERE FechaID = @mes AND RUC = '0190055965001' AND cod_can = '0101' ORDER BY name_credito)
UPDATE x SET TOTAL = TOTAL + 1000, VENCER = VENCER + 1000;
INSERT INTO dbo.TmpColocaciones
SELECT TOP (1) * FROM dbo.TmpColocaciones WHERE FechaID = @mes AND RUC = '0790002350001' ORDER BY cod_can, name_credito;
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE FilasInsertadas = 0 AND FilasActualizadas = 2 AND FilasEliminadas = @filas AND @filas > 0
              AND TotalDestino = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones WHERE RUC NOT IN ('1791708040001', '1768168480001')))
    BEGIN SET @ok += 1; PRINT CONCAT(N'OK 5 M con cambios: 2 actualizadas (la cambiada y la repetida, sumada), ', @filas, N' eliminadas de la entidad que salió del mes'); END
ELSE PRINT N'FALLA 5';

/* 6. Un mes que no viene en la carga no se borra */
SELECT FechaID, COUNT(*) AS Filas, SUM(Total) AS Total INTO #antes FROM dbo.colocaciones WHERE FechaID = @primerMes GROUP BY FechaID;
DELETE FROM dbo.TmpColocaciones WHERE FechaID = @primerMes;
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE FilasEliminadas = 0 AND DesdeFechaID > @primerMes)
   AND EXISTS (SELECT 1 FROM #antes AS a WHERE a.Filas = (SELECT COUNT(*) FROM dbo.colocaciones WHERE FechaID = @primerMes)
                                         AND a.Total = (SELECT SUM(Total) FROM dbo.colocaciones WHERE FechaID = @primerMes))
    BEGIN SET @ok += 1; PRINT N'OK 6 el primer mes, ausente de la Tmp, queda intacto en colocaciones'; END
ELSE PRINT N'FALLA 6';

/* 7. La Tmp vuelve a como estaba y M deja la definitiva como en la prueba 1 */
TRUNCATE TABLE dbo.TmpColocaciones;
INSERT INTO dbo.TmpColocaciones SELECT * FROM #copia;
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE FilasInsertadas = @filas AND FilasActualizadas = 2 AND FilasEliminadas = 0
              AND TotalDestino = (SELECT SUM(TOTAL) FROM dbo.TmpColocaciones WHERE RUC NOT IN ('1791708040001', '1768168480001')))
    BEGIN SET @ok += 1; PRINT N'OK 7 Tmp restaurada: la definitiva vuelve a cuadrar con ella'; END
ELSE PRINT N'FALLA 7';

/* 8. Un ERROR del lote en un mes detiene M de ese mes, con la bitácora en ERROR; los otros meses sí cargan */
INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, FechaID, Origen, Tipo, Severidad, Detalle)
VALUES (@lote, 'COLOCACIONES', @mes, 'SQL', 'MES_INCOMPLETO', 'ERROR', N'Prueba 06');
SET @falla = 0;
BEGIN TRY EXEC dbo.sp_colocaciones @i_opcion = 'M'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50118 SET @falla = 1; END CATCH
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_colocaciones @i_opcion = 'M', @i_fechaid = @primerMes;
SET @total += 1;
IF @falla = 1
   AND EXISTS (SELECT 1 FROM dbo.BitacoraCargaData WHERE BitacoraID = (SELECT MAX(BitacoraID) - 1 FROM dbo.BitacoraCargaData)
                  AND Estado = 'ERROR' AND NumeroError = 50118 AND MensajeError LIKE N'%MES_INCOMPLETO%' AND FechaFin IS NOT NULL)
   AND EXISTS (SELECT 1 FROM #b WHERE DesdeFechaID = @primerMes AND HastaFechaID = @primerMes AND FilasInsertadas = 0 AND FilasEliminadas = 0)
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE ObservacionID > @obsDesde AND Tipo = 'ERROR_VALIDACION')
    BEGIN SET @ok += 1; PRINT N'OK 8 ERROR en el último mes: M se detiene (50118, bitácora ERROR) y M de otro mes con @i_fechaid sí corre'; END
ELSE PRINT N'FALLA 8';
DELETE FROM dbo.ObservacionesCargaTmp WHERE ObservacionID > @obsDesde;

/* 9. Lote equivocado y lote sin RESUMEN_CARGA */
SET @falla = 0;
BEGIN TRY EXEC dbo.sp_colocaciones @i_opcion = 'M', @i_loteCarga = @loteCap; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50115 SET @falla += 1; END CATCH
INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad, Detalle)
VALUES (NEWID(), 'COLOCACIONES', 'R', 'ERROR_EXTRACCION', 'ERROR', N'Prueba 06: carga cortada');
BEGIN TRY EXEC dbo.sp_colocaciones @i_opcion = 'M'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50116 SET @falla += 1; END CATCH
DELETE FROM dbo.ObservacionesCargaTmp WHERE ObservacionID > @obsDesde;
SET @total += 1;
IF @falla = 2 BEGIN SET @ok += 1; PRINT N'OK 9 lote que no es el de la Tmp: 50115; último lote sin RESUMEN_CARGA: 50116'; END
ELSE PRINT N'FALLA 9';

/* 10. M de captaciones: filas, rechazos y las tres medidas por mes y tipo de depósito */
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_captaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE TablaDestino = 'captaciones' AND LoteCarga = @loteCap
              AND FilasLeidas = (SELECT COUNT(*) FROM dbo.TmpCaptaciones)
              AND FilasRechazadas = (SELECT COUNT(*) FROM dbo.TmpCaptaciones WHERE RUC IN ('1791708040001', '1768168480001'))
              AND FilasInsertadas = (SELECT COUNT(*) FROM dbo.captaciones)
              AND TotalDestino = (SELECT SUM(Saldo) FROM dbo.TmpCaptaciones WHERE RUC NOT IN ('1791708040001', '1768168480001')))
   AND NOT EXISTS (
    SELECT t.FechaID, t.tipo_deposito, SUM(t.Saldo), SUM(t.Cuentas), SUM(t.Clientes)
    FROM dbo.TmpCaptaciones AS t WHERE t.RUC NOT IN ('1791708040001', '1768168480001') GROUP BY t.FechaID, t.tipo_deposito
    EXCEPT
    SELECT c.FechaID, td.Nombre, SUM(c.Saldo), SUM(c.Cuentas), SUM(c.Clientes)
    FROM dbo.captaciones AS c JOIN dbo.TipoDeposito AS td ON td.TipoDepositoID = c.TipoDepositoID GROUP BY c.FechaID, td.Nombre)
    BEGIN SET @ok += 1; PRINT N'OK 10 M captaciones: cuadra con la Tmp por mes y tipo de depósito (Saldo, Cuentas, Clientes)'; END
ELSE PRINT N'FALLA 10';

/* 11. Repetir M de captaciones no cambia nada */
DELETE FROM #b;
INSERT INTO #b EXEC dbo.sp_captaciones @i_opcion = 'M';
SET @total += 1;
IF EXISTS (SELECT 1 FROM #b WHERE FilasInsertadas = 0 AND FilasActualizadas = 0 AND FilasEliminadas = 0)
    BEGIN SET @ok += 1; PRINT N'OK 11 M captaciones repetida: sin cambios'; END
ELSE PRINT N'FALLA 11';

/* 12. El rol ejecuta M pero no escribe en las definitivas directamente */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
DELETE FROM #b;
SET @falla = 0;
EXECUTE AS USER = N'etl_prueba';
    INSERT INTO #b EXEC dbo.sp_captaciones @i_opcion = 'M';
    BEGIN TRY DELETE FROM dbo.colocaciones WHERE FechaID = @mes; END TRY
    BEGIN CATCH SET @falla = 1; END CATCH
REVERT;
SET @total += 1;
IF (SELECT COUNT(*) FROM #b) = 1 AND @falla = 1 AND EXISTS (SELECT 1 FROM dbo.colocaciones WHERE FechaID = @mes)
    BEGIN SET @ok += 1; PRINT N'OK 12 el rol ejecuta M (EXECUTE AS OWNER) y no borra de colocaciones directamente'; END
ELSE PRINT N'FALLA 12';
ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;

TRUNCATE TABLE dbo.colocaciones;
TRUNCATE TABLE dbo.captaciones;
DELETE FROM dbo.Ifi WHERE IFIID IN (SELECT IFIID FROM #ifiPrueba);
DELETE FROM dbo.Canton WHERE Origen = 'RDS';
DELETE FROM dbo.Provincia WHERE Origen = 'RDS';
DELETE FROM dbo.TipoCredito;
DELETE FROM dbo.TipoDeposito;
DELETE FROM dbo.BitacoraCargaData WHERE BitacoraID > @desde;
DELETE FROM dbo.ObservacionesCargaTmp WHERE ObservacionID > @obsDesde;

PRINT CONCAT(N'==> Fase 4 (MERGE de colocaciones y captaciones): ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de la fase 4.', 1;
GO
