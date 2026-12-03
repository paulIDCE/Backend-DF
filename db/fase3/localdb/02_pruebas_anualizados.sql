/* =====================================================================================
   Fase 3 · LocalDB · 02 — Pruebas de 09_anualizados_bd.sql con datos sintéticos
   (00_base_minima.sql + 09). Nunca contra el servidor: agrega saldos de prueba a dbo.B11.

   Cuenta 5406 = 0,5 × mes millones (acumulado del año) → ANUALIZADO = 12 / mes × 0,5 × mes = 6 millones
   en la entidad 1001 (BP) y 12 en la 1002 (COOP, montos × 2). La 1003 (MU) no reporta 2025‑03.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM dbo.B11 WHERE CuentaID = 5406)
    INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
    SELECT b.FechaID, b.IFIID, 5406, 0.5e6 * MONTH(DATEADD(day, b.FechaID, '19500101')) * CASE b.IFIID WHEN 1002 THEN 2 ELSE 1 END
    FROM dbo.B11 AS b
    WHERE b.CuentaID = 1;
GO

DECLARE @fallas int = 0, @n int, @x float;

/* ---------- Catálogo: las 51 filas quedaron SUMA ANUALIZADO con un término de su cuenta ---------- */
SELECT @n = COUNT(*)
FROM dbo.CuadroFila AS f
WHERE f.CuadroID IN ('EFI03', 'SFN03', 'REP01') AND f.Codigo LIKE '@%A' AND f.Calculo = 'JSON';
IF @n = 0 PRINT N'OK    CATÁLOGO   ninguna fila @<cuenta>A de EFI03, SFN03 y REP01 sigue en JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO: ', @n, N' filas @<cuenta>A siguen en JSON'); END

SELECT @n = COUNT(*)
FROM dbo.CuadroFila AS f
WHERE f.CuadroID IN ('EFI03', 'SFN03') AND f.Calculo = 'JSON';
IF @n = 0 PRINT N'OK    CATÁLOGO   EFI03 y SFN03 sin filas en JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO: EFI03/SFN03 con ', @n, N' filas en JSON'); END

SELECT @n = COUNT(*)
FROM dbo.CuadroFila AS f
WHERE f.CuadroID IN ('EFI03', 'SFN03', 'REP01')
  AND f.Codigo IN ('@4204A', '@4301A', '@4407A', '@4602A', '@5201A', '@520105A', '@520110A', '@520115A', '@520120A',
                   '@520125A', '@5202A', '@5301A', '@5305A', '@5404A', '@5406A', '@5407A', '@5502A')
  AND f.Calculo = 'SUMA' AND f.OperacionN = 'ANUALIZADO' AND f.Escala = 1e-6
  AND (SELECT COUNT(*) FROM dbo.CuadroFilaTermino AS t WHERE t.CuadroFilaID = f.CuadroFilaID) = 1
  AND EXISTS (SELECT 1 FROM dbo.CuadroFilaTermino AS t
              WHERE t.CuadroFilaID = f.CuadroFilaID AND t.Rol = 'N' AND t.Fuente = 'CUENTA' AND t.Factor = 1
                AND t.CuentaID = TRY_CONVERT(int, SUBSTRING(f.Codigo, 2, LEN(f.Codigo) - 2)));
IF @n = 51 PRINT N'OK    CATÁLOGO   51 filas SUMA ANUALIZADO, escala 1e-6, un término: su cuenta';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA CATÁLOGO: ', @n, N' de 51 filas con la fórmula esperada'); END

/* ---------- Valores por entidad ---------- */
DECLARE @ve TABLE (IFIID int, CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI03', @IFIIDs = '1001,1002,1003';
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'REP01', @IFIIDs = '1001';

DECLARE @esp TABLE (Prueba varchar(60), Cuadro varchar(16), IFIID int, Periodo char(7), Esperado float NULL);
INSERT INTO @esp VALUES
 ('EFI03 @5406A BP 2024-03',          'EFI03', 1001, '2024-03', 6),
 ('EFI03 @5406A BP 2025-12',          'EFI03', 1001, '2025-12', 6),
 ('EFI03 @5406A COOP 2025-06',        'EFI03', 1002, '2025-06', 12),
 ('EFI03 @5406A MU sin 2025-03',      'EFI03', 1003, '2025-03', NULL),
 ('EFI03 @5406A MU 2025-04',          'EFI03', 1003, '2025-04', 6),
 ('REP01 @5406A BP 2025-11',          'REP01', 1001, '2025-11', 6);

DECLARE @r TABLE (Prueba varchar(60), Esperado float NULL, Obtenido float NULL, Filas int);
INSERT INTO @r
SELECT e.Prueba, e.Esperado, MAX(v.Valor), COUNT(v.Valor)
FROM @esp AS e
INNER JOIN dbo.Ifi AS i ON i.IFIID = e.IFIID
INNER JOIN dbo.CuadroFila AS f ON f.CuadroID = e.Cuadro AND f.Variante = api.fnResolverVariante(e.Cuadro, i.TipoEntidad)
                              AND f.IdSub = N'' AND f.Codigo = '@5406A'
LEFT JOIN @ve AS v ON v.IFIID = e.IFIID AND v.CuadroFilaID = f.CuadroFilaID AND v.Periodo = e.Periodo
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

SELECT @n = (SELECT COUNT(*) FROM @esp) - (SELECT COUNT(*) FROM @r);
IF @n <> 0 BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA filas del catálogo no encontradas: ', @n); END

/* ---------- Sector: COOP = solo la 1002 (montos × 2) ---------- */
DECLARE @vs TABLE (CuadroFilaID int, Periodo char(7), Valor float);
INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN03', @TiposEntidad = 'COOP';
SELECT @x = v.Valor FROM @vs AS v JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = v.CuadroFilaID
WHERE f.Codigo = '@5406A' AND v.Periodo = '2025-06';
IF ABS(@x - 12) < 1e-9 PRINT N'OK    SECTOR     SFN03 @5406A COOP 2025-06 = 12';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA SECTOR SFN03 @5406A COOP: ', ISNULL(CAST(@x AS varchar(30)), N'(sin valor)')); END

IF @fallas = 0 PRINT N'==> Pruebas LocalDB de 09_anualizados_bd: TODAS OK';
ELSE THROW 50090, N'Pruebas LocalDB de 09_anualizados_bd con fallas.', 1;
GO
