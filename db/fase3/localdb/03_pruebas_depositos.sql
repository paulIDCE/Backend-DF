/* =====================================================================================
   Fase 3 · LocalDB · 03 — Pruebas de 10_depositos.sql con datos sintéticos
   (00_base_minima.sql + 10). Nunca contra el servidor: agrega saldos de prueba a dbo.B11.

   k = 0 en 2024‑01. Entidad 1001 (BP, factor 1), 1002 (COOP, factor 2), 1003 (MU, sin 2025‑03):
     2101 = 20 + k   2102 = 1   2103 = 10 + k   2104 = 0,5   2105 = 2   21 = 33,5 + 2k   (millones × factor)
   → SB011 = 2101 + 2102 + 2103 = 31 + 2k; en 2025‑06 (k = 17): 65; tasa a 12 meses = 100 × (65 / 41 − 1).
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM dbo.B11 WHERE CuentaID = 2101)
    INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
    SELECT b.FechaID, b.IFIID, c.CuentaID, c.Valor * CASE b.IFIID WHEN 1002 THEN 2 ELSE 1 END * 1e6
    FROM (SELECT FechaID, IFIID, DATEDIFF(month, '20240131', DATEADD(day, FechaID, '19500101')) AS k
          FROM dbo.B11 WHERE CuentaID = 1) AS b
    CROSS APPLY (VALUES (2101, 20e0 + b.k), (2102, 1e0), (2103, 10e0 + b.k), (2104, 0.5e0), (2105, 2e0),
                        (21, 33.5e0 + 2 * b.k)) AS c (CuentaID, Valor);
GO

DECLARE @fallas int = 0, @n int, @x float;
DECLARE @S nvarchar(400) = N'SALDO DEPÓSITOS (millones USD)', @T nvarchar(400) = N'TASA DE VARIACIÓN ANUAL (%)';

/* ---------- Catálogo ---------- */
SELECT @n = COUNT(*) FROM dbo.CuadroFila WHERE CuadroID = 'CAR04' AND Grupo IN (@S, @T) AND Calculo <> 'JSON';
IF @n = 28 PRINT N'OK    CATÁLOGO   CAR04: los 28 saldos y tasas con fórmula';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO CAR04: ', @n, N' de 28 con fórmula'); END

-- Flujos: el grupo de operaciones pasivas y sus tasas (MOP, NUM, USD); no salen de B11 y siguen en JSON.
DECLARE @flujos TABLE (CuadroFilaID int PRIMARY KEY);
INSERT INTO @flujos
SELECT CuadroFilaID FROM dbo.CuadroFila
WHERE CuadroID IN ('CAR04', 'EFI10')
  AND (Grupo = N'MONTO DE OPERACIONES PASIVAS (FLUJOS)' OR Etiqueta LIKE N'MOP - %' OR Etiqueta LIKE N'NUM - %' OR Etiqueta LIKE N'USD - %');

SELECT @n = COUNT(*) FROM dbo.CuadroFila AS f
WHERE f.CuadroID IN ('CAR04', 'EFI10') AND f.Calculo = 'JSON' AND f.CuadroFilaID NOT IN (SELECT CuadroFilaID FROM @flujos);
IF @n = 0 PRINT N'OK    CATÁLOGO   CAR04 y EFI10: ningún saldo ni tasa de saldo en JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO: ', @n, N' saldos o tasas siguen en JSON'); END

SELECT @n = COUNT(*) FROM dbo.CuadroFila AS f INNER JOIN @flujos AS x ON x.CuadroFilaID = f.CuadroFilaID WHERE f.Calculo = 'JSON';
IF @n = 84 PRINT N'OK    CATÁLOGO   los 84 flujos y tasas de flujos (MOP, NUM, USD) siguen en JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO flujos: ', @n, N' en JSON (se esperaban 84)'); END

SELECT @n = COUNT(*) FROM dbo.CuadroFila AS f
WHERE f.CuadroID = 'CAR04' AND f.Etiqueta = N'DEPÓSITOS A CORTO PLAZO (Saldo %)' AND f.Calculo = 'RATIO'
  AND f.OperacionN = 'VARIACION_12' AND f.OperacionD = 'RETARDO_12' AND f.Escala = 100
  AND (SELECT COUNT(*) FROM dbo.CuadroFilaTermino AS t WHERE t.CuadroFilaID = f.CuadroFilaID AND t.CuentaID IN (2101, 2102, 2103)) = 6;
IF @n = 1 PRINT N'OK    CATÁLOGO   tasa de SB011: RATIO 100 × VARIACION_12 / RETARDO_12 de 2101 + 2102 + 2103';
ELSE BEGIN SET @fallas += 1; PRINT N'FALLA CATÁLOGO tasa de SB011'; END

/* ---------- EFI10 por entidad ---------- */
DECLARE @ve TABLE (IFIID int, CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI10', @IFIIDs = '1001,1002,1003';

DECLARE @esp TABLE (Prueba varchar(60), Etiqueta nvarchar(400), IFIID int, Periodo char(7), Esperado float NULL);
INSERT INTO @esp VALUES
 ('EFI10 SB011 BP 2025-06',               N'DEPÓSITOS A CORTO PLAZO (Saldo)',   1001, '2025-06', 65),
 ('EFI10 SB011 COOP 2025-06',             N'DEPÓSITOS A CORTO PLAZO (Saldo)',   1002, '2025-06', 130),
 ('EFI10 tasa SB011 BP 2025-06',          N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 1001, '2025-06', 100e0 * 24 / 41),
 ('EFI10 tasa SB011 sin historia 2024-12',N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 1001, '2024-12', NULL),
 ('EFI10 tasa 2101 BP 2025-06',           N'DEPÓSITOS A LA VISTA (%)',          1001, '2025-06', 100e0 * 12 / 25),
 ('EFI10 tasa 2103 COOP 2025-06',         N'DEPÓSITOS A PLAZO (%)',             1002, '2025-06', 100e0 * 12 / 15),
 ('EFI10 tasa 2101 MU sin 2025-03',       N'DEPÓSITOS A LA VISTA (%)',          1003, '2025-03', NULL),
 ('EFI10 tasa 2101 MU 2025-04',           N'DEPÓSITOS A LA VISTA (%)',          1003, '2025-04', 100e0 * 12 / 23);

DECLARE @r TABLE (Prueba varchar(60), Esperado float NULL, Obtenido float NULL, Filas int);
INSERT INTO @r
SELECT e.Prueba, e.Esperado, MAX(v.Valor), COUNT(v.Valor)
FROM @esp AS e
INNER JOIN dbo.CuadroFila AS f ON f.CuadroID = 'EFI10' AND f.Etiqueta = e.Etiqueta
LEFT JOIN @ve AS v ON v.IFIID = e.IFIID AND v.CuadroFilaID = f.CuadroFilaID AND v.Periodo = e.Periodo
GROUP BY e.Prueba, e.Esperado;

/* ---------- CAR04 por sector ---------- */
DECLARE @vs TABLE (Sector varchar(8), CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @tmp TABLE (CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @tmp EXEC api.ObtenerValoresCuadroSector @CuadroID = 'CAR04', @TiposEntidad = 'COOP';
INSERT INTO @vs SELECT 'COOP', * FROM @tmp;
DELETE FROM @tmp;
INSERT INTO @tmp EXEC api.ObtenerValoresCuadroSector @CuadroID = 'CAR04', @TiposEntidad = 'BP', @Segmentos = '1';
INSERT INTO @vs SELECT 'BP:1', * FROM @tmp;

DECLARE @ess TABLE (Prueba varchar(60), Sector varchar(8), Etiqueta nvarchar(400), Periodo char(7), Esperado float NULL);
INSERT INTO @ess VALUES
 ('CAR04 obligaciones COOP 2025-06',      'COOP', N'OBLIGACIONES CON EL PÚBLICO',       '2025-06', 135),
 ('CAR04 tasa obligaciones COOP 2025-06', 'COOP', N'OBLIGACIONES CON EL PÚBLICO (%)',   '2025-06', 100e0 * 24 / 43.5),
 ('CAR04 SB011 BP:1 2025-06',             'BP:1', N'DEPÓSITOS A CORTO PLAZO (Saldo)',   '2025-06', 65),
 ('CAR04 tasa SB011 BP:1 2025-06',        'BP:1', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', '2025-06', 100e0 * 24 / 41),
 ('CAR04 por confirmar sin cuenta',       'BP:1', N'Depósitos por confirmar',           '2025-06', NULL);

INSERT INTO @r
SELECT e.Prueba, e.Esperado, MAX(v.Valor), COUNT(v.Valor)
FROM @ess AS e
INNER JOIN dbo.CuadroFila AS f ON f.CuadroID = 'CAR04' AND f.Etiqueta = e.Etiqueta
LEFT JOIN @vs AS v ON v.Sector = e.Sector AND v.CuadroFilaID = f.CuadroFilaID AND v.Periodo = e.Periodo
GROUP BY e.Prueba, e.Esperado;

DECLARE @prueba varchar(60), @e float, @o float, @filas int;
DECLARE cr CURSOR LOCAL FAST_FORWARD FOR SELECT Prueba, Esperado, Obtenido, Filas FROM @r ORDER BY Prueba;
OPEN cr;
FETCH NEXT FROM cr INTO @prueba, @e, @o, @filas;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF (@e IS NULL AND @filas = 0) OR (@e IS NOT NULL AND @filas = 1 AND ABS(@o - @e) < 1e-9)
        PRINT CONCAT(N'OK    ', @prueba, N' = ', ISNULL(CAST(@o AS varchar(30)), N'(sin valor)'));
    ELSE
    BEGIN
        SET @fallas += 1;
        PRINT CONCAT(N'FALLA ', @prueba, N': esperado ', ISNULL(CAST(@e AS varchar(30)), N'(sin valor)'),
                     N', obtenido ', ISNULL(CAST(@o AS varchar(30)), N'(sin valor)'), N' en ', @filas, N' filas');
    END
    FETCH NEXT FROM cr INTO @prueba, @e, @o, @filas;
END
CLOSE cr; DEALLOCATE cr;

SELECT @n = (SELECT COUNT(*) FROM @esp) + (SELECT COUNT(*) FROM @ess) - (SELECT COUNT(*) FROM @r);
IF @n <> 0 BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA filas del catálogo no encontradas: ', @n); END

IF @fallas = 0 PRINT N'==> Pruebas LocalDB de 10_depositos: TODAS OK';
ELSE THROW 50091, N'Pruebas LocalDB de 10_depositos con fallas.', 1;
GO
