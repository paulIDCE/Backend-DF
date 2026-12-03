/* =====================================================================================
   Fase 3 · LocalDB · 04 — Operación por término (03) y fuentes y usos (11), con datos sintéticos
   (00_base_minima.sql + 11). Nunca contra el servidor: agrega saldos de prueba a dbo.B11.

   k = 0 en 2024‑01; montos × factor (1001 BP: 1, 1002 COOP: 2, 1003 MU: 1, que no reporta 2025‑03):
     11 = 10 + 3 × (k mod 2)   sube 3 en los meses impares de k y baja 3 en los pares
     13 = 5 + k                sube 1 cada mes        14 = 50 + k (de la base): sube 1
     23 = 40 − k               baja 1 cada mes        2 = 100 − 2k: baja 2 (VARIACIÓN MENSUAL de PASIVOS)
     4 = mes, 5 = 2 × mes      (de la base, acumulados del año)
   2025‑06 es k = 17 (impar): FUENTES ACTIVO = 3 + 1 + 1 = 5; en 2025‑07 (k = 18): FUENTES 2 y USOS 3.
   Además compara TODO EFI04 con un cálculo independiente (LAG sobre B11) para las tres entidades.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM dbo.B11 WHERE CuentaID = 11)
    INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
    SELECT b.FechaID, b.IFIID, c.CuentaID, c.Valor * CASE b.IFIID WHEN 1002 THEN 2 ELSE 1 END * 1e6
    FROM (SELECT FechaID, IFIID, DATEDIFF(month, '20240131', DATEADD(day, FechaID, '19500101')) AS k
          FROM dbo.B11 WHERE CuentaID = 1) AS b
    CROSS APPLY (VALUES (11, 10e0 + 3 * (b.k % 2)), (13, 5e0 + b.k), (23, 40e0 - b.k), (2, 100e0 - 2 * b.k)) AS c (CuentaID, Valor);
GO

DECLARE @fallas int = 0, @n int, @x float;
DECLARE @V nvarchar(400) = N'VARIACIÓN MENSUAL';

/* ---------- Catálogo ---------- */
SELECT @n = COUNT(*) FROM dbo.CuadroFila WHERE CuadroID IN ('EFI04', 'SFN04') AND Calculo = 'JSON';
IF @n = 0 PRINT N'OK    CATÁLOGO   EFI04 y SFN04 sin filas en JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO: ', @n, N' filas de EFI04/SFN04 en JSON'); END

SELECT @n = COUNT(*) FROM dbo.CuadroFila AS f
WHERE f.CuadroID = 'EFI04' AND f.Grupo = N'FUENTES' AND f.Calculo = 'SUMA' AND ISNULL(f.OperacionN, 'NIVEL') = 'NIVEL'
  AND NOT EXISTS (SELECT 1 FROM dbo.CuadroFilaTermino AS t WHERE t.CuadroFilaID = f.CuadroFilaID AND ISNULL(t.Operacion, '') <> 'ALZA_1');
IF @n = 28 PRINT N'OK    CATÁLOGO   las 28 filas de FUENTES: todos sus términos ALZA_1';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO FUENTES: ', @n, N' de 28'); END

SELECT @n = COUNT(*) FROM dbo.CuadroFilaTermino AS t INNER JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = t.CuadroFilaID
WHERE f.CuadroID = 'EFI04' AND f.Etiqueta = N'TOTAL USOS' AND t.Operacion = 'BAJA_1';
IF @n = 24 PRINT N'OK    CATÁLOGO   TOTAL USOS = BAJA_1 de las 24 cuentas';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO TOTAL USOS: ', @n, N' términos BAJA_1'); END

DECLARE @p TABLE (CuadroFilaID int, Variante varchar(20), IdSub nvarchar(80), Orden int, Codigo varchar(64), CodigoBase varchar(16),
                  Grupo nvarchar(300), Variable nvarchar(800), Nivel tinyint, SegmentoCredito nvarchar(80), Unidad nvarchar(100),
                  Calculo varchar(8), OperacionN varchar(16), OperacionD varchar(16), OperacionTermino varchar(16));
INSERT INTO @p EXEC api.ObtenerPlantilla @CuadroID = 'EFI04';
IF EXISTS (SELECT 1 FROM @p WHERE Grupo = N'USOS' AND Variable = N'ACTIVO' AND OperacionTermino = 'BAJA_1')
   AND EXISTS (SELECT 1 FROM @p WHERE Grupo = @V AND Variable = N'ACTIVO' AND OperacionTermino IS NULL AND OperacionN = 'VARIACION_1')
    PRINT N'OK    PLANTILLA  OperacionTermino: BAJA_1 en USOS, NULL donde la operación es de la fila';
ELSE BEGIN SET @fallas += 1; PRINT N'FALLA PLANTILLA OperacionTermino'; END

/* ---------- Valores por entidad, calculados a mano ---------- */
DECLARE @ve TABLE (IFIID int, CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI04', @IFIIDs = '1001,1002,1003';

DECLARE @esp TABLE (Prueba varchar(60), Grupo nvarchar(400), Etiqueta nvarchar(400), IFIID int, Periodo char(7), Esperado float NULL);
INSERT INTO @esp VALUES
 ('FUENTES fondos BP 2025-06 (sube 3)',   N'FUENTES',    N'FONDOS DISPONIBLES', 1001, '2025-06', 3),
 ('USOS fondos BP 2025-06',               N'USOS',       N'FONDOS DISPONIBLES', 1001, '2025-06', 0),
 ('FUENTES fondos BP 2025-07 (baja 3)',   N'FUENTES',    N'FONDOS DISPONIBLES', 1001, '2025-07', 0),
 ('USOS fondos BP 2025-07',               N'USOS',       N'FONDOS DISPONIBLES', 1001, '2025-07', 3),
 ('FUENTES ACTIVO BP 2025-06 = 3+1+1',    N'FUENTES',    N'ACTIVO',             1001, '2025-06', 5),
 ('FUENTES ACTIVO BP 2025-07 = 0+1+1',    N'FUENTES',    N'ACTIVO',             1001, '2025-07', 2),
 ('USOS ACTIVO BP 2025-07',               N'USOS',       N'ACTIVO',             1001, '2025-07', 3),
 ('FUENTES ACTIVO COOP 2025-06 (x2)',     N'FUENTES',    N'ACTIVO',             1002, '2025-06', 10),
 ('USOS oblig. inmediatas BP 2025-06',    N'USOS',       N'OBLIGACIONES INMEDIATAS', 1001, '2025-06', 1),
 ('FUENTES ACTIVO sin historia 2024-01',  N'FUENTES',    N'ACTIVO',             1001, '2024-01', NULL),
 ('FUENTES ACTIVO MU sin 2025-03',        N'FUENTES',    N'ACTIVO',             1003, '2025-03', NULL),
 ('FUENTES ACTIVO MU sin mes anterior',   N'FUENTES',    N'ACTIVO',             1003, '2025-04', NULL),
 ('FUENTES ACTIVO MU 2025-05',            N'FUENTES',    N'ACTIVO',             1003, '2025-05', 2),
 ('VARIACION PASIVOS BP 2025-06',         @V,            N'PASIVOS',            1001, '2025-06', -2),
 ('RESULTADOS ingresos BP 2025-06',       N'RESULTADOS', N'INGRESOS',           1001, '2025-06', 12),
 ('RESULTADOS ingresos - gastos BP',      N'RESULTADOS', N'INGRESOS - GASTOS',  1001, '2025-06', 6),
 ('RESULTADOS + F - U sin historia',      N'RESULTADOS', N'RESULTADOS + FUENTES - USOS', 1001, '2024-01', NULL);

DECLARE @r TABLE (Prueba varchar(60), Esperado float NULL, Obtenido float NULL, Filas int);
INSERT INTO @r
SELECT e.Prueba, e.Esperado, MAX(v.Valor), COUNT(v.Valor)
FROM @esp AS e
INNER JOIN dbo.CuadroFila AS f ON f.CuadroID = 'EFI04' AND f.Grupo = e.Grupo AND f.Etiqueta = e.Etiqueta
LEFT JOIN @ve AS v ON v.IFIID = e.IFIID AND v.CuadroFilaID = f.CuadroFilaID AND v.Periodo = e.Periodo
GROUP BY e.Prueba, e.Esperado;

/* ---------- Sector ---------- */
DECLARE @vs TABLE (Sector varchar(8), CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @tmp TABLE (CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @tmp EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN04', @TiposEntidad = 'COOP';
INSERT INTO @vs SELECT 'COOP', * FROM @tmp;
DELETE FROM @tmp;
INSERT INTO @tmp EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN04', @TiposEntidad = 'BP', @Segmentos = '1';
INSERT INTO @vs SELECT 'BP:1', * FROM @tmp;

DECLARE @ess TABLE (Prueba varchar(60), Sector varchar(8), Grupo nvarchar(400), Etiqueta nvarchar(400), Periodo char(7), Esperado float NULL);
INSERT INTO @ess VALUES
 ('SFN04 FUENTES ACTIVO COOP 2025-06',    'COOP', N'FUENTES', N'ACTIVO',             '2025-06', 10),
 ('SFN04 USOS fondos BP:1 2025-07',       'BP:1', N'USOS',    N'FONDOS DISPONIBLES', '2025-07', 3),
 ('SFN04 FUENTES ACTIVO sin historia',    'BP:1', N'FUENTES', N'ACTIVO',             '2024-01', NULL);
INSERT INTO @r
SELECT e.Prueba, e.Esperado, MAX(v.Valor), COUNT(v.Valor)
FROM @ess AS e
INNER JOIN dbo.CuadroFila AS f ON f.CuadroID = 'SFN04' AND f.Grupo = e.Grupo AND f.Etiqueta = e.Etiqueta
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

/* ---------- Todo EFI04 contra un cálculo independiente (LAG sobre B11) ---------- */
DECLARE @ind TABLE (IFIID int, CuadroFilaID int, FechaID int, Valor float, PRIMARY KEY (IFIID, CuadroFilaID, FechaID));
WITH s AS (
    SELECT b.IFIID, b.CuentaID, b.FechaID, CAST(b.Saldo AS float) AS Saldo,
           LAG(CAST(b.Saldo AS float)) OVER (PARTITION BY b.IFIID, b.CuentaID ORDER BY b.FechaID) AS Previo,
           LAG(b.FechaID) OVER (PARTITION BY b.IFIID, b.CuentaID ORDER BY b.FechaID) AS FechaPrevia
    FROM dbo.B11 AS b WHERE b.IFIID IN (1001, 1002, 1003) AND b.Saldo IS NOT NULL
), termino AS (
    SELECT s.IFIID, f.CuadroFilaID, s.FechaID,
           t.Factor * CASE WHEN t.Operacion IS NULL THEN s.Saldo
                           WHEN s.FechaPrevia <> DATEDIFF(day, '19500101', EOMONTH(DATEADD(day, s.FechaID, CAST('19500101' AS date)), -1))
                                OR s.FechaPrevia IS NULL THEN NULL
                           WHEN t.Operacion = 'VARIACION_1' THEN s.Saldo - s.Previo
                           WHEN t.Operacion = 'ALZA_1' THEN IIF(s.Saldo > s.Previo, s.Saldo - s.Previo, 0)
                           ELSE IIF(s.Saldo < s.Previo, s.Previo - s.Saldo, 0) END AS Valor
    FROM dbo.CuadroFila AS f
    INNER JOIN dbo.CuadroFilaTermino AS t ON t.CuadroFilaID = f.CuadroFilaID
    INNER JOIN s ON s.CuentaID = t.CuentaID
    WHERE f.CuadroID = 'EFI04' AND f.Grupo <> @V      -- VARIACIÓN MENSUAL usa la operación de la fila (ya probada en 01)
)
INSERT INTO @ind
SELECT IFIID, CuadroFilaID, FechaID, SUM(Valor) * 1e-6
FROM termino GROUP BY IFIID, CuadroFilaID, FechaID HAVING COUNT(*) = COUNT(Valor);

SELECT @n = COUNT(*)
FROM (SELECT v.IFIID, v.CuadroFilaID, DATEDIFF(day, '19500101', EOMONTH(CAST(v.Periodo + '-01' AS date))) AS FechaID, v.Valor
      FROM @ve AS v INNER JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Grupo <> @V) AS sp
FULL JOIN @ind AS i ON i.IFIID = sp.IFIID AND i.CuadroFilaID = sp.CuadroFilaID AND i.FechaID = sp.FechaID
WHERE sp.IFIID IS NULL OR i.IFIID IS NULL OR ABS(sp.Valor - i.Valor) > 1e-9;
SELECT @x = COUNT(*) FROM @ind;
IF @n = 0 AND @x > 0 PRINT CONCAT(N'OK    INDEPEND.  EFI04 (fuentes, usos, resultados) = cálculo con LAG en los ', @x, N' valores');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA INDEPEND. EFI04: ', @n, N' diferencias en ', @x, N' valores'); END

IF @fallas = 0 PRINT N'==> Pruebas LocalDB de la operación por término y 11_fuentes_usos: TODAS OK';
ELSE THROW 50092, N'Pruebas LocalDB de 11_fuentes_usos con fallas.', 1;
GO
