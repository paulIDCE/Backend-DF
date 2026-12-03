/* =====================================================================================
   Fase 5 · 04 — Pruebas del segmento por mes (solo lectura)
   Requiere 01, 02 y 03. Valores esperados: suma de la cuenta 1 (@1) del .sav por segmento del mes
   (db/fase5/segmentos_historicos_reporte.md), en millones de USD.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

DECLARE @fallas int = 0, @n int, @m int, @x float, @y float;
DECLARE @JEP varchar(15) = '0190115798001',        -- COAC. Juventud Ecuatoriana Progresista
        @DAQ varchar(15) = '0691706710001',        -- COAC. Fernando Daquilema
        @CCS varchar(15) = '1792021162001';        -- COAC. Cámara de Comercio de Santo Domingo
DECLARE @vs TABLE (CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @ene24 int = DATEDIFF(day, '19500101', '20240131'),     -- FechaID = dbo.fn_fechaid(fin de mes)
        @jun25 int = DATEDIFF(day, '19500101', '20250630'),
        @ene26 int = DATEDIFF(day, '19500101', '20260131'),
        @jun26 int = DATEDIFF(day, '19500101', '20260630'),
        @ago26 int = DATEDIFF(day, '19500101', '20260831');

/* ---------- 1. Estructura ---------- */
SELECT @n = COUNT(*) FROM (SELECT DISTINCT b.FechaID, b.IFIID FROM dbo.B11 AS b) AS x
WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID);
IF @n = 0 PRINT N'OK    1 Toda entidad y mes de B11 tiene segmento en IfiPeriodo';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 1 Entidades y meses de B11 sin IfiPeriodo: ', @n); END

SELECT @x = SUM(CAST(v.Filas AS float)) FROM api.vSaldoAgregado AS v WITH (NOEXPAND);
SELECT @y = COUNT_BIG(*) FROM dbo.B11;
IF @x = @y PRINT CONCAT(N'OK    2 La vista de sectores suma todas las filas de B11 (', CAST(@y AS bigint), N')');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 2 Filas en la vista: ', @x, N'; en B11: ', @y); END

IF OBJECT_DEFINITION(OBJECT_ID(N'api.vSaldoAgregado')) LIKE N'%IfiPeriodo%'
   AND OBJECT_DEFINITION(OBJECT_ID(N'api.vVentana')) LIKE N'%v.TipoEntidad, v.Segmento%'
   AND OBJECT_DEFINITION(OBJECT_ID(N'dbo.sp_etl_bce_v2')) LIKE N'%IfiPeriodo%'
    PRINT N'OK    3 Vista, firma y sp_etl_bce_v2 usan el segmento del mes';
ELSE BEGIN SET @fallas += 1; PRINT N'FALLA 3 Falta aplicar 01 o 03 (vista, firma o falta sp_etl_bce_v2)'; END

/* ---------- 2. Carga histórica ---------- */
SELECT @n = COUNT(*) FROM dbo.IfiPeriodo WHERE Origen = 'IFI' AND FechaID BETWEEN @ene24 AND @ago26;
SELECT @m = COUNT(*) FROM dbo.IfiPeriodo WHERE Origen = 'ARRASTRE' AND FechaID < @ene26;
IF @n = 0 AND @m = 0
    PRINT N'OK    4 2024-01 a 2026-08: todo segmento sale del .sav; los arrastres son solo de 2026';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 4 Filas con segmento de Ifi: ', @n, N'; arrastres antes de 2026: ', @m); END

SELECT @n = COUNT(*), @m = MIN(p.Segmento) * 10 + MAX(p.Segmento)
FROM dbo.IfiPeriodo AS p INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID
WHERE i.Ruc = @JEP AND p.FechaID BETWEEN @ene24 AND @ago26;
IF @n = 32 AND @m = 11 PRINT N'OK    5 JEP: S1 en los 32 meses (por Tamaño era 0, Sin Segmento)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 5 JEP: ', @n, N' meses; min*10+max = ', @m); END

SELECT @n = p.Segmento FROM dbo.IfiPeriodo AS p INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID
WHERE i.Ruc = @DAQ AND p.FechaID = @jun25;
SELECT @m = p.Segmento FROM dbo.IfiPeriodo AS p INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID
WHERE i.Ruc = @CCS AND p.FechaID = @jun26 AND p.Origen = 'ARRASTRE';
IF @n = 1 AND @m = 3
    PRINT N'OK    6 Daquilema S1 en 2025-06 (por Tamaño, 2); Cámara de Comercio de Santo Domingo arrastra S3 en 2026-06';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 6 Daquilema 2025-06: ', @n, N'; Cámara de Comercio 2026-06: ', @m); END

SELECT @n = COUNT(*) FROM dbo.IfiPeriodo AS p INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID
WHERE i.TipoEntidad IN ('BP', 'MU', 'PU') AND p.Segmento <> ISNULL(i.Segmento, 0);
IF @n = 0 PRINT N'OK    7 Bancos, mutualistas y banca pública: el segmento de cada mes es el de siempre';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 7 Filas de BP/MU/PU con otro segmento: ', @n); END

SELECT @n = COUNT(*) FROM dbo.Ifi AS i
CROSS APPLY (SELECT TOP (1) p.Segmento FROM dbo.IfiPeriodo AS p WHERE p.IFIID = i.IFIID AND p.Origen <> 'IFI' ORDER BY p.FechaID DESC) AS u
WHERE i.TipoEntidad = 'COOP' AND ISNULL(i.Segmento, -1) <> u.Segmento;
IF @n = 0 PRINT N'OK    8 Ifi.Segmento de cada cooperativa = segmento de su último mes';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 8 Cooperativas con Ifi.Segmento distinto del último mes: ', @n); END

/* ---------- 3. Sectores ---------- */
-- Activo (cuenta 1) de Coop. Segmento 1/3 en la vista, en millones
SELECT @x = SUM(v.Saldo) / 1e6 FROM api.vSaldoAgregado AS v WITH (NOEXPAND)
WHERE v.TipoEntidad = 'COOP' AND v.Segmento = 1 AND v.CuentaID = 1 AND v.FechaID = @ene24;
SELECT @y = SUM(v.Saldo) / 1e6 FROM api.vSaldoAgregado AS v WITH (NOEXPAND)
WHERE v.TipoEntidad = 'COOP' AND v.Segmento = 1 AND v.CuentaID = 1 AND v.FechaID = @jun26;
IF ABS(@x - 21391.6055) < 0.001 AND ABS(@y - 24736.0689) < 0.001
    PRINT CONCAT(N'OK    9 Activo Coop. Segmento 1: 2024-01 = ', ROUND(@x, 2), N'; 2026-06 = ', ROUND(@y, 2), N' (por Tamaño: 2 036,8 y 2 130,0)');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 9 Activo Coop. Segmento 1: 2024-01 = ', @x, N'; 2026-06 = ', @y); END

SELECT @x = SUM(v.Saldo) / 1e6 FROM api.vSaldoAgregado AS v WITH (NOEXPAND)
WHERE v.TipoEntidad = 'COOP' AND v.Segmento = 3 AND v.CuentaID = 1 AND v.FechaID = @jun26;
IF ABS(@x - 1532.2856) < 0.001
    PRINT CONCAT(N'OK   10 Activo Coop. Segmento 3, 2026-06 = ', ROUND(@x, 2), N' (con los arrastres)');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 10 Activo Coop. Segmento 3, 2026-06: ', @x); END

-- El mismo número por el camino del backend: SFN01 de Coop. Segmento 1
INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN01', @TiposEntidad = 'COOP', @Segmentos = '1';
SELECT @x = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
WHERE f.Codigo = '@1' AND v.Periodo = '2024-01';
IF ABS(@x - 21391.6055) < 0.001 PRINT N'OK   11 SFN01 Coop. Segmento 1, activo 2024-01 = 21 391,61';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 11 SFN01 Coop. Segmento 1, activo 2024-01: ', @x); END

-- SFPS (cooperativas sin filtro de segmento) no cambia: la vista suma lo mismo que B11
SELECT @x = SUM(v.Saldo) / 1e6 FROM api.vSaldoAgregado AS v WITH (NOEXPAND) WHERE v.TipoEntidad = 'COOP' AND v.CuentaID = 1 AND v.FechaID = @ene24;
SELECT @y = SUM(b.Saldo) / 1e6 FROM dbo.B11 AS b INNER JOIN dbo.Ifi AS i ON i.IFIID = b.IFIID
WHERE i.TipoEntidad = 'COOP' AND b.CuentaID = 1 AND b.FechaID = @ene24;
IF ABS(@x - @y) < 0.000001 PRINT CONCAT(N'OK   12 SFPS (todas las cooperativas) 2024-01 = ', ROUND(@x, 2), N', igual que antes');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 12 SFPS en la vista: ', @x, N'; en B11: ', @y); END

/* ---------- 4. Firma ---------- */
SELECT @n = MesesConDatos FROM api.vVentana;
IF @n = (SELECT COUNT(DISTINCT FechaID) FROM dbo.B11) PRINT N'OK   13 api.vVentana responde con la firma nueva';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 13 api.vVentana: ', @n, N' meses'); END

IF @fallas = 0 PRINT N'==> 04_pruebas_segmento: todo OK';
ELSE THROW 50098, N'04_pruebas_segmento: hay fallas', 1;
GO
