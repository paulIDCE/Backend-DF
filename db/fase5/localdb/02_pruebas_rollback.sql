/* =====================================================================================
   Fase 5 · LocalDB · 02 — Pruebas de 99_rollback.sql y de volver a aplicar la fase 5
   (nunca en el servidor)

   Uso: después de 01_pruebas_segmento.sql, ejecutar 99_rollback.sql dos veces y este script con
   :setvar Paso ROLLBACK; luego 01, 02 y 03 otra vez y este script con :setvar Paso REAPLICADO.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
SET NOCOUNT ON;

DECLARE @paso varchar(20) = '$(Paso)', @fallas int = 0, @n int, @x float, @y float, @s varchar(200);
DECLARE @ene24 int = DATEDIFF(day, '19500101', '20240131');

IF @paso = 'ROLLBACK'
BEGIN
    IF OBJECT_ID(N'dbo.IfiPeriodo') IS NULL AND OBJECT_ID(N'dbo.IfiSegmentoAntesFase5') IS NULL
       AND OBJECT_DEFINITION(OBJECT_ID(N'api.vSaldoAgregado')) NOT LIKE N'%IfiPeriodo%'
       AND OBJECT_ID(N'dbo.sp_etl_bce_v2') IS NULL
       AND OBJECT_DEFINITION(OBJECT_ID(N'dbo.sp_etl_bce')) NOT LIKE N'%IfiPeriodo%'
       AND EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'api.vSaldoAgregado') AND name = N'CX_vSaldoAgregado')
        PRINT N'OK    R1 Sin IfiPeriodo ni sp_etl_bce_v2: la vista (con su índice) vuelve a Ifi.Segmento; sp_etl_bce intacto';
    ELSE BEGIN SET @fallas += 1; PRINT N'FALLA R1 Quedan objetos de la fase 5'; END

    SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Segmento), ' ') WITHIN GROUP (ORDER BY IFIID) FROM dbo.Ifi;
    IF @s = '1001:1 1002:1 1003: 1004:0 1005:5 1006:3'
        PRINT N'OK    R2 Ifi.Segmento de antes (JEP 0, San José 5); la entidad nueva conserva el suyo';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA R2 Ifi.Segmento: ', @s); END

    SELECT @x = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 1 AND CuentaID = 1 AND FechaID = @ene24;
    SELECT @y = SUM(CAST(Filas AS float)) - (SELECT COUNT(*) FROM dbo.B11) FROM api.vSaldoAgregado WITH (NOEXPAND);
    IF @x = 200 AND @y = 0 PRINT N'OK    R3 Coop S1 2024-01 = 200 (solo 1002, como antes de la fase 5); la vista suma todo B11';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA R3 Coop S1: ', @x, N'; diferencia de filas: ', @y); END

    -- El sp_etl_bce original carga un mes y reemplaza el segmento de las cooperativas por Tamaño
    DELETE FROM dbo.B11Temp;
    INSERT INTO dbo.B11Temp (fecha, Tipoentidad, segmento, Nom_Efi, Tamano, RUC, cuenta, valor)
    VALUES ('20260601', 'Coop', 'S2', 'COAC OTRA', 'Segmento 4', '9002', '1', 3e6);
    EXEC dbo.sp_etl_bce;
    SELECT @s = CONCAT(TipoEntidad, ' ', Segmento) FROM dbo.Ifi WHERE Ruc = '9002';
    SELECT @x = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 4 AND CuentaID = 1
                                                                           AND FechaID = DATEDIFF(day, '19500101', '20260630');
    IF @s = 'COOP 4' AND @x = 3 PRINT N'OK    R4 sp_etl_bce original: entidad nueva por Tamaño (S4) y su saldo en la vista';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA R4 ', @s, N' / ', @x); END
END
ELSE IF @paso = 'REAPLICADO'
BEGIN
    SELECT @n = COUNT(*) FROM (SELECT DISTINCT FechaID, IFIID FROM dbo.B11) AS x
    WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID);
    SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Segmento), ' ') WITHIN GROUP (ORDER BY IFIID) FROM dbo.Ifi WHERE IFIID IN (1004, 1005);
    SELECT @x = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 1 AND CuentaID = 1 AND FechaID = @ene24;
    IF @n = 0 AND @s = '1004:1 1005:4' AND @x = 1200
        PRINT N'OK    A1 Fase 5 aplicada de nuevo: IfiPeriodo completo, JEP S1 y Coop S1 2024-01 = 1 200';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA A1 sin fila: ', @n, N'; Ifi: ', @s, N'; Coop S1: ', @x); END
END
ELSE
    THROW 50091, N'Falta :setvar Paso ROLLBACK o REAPLICADO (sqlcmd -v Paso=...)', 1;

IF @fallas = 0 PRINT CONCAT(N'==> fase5 LocalDB 02_pruebas_rollback (', @paso, N'): OK');
ELSE THROW 50099, N'fase5 LocalDB 02_pruebas_rollback: hay fallas', 1;
GO
