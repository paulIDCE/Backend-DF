/* =====================================================================================
   ETL RStudio · LocalDB · 04 — Pruebas de base_sis cuentas (fase 2) (nunca en el servidor)

   Después de cargar base_sis.rds (últimos 3 meses: 2026-07 a 2026-09) con
   tools/etl/r/etl_baseSis.R contra LocalDB, con B11 vacía. Luego arma un B11 pequeño para
   2026-07 (BP. AUSTRO con una cuenta cambiada y una entidad que no está en el .rds) y repite 'V'.
   Al final vacía las dos Tmp (prueba de la opción 'T').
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
WHERE Proceso = 'BASESIS' AND Tipo = 'RESUMEN_CARGA' ORDER BY ObservacionID DESC;

/* 1. 3 meses, 324 entidades por mes, 1.989 cuentas contables por entidad */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.TmpBaseSis) = 3 * 324 * 1989
   AND (SELECT COUNT(*) FROM dbo.TmpBaseSisEntidad) = 3 * 324
   AND (SELECT MIN(FechaID) FROM dbo.TmpBaseSis) = 27970
   AND (SELECT MAX(FechaID) FROM dbo.TmpBaseSis) = 28031
   AND NOT EXISTS (SELECT 1 FROM dbo.TmpBaseSis WHERE cuenta LIKE '%[^0-9]%')
    BEGIN SET @ok += 1; PRINT N'OK 1 TmpBaseSis: 3 x 324 x 1.989 filas, 2026-07 a 2026-09, solo códigos numéricos'; END
ELSE PRINT N'FALLA 1';

/* 2. Cuadre OK, sin errores, todas las filas con el archivo, columnas no contables anotadas */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RESUMEN_CARGA' AND Severidad = 'INFO'
           AND Filas = 3 * 324 * 1989 AND Detalle LIKE N'%cuadre OK%')
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Severidad = 'ERROR')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'CUENTA_NO_CONTABLE' AND Filas = 364)
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote
                   AND (ArchivoOrigen IS NULL OR FechaArchivo IS NULL OR HashArchivo IS NULL))
    BEGIN SET @ok += 1; PRINT N'OK 2 cuadre OK, 0 errores, 364 columnas no contables anotadas, todas las filas con el archivo'; END
ELSE PRINT N'FALLA 2';

/* 3. Entidad: tildes, Tamano, segmentos inválidos */
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.TmpBaseSisEntidad WHERE RUC = '0990005737001' AND Nom_Efi = N'BP. PACÍFICO' AND Tamano = N'Banco Privado Grande')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'SEGMENTO_INVALIDO'
               AND Clave = N'segmento=EM; tipo=Coop')
   AND NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'SEGMENTO_INVALIDO'
                   AND (Clave LIKE N'segmento=S[1-5];%' OR Clave = N'segmento=BP; tipo=BP'))
    BEGIN SET @ok += 1; PRINT N'OK 3 tildes y Tamano; SEGMENTO_INVALIDO marca EM y no S1-S5 ni BP'; END
ELSE PRINT N'FALLA 3';

/* 4. Con B11 vacía: los 3 meses son MES_NUEVO y todas las cuentas son CUENTA_NUEVA */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'MES_NUEVO') = 3
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'CUENTA_NUEVA') = 1989
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RUC_SIN_IFI')
       = (SELECT COUNT(DISTINCT RUC) FROM dbo.TmpBaseSisEntidad) - 2
    BEGIN SET @ok += 1; PRINT N'OK 4 B11 vacía: 3 MES_NUEVO, 1.989 CUENTA_NUEVA, RUC_SIN_IFI = RUC - 2'; END
ELSE PRINT N'FALLA 4';

/* 5. B11 de prueba en 2026-07: AUSTRO con la cuenta 11 cambiada en +100, cuenta 2 que B11 no guarda
      y una entidad (CFN) que no está en el .rds */
INSERT INTO dbo.Cuenta (CuentaID, Nombre) VALUES (1, 'ACTIVO'), (11, 'FONDOS DISPONIBLES'), (1101, 'CAJA'), (2, 'PASIVOS');
INSERT INTO dbo.Ifi (RUC, Nombre, TipoEntidad, Segmento) VALUES ('1760003090001', 'PU. CFN', 'PU', 0);
INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
SELECT s.FechaID, i.IFIID, CONVERT(int, s.cuenta), s.Saldo + CASE WHEN s.cuenta = '11' THEN 100 ELSE 0 END
FROM dbo.TmpBaseSis AS s JOIN dbo.Ifi AS i ON i.RUC = s.RUC
WHERE s.FechaID = 27970 AND s.RUC = '0190055965001' AND s.cuenta IN ('1', '11', '1101');
INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
SELECT 27970, IFIID, 1, 500 FROM dbo.Ifi WHERE RUC = '1760003090001';

DROP TABLE IF EXISTS #v;
CREATE TABLE #v (Severidad varchar(10), Tipo varchar(40), Observaciones int, Filas int);
INSERT INTO #v EXEC dbo.sp_baseSis @i_opcion = 'V', @i_loteCarga = @prueba;
SET @total += 1;
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'DIFERENCIA_B11' AND FechaID = 27970
           AND Clave = N'RUC=0190055965001' AND Filas = 1 AND ValorControl = 100)
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'DIFERENCIA_B11' AND FechaID = 27970
               AND Clave = N'RUC=1760003090001' AND Detalle LIKE N'PU. CFN: está en B11 pero no en el .rds%')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'COMPARACION_B11' AND FechaID = 27970
               AND Detalle LIKE N'%Cuentas comparadas 3, distintas 1.%')
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'CUENTA_SIN_B11' AND Clave = N'cuenta=2')
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'MES_NUEVO') = 2
   AND (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'CUENTA_NUEVA') = 1985
    BEGIN SET @ok += 1; PRINT N'OK 5 contra B11: AUSTRO con 1 cuenta distinta (100), CFN solo en B11, cuenta 2 sin B11, 2 meses nuevos'; END
ELSE PRINT N'FALLA 5';

/* 6. R por mes y opción inválida */
DROP TABLE IF EXISTS #r;
CREATE TABLE #r (FechaID int, Filas int, Entidades int, Saldo decimal(38, 4));
INSERT INTO #r EXEC dbo.sp_baseSis @i_opcion = 'R';
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_baseSis @i_opcion = 'X', @i_loteCarga = @prueba; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50111 SET @falla = 1; END CATCH
IF (SELECT COUNT(*) FROM #r WHERE Filas = 324 * 1989 AND Entidades = 324) = 3
   AND @falla = 1 AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba AND Tipo = 'ERROR_VALIDACION')
    BEGIN SET @ok += 1; PRINT N'OK 6 R devuelve 3 meses de 324 entidades; opción inválida: error 50111'; END
ELSE PRINT N'FALLA 6';

/* 7. El rol vacía las dos Tmp con 'T' */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
EXECUTE AS USER = N'etl_prueba';
    EXEC dbo.sp_baseSis @i_opcion = 'T';
REVERT;
SET @total += 1;
IF NOT EXISTS (SELECT 1 FROM dbo.TmpBaseSis) AND NOT EXISTS (SELECT 1 FROM dbo.TmpBaseSisEntidad)
    BEGIN SET @ok += 1; PRINT N'OK 7 el rol vacía TmpBaseSis y TmpBaseSisEntidad con T'; END
ELSE PRINT N'FALLA 7';

ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;
DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @prueba;
DELETE FROM dbo.B11;
DELETE FROM dbo.Cuenta;
DELETE FROM dbo.Ifi WHERE RUC = '1760003090001';

PRINT CONCAT(N'==> Fase 2 (base_sis cuentas): ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de base_sis.', 1;
GO
