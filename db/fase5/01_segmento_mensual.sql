/* =====================================================================================
   Fase 5 · 01 — Segmento de cada entidad por mes (dbo.IfiPeriodo)

   Hasta ahora los agregados de sector (api.vSaldoAgregado) usaban Ifi.Segmento: un valor fijo,
   sacado de la columna Tamaño del .sav la primera vez que el ETL vio la entidad. Desde aquí usan
   el segmento de cada mes:
     - cooperativas: la columna `segmento` del .sav (S1…S5), la segmentación de la SEPS por activo;
     - bancos privados: Tamaño del mes (Grande 1, Mediano 2, Pequeño 3), como antes;
     - mutualistas y banca pública: 0.

   Qué hace (idempotente):
     1. Crea dbo.IfiPeriodo (IFIID, FechaID, Segmento, Origen) y guarda una copia de Ifi.Segmento
        (dbo.IfiSegmentoAntesFase5) para poder volver atrás con 99_rollback.sql.
     2. Agrega una fila por cada entidad y mes de B11 que falte, con el Ifi.Segmento de hoy
        (Origen 'IFI'). Así ningún saldo se pierde en la vista. El segmento de cada mes lo cargan
        después 02_segmentos_historicos.sql (historia) y sp_etl_bce_v2 (cargas nuevas, script 03).
     3. Rehace api.vSaldoAgregado con el segmento del mes, dentro de una transacción: mientras
        tanto las lecturas esperan en vez de fallar. Si la vista ya usa IfiPeriodo, no la toca.
     4. api.vVentana: la firma incluye tipo y segmento, así que cambia cuando cambia el segmento
        de una entidad y el precálculo (fase 4) vuelve a calcular los sectores.

   Origen: 'SAV' = segmento del .sav de ese mes; 'ARRASTRE' = el .sav trae un valor inválido y se
   usa el último segmento válido de la entidad; 'IFI' = copiado de Ifi.Segmento.

   Requiere fase 0 (02_vistas). No corre si hay un precálculo en curso.
   ===================================================================================== */
USE idce_bco_coop;
GO
-- Opciones que exige la vista indexada, en la sesión que la crea y en las que modifican sus tablas.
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

/* ---------- 1. Tabla ---------- */
IF OBJECT_ID(N'dbo.IfiPeriodo') IS NULL
BEGIN
    CREATE TABLE dbo.IfiPeriodo (
        IFIID    int         NOT NULL,
        FechaID  int         NOT NULL,
        Segmento smallint    NOT NULL,
        Origen   varchar(10) NOT NULL CONSTRAINT DF_IfiPeriodo_Origen DEFAULT ('IFI'),
        CONSTRAINT PK_IfiPeriodo PRIMARY KEY CLUSTERED (IFIID, FechaID),
        CONSTRAINT FK_IfiPeriodo_Ifi FOREIGN KEY (IFIID) REFERENCES dbo.Ifi (IFIID),
        CONSTRAINT CK_IfiPeriodo_Origen CHECK (Origen IN ('SAV', 'ARRASTRE', 'IFI')),
        CONSTRAINT CK_IfiPeriodo_Segmento CHECK (Segmento BETWEEN 0 AND 5)
    );
    PRINT N'Creada dbo.IfiPeriodo';
END
GO

/* ---------- 1b. Copia de Ifi.Segmento de antes de la fase 5 (la usa 99_rollback.sql) ---------- */
IF OBJECT_ID(N'dbo.IfiSegmentoAntesFase5') IS NULL
BEGIN
    CREATE TABLE dbo.IfiSegmentoAntesFase5 (
        IFIID    int      NOT NULL CONSTRAINT PK_IfiSegmentoAntesFase5 PRIMARY KEY,
        Segmento smallint NULL
    );
    INSERT INTO dbo.IfiSegmentoAntesFase5 (IFIID, Segmento) SELECT IFIID, Segmento FROM dbo.Ifi;
    PRINT CONCAT(N'Copiado Ifi.Segmento de ', @@ROWCOUNT, N' entidades en dbo.IfiSegmentoAntesFase5');
END
GO

/* ---------- 2. Una fila por entidad y mes de B11 ---------- */
DECLARE @n int;
INSERT INTO dbo.IfiPeriodo (IFIID, FechaID, Segmento, Origen)
SELECT x.IFIID, x.FechaID, ISNULL(i.Segmento, 0), 'IFI'
FROM (SELECT DISTINCT b.FechaID, b.IFIID FROM dbo.B11 AS b) AS x
INNER JOIN dbo.Ifi AS i ON i.IFIID = x.IFIID
WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID);
SET @n = @@ROWCOUNT;
PRINT CONCAT(N'IfiPeriodo: ', @n, N' filas nuevas con el segmento de Ifi (Origen IFI)');
GO

/* ---------- 3. Vista indexada con el segmento del mes ---------- */
IF OBJECT_DEFINITION(OBJECT_ID(N'api.vSaldoAgregado')) LIKE N'%IfiPeriodo%'
   AND EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'api.vSaldoAgregado') AND name = N'CX_vSaldoAgregado')
    PRINT N'api.vSaldoAgregado ya usa el segmento del mes: sin cambios';
ELSE
BEGIN
    BEGIN TRANSACTION;
    -- CREATE OR ALTER sobre una vista indexada borra su índice: se recrea en la misma transacción.
    EXEC (N'
CREATE OR ALTER VIEW api.vSaldoAgregado
WITH SCHEMABINDING
AS
SELECT
    b.FechaID,
    i.TipoEntidad,
    p.Segmento,                         -- segmento de la entidad en ese mes (fase 5)
    b.CuentaID,
    SUM(ISNULL(b.Saldo, 0)) AS Saldo,   -- en una vista indexada SUM no admite expresiones NULL
    COUNT_BIG(*)            AS Filas
FROM dbo.B11 AS b
INNER JOIN dbo.IfiPeriodo AS p ON p.IFIID = b.IFIID AND p.FechaID = b.FechaID
INNER JOIN dbo.Ifi AS i ON i.IFIID = b.IFIID
GROUP BY b.FechaID, i.TipoEntidad, p.Segmento, b.CuentaID;');
    CREATE UNIQUE CLUSTERED INDEX CX_vSaldoAgregado
        ON api.vSaldoAgregado (TipoEntidad, Segmento, CuentaID, FechaID)
        WITH (DATA_COMPRESSION = PAGE, SORT_IN_TEMPDB = ON);
    COMMIT;
    PRINT N'api.vSaldoAgregado rehecha con el segmento del mes';
END
GO

/* ---------- 4. Firma de la ventana: incluye tipo y segmento ---------- */
CREATE OR ALTER VIEW api.vVentana
AS
WITH rango AS (
    -- MIN/MAX por la PK de B11 (FechaID primero): búsqueda en los extremos, sin recorrer.
    SELECT MIN(FechaID) AS DesdeFechaID, MAX(FechaID) AS HastaFechaID
    FROM dbo.B11
),
contenido AS (
    -- Sobre la vista indexada (≈ 0,5 M filas) en vez de B11 (15,8 M). Con el tipo y el segmento:
    -- si una entidad cambia de segmento, cambian los agregados de sector y la firma (fase 5).
    SELECT
        COUNT(DISTINCT v.FechaID)                                                    AS MesesConDatos,
        SUM(v.Filas)                                                                 AS FilasB11,
        CHECKSUM_AGG(CHECKSUM(v.FechaID, v.TipoEntidad, v.Segmento, v.CuentaID, v.Saldo)) AS SumaControl
    FROM api.vSaldoAgregado AS v WITH (NOEXPAND)
)
SELECT
    CONVERT(char(7), DATEADD(day, r.DesdeFechaID, '19500101'), 126)                    AS Desde,
    CONVERT(char(7), DATEADD(day, r.HastaFechaID, '19500101'), 126)                    AS Hasta,
    r.DesdeFechaID,
    r.HastaFechaID,
    DATEDIFF(month, DATEADD(day, r.DesdeFechaID, '19500101'),
                    DATEADD(day, r.HastaFechaID, '19500101')) + 1                      AS Meses,
    c.MesesConDatos,
    c.FilasB11,
    CONCAT(r.HastaFechaID, '-', c.FilasB11, '-', c.SumaControl)                        AS Firma
FROM rango AS r
CROSS JOIN contenido AS c;
GO

/* ---------- Comprobación: ningún saldo de B11 queda fuera de la vista ---------- */
DECLARE @faltan int = (SELECT COUNT(*) FROM (SELECT DISTINCT b.FechaID, b.IFIID FROM dbo.B11 AS b) AS x
                       WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID));
IF @faltan > 0
    THROW 50053, N'Hay entidades y meses de B11 sin fila en IfiPeriodo: sus saldos no entrarían en los sectores.', 1;
PRINT N'==> 01_segmento_mensual: OK';
GO
