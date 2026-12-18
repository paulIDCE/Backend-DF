/* =====================================================================================
   ETL RStudio · LocalDB · 01 — Pruebas de la fase 0 (nunca en el servidor)

   Después de 00_registro_carga.sql y 01_seguridad_etl.sql. Comprueba las restricciones de las
   tablas de registro y los permisos del rol etl_carga con un usuario sin login.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
SET NOCOUNT ON;

DECLARE @ok int = 0, @total int = 0, @lote uniqueidentifier = NEWID(), @falla bit;

/* 1. Observación válida, con los valores por defecto */
SET @total += 1;
INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad, Detalle, Filas, ValorControl)
VALUES (@lote, 'COLOCACIONES', 'R', 'RESUMEN_CARGA', 'INFO', N'prueba', 10, 123.4567);
IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Usuario IS NOT NULL AND FechaRegistro IS NOT NULL)
    BEGIN SET @ok += 1; PRINT N'OK 1 observación con Usuario y FechaRegistro por defecto'; END
ELSE PRINT N'FALLA 1';

/* 2-4. Restricciones: proceso, severidad y origen inválidos */
SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad) VALUES (@lote, 'OTRO', 'R', 'X', 'INFO'); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 2 rechaza un proceso desconocido'; END ELSE PRINT N'FALLA 2';

SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad) VALUES (@lote, 'BASESIS', 'R', 'X', 'GRAVE'); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 3 rechaza una severidad desconocida'; END ELSE PRINT N'FALLA 3';

SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad) VALUES (@lote, 'BASESIS', 'PY', 'X', 'INFO'); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 4 rechaza un origen desconocido'; END ELSE PRINT N'FALLA 4';

/* 5. Bitácora: EN_PROCESO por defecto y DuracionSeg al cerrar */
SET @total += 1;
DECLARE @id int;
INSERT INTO dbo.BitacoraCargaData (LoteCarga, Proceso, TablaDestino, DesdeFechaID, HastaFechaID, FechaInicio)
VALUES (@lote, 'COLOCACIONES', N'colocaciones', 27058, 28001, DATEADD(second, -5, SYSDATETIME()));
SET @id = SCOPE_IDENTITY();
UPDATE dbo.BitacoraCargaData SET Estado = 'COMPLETADO', FilasLeidas = 10, FilasInsertadas = 10, FechaFin = SYSDATETIME()
WHERE BitacoraID = @id;
IF EXISTS (SELECT 1 FROM dbo.BitacoraCargaData WHERE BitacoraID = @id AND Estado = 'COMPLETADO' AND DuracionSeg BETWEEN 4 AND 6 AND Equipo IS NOT NULL)
    BEGIN SET @ok += 1; PRINT N'OK 5 bitácora con estado, duración y equipo'; END
ELSE PRINT N'FALLA 5';

/* 6-7. Bitácora: estado y rango inválidos */
SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.BitacoraCargaData (Proceso, TablaDestino, Estado) VALUES ('COLOCACIONES', N'colocaciones', 'OK'); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 6 rechaza un estado desconocido'; END ELSE PRINT N'FALLA 6';

SET @total += 1; SET @falla = 0;
BEGIN TRY INSERT INTO dbo.BitacoraCargaData (Proceso, TablaDestino, DesdeFechaID, HastaFechaID) VALUES ('CAPTACIONES', N'captaciones', 28001, 27058); END TRY
BEGIN CATCH SET @falla = 1; END CATCH
IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 7 rechaza Hasta < Desde'; END ELSE PRINT N'FALLA 7';

/* 8-11. Permisos del rol etl_carga */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL
    CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0
    ALTER ROLE etl_carga ADD MEMBER etl_prueba;

EXECUTE AS USER = N'etl_prueba';
    SET @total += 1; SET @falla = 0;
    BEGIN TRY
        INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, Origen, Tipo, Severidad) VALUES (@lote, 'CAPTACIONES', 'R', 'RESUMEN_CARGA', 'INFO');
    END TRY BEGIN CATCH SET @falla = 1; END CATCH
    IF @falla = 0 BEGIN SET @ok += 1; PRINT N'OK 8 el rol escribe observaciones'; END ELSE PRINT N'FALLA 8';

    SET @total += 1; SET @falla = 0;
    BEGIN TRY DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote; END TRY BEGIN CATCH SET @falla = 1; END CATCH
    IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 9 el rol no borra observaciones'; END ELSE PRINT N'FALLA 9';

    SET @total += 1; SET @falla = 0;
    BEGIN TRY INSERT INTO dbo.BitacoraCargaData (Proceso, TablaDestino) VALUES ('BASESIS', N'B11'); END TRY BEGIN CATCH SET @falla = 1; END CATCH
    IF @falla = 1 BEGIN SET @ok += 1; PRINT N'OK 10 el rol no escribe la bitácora directamente'; END ELSE PRINT N'FALLA 10';

    SET @total += 1;
    IF (SELECT COUNT(*) FROM dbo.BitacoraCargaData) >= 1
        BEGIN SET @ok += 1; PRINT N'OK 11 el rol lee la bitácora'; END
    ELSE PRINT N'FALLA 11';
REVERT;

ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;
DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote;
DELETE FROM dbo.BitacoraCargaData WHERE LoteCarga = @lote OR LoteCarga IS NULL;

PRINT CONCAT(N'==> Fase 0: ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas de la fase 0.', 1;
GO
