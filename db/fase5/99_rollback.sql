/* =====================================================================================
   Fase 5 · 99 — Volver al segmento fijo (Ifi.Segmento por Tamaño), como antes de la fase 5

   - api.vSaldoAgregado vuelve a agrupar por Ifi.Segmento (se recrea su índice).
   - Ifi.Segmento vuelve a los valores guardados por 01 en dbo.IfiSegmentoAntesFase5. Las entidades
     que entraron después de la fase 5 conservan el que les puso el ETL.
   - Se borra dbo.sp_etl_bce_v2: las cargas vuelven a hacerse con dbo.sp_etl_bce, que la fase 5
     no modificó.
   - Se borran dbo.IfiPeriodo y dbo.IfiSegmentoAntesFase5.
   - api.vVentana conserva la firma con tipo y segmento: funciona igual con la vista anterior.

   Después, el precálculo (fase 4) recalcula los sectores al ver la firma nueva. Para volver a la
   fase 5: 01, 02 y 03 de nuevo.
   ===================================================================================== */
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
SET XACT_ABORT ON;
GO
IF OBJECT_ID(N'dbo.CargaCalculo') IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.CargaCalculo WHERE Estado = 'EN_CURSO')
    THROW 50051, N'Hay un precálculo en curso (dbo.CargaCalculo EN_CURSO): esperar a que termine y repetir.', 1;
GO

/* ---------- 1. Vista por Ifi.Segmento y valores de antes ---------- */
IF OBJECT_DEFINITION(OBJECT_ID(N'api.vSaldoAgregado')) LIKE N'%IfiPeriodo%'
BEGIN
    BEGIN TRANSACTION;
    -- Recrear la vista borra su índice: Ifi se actualiza sin mantenerlo y el índice se arma al final.
    EXEC (N'
CREATE OR ALTER VIEW api.vSaldoAgregado
WITH SCHEMABINDING
AS
SELECT
    b.FechaID,
    i.TipoEntidad,
    i.Segmento,
    b.CuentaID,
    SUM(ISNULL(b.Saldo, 0)) AS Saldo,   -- en una vista indexada SUM no admite expresiones NULL
    COUNT_BIG(*)            AS Filas
FROM dbo.B11 AS b
INNER JOIN dbo.Ifi AS i ON i.IFIID = b.IFIID
GROUP BY b.FechaID, i.TipoEntidad, i.Segmento, b.CuentaID;');
    IF OBJECT_ID(N'dbo.IfiSegmentoAntesFase5') IS NOT NULL
        EXEC (N'
UPDATE i SET Segmento = a.Segmento
FROM dbo.Ifi AS i INNER JOIN dbo.IfiSegmentoAntesFase5 AS a ON a.IFIID = i.IFIID
WHERE ISNULL(i.Segmento, -1) <> ISNULL(a.Segmento, -1);
PRINT CONCAT(N''Ifi.Segmento restaurado en '', @@ROWCOUNT, N'' entidades'');');
    CREATE UNIQUE CLUSTERED INDEX CX_vSaldoAgregado
        ON api.vSaldoAgregado (TipoEntidad, Segmento, CuentaID, FechaID)
        WITH (DATA_COMPRESSION = PAGE, SORT_IN_TEMPDB = ON);
    COMMIT;
    PRINT N'api.vSaldoAgregado vuelve a agrupar por Ifi.Segmento';
END
ELSE
    PRINT N'api.vSaldoAgregado ya agrupa por Ifi.Segmento: sin cambios';
GO

/* ---------- 2. Objetos de la fase 5 ---------- */
DROP PROCEDURE IF EXISTS dbo.sp_etl_bce_v2;
DROP TABLE IF EXISTS dbo.IfiPeriodo;
DROP TABLE IF EXISTS dbo.IfiSegmentoAntesFase5;
PRINT N'==> 99_rollback (fase 5): OK';
GO
