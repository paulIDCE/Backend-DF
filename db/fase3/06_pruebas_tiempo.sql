/* =====================================================================================
   Fase 3 · 06 — Pruebas de las operaciones en el tiempo (solo lectura)
   Requiere 03_operaciones_tiempo.sql y 04_formulas_tiempo.sql. Valores esperados = JSON
   publicados (análisis horizontal y EFI04 con 2 decimales; el resto con 4).
   Entidades: BP. PICHINCHA = 260, BP. AMAZONAS = 184.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

DECLARE @fallas int = 0, @n int, @x float, @y float, @z float;
DECLARE @AH nvarchar(80) = N'Análisis Horizontal (%)';
DECLARE @ve TABLE (IFIID int, CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @vs TABLE (CuadroFilaID int, Periodo char(7), Valor float);

/* ---------- 1. Catálogo ---------- */
SELECT @n = COUNT(*) FROM dbo.CuadroFila
WHERE CuadroID IN ('EFI06', 'SFN06') AND IdSub = @AH AND Calculo = 'RATIO'
  AND OperacionN = 'VARIACION_12' AND OperacionD = 'RETARDO_12';
IF @n = 6991 PRINT N'OK    1 Análisis horizontal: 6 991 filas (2 776 EFI06 + 4 215 SFN06) pasan a RATIO en el tiempo';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 1 Análisis horizontal: ', @n, N' filas (se esperaban 6 991)'); END

SELECT @n = COUNT(*) FROM dbo.CuadroFila WHERE CuadroID IN ('EFI06', 'SFN06') AND IdSub = @AH AND Calculo = 'JSON';
IF @n = 0 PRINT N'OK    2 Ninguna fila del análisis horizontal queda como JSON';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 2 Filas del análisis horizontal que siguen en JSON: ', @n); END

SELECT @n = COUNT(*) FROM dbo.CuadroFila
WHERE Calculo IN ('SUMA', 'RATIO') AND NOT EXISTS (SELECT 1 FROM dbo.CuadroFilaTermino t WHERE t.CuadroFilaID = CuadroFila.CuadroFilaID);
IF @n = 0 PRINT N'OK    3 Toda fila calculada tiene términos';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 3 Filas calculadas sin términos: ', @n); END

/* ---------- 2. Valores de entidad ---------- */
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI06', @IFIIDs = '260', @IdSub = @AH;
SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.CuentaID = 1 AND v.Periodo = '2026-06';
SELECT @n = COUNT(*) FROM @ve WHERE Periodo < '2025-01';
IF ABS(@x - 7.22) < 0.005 AND @n = 0
    PRINT CONCAT(N'OK    4 Horizontal Pichincha cuenta 1, 2026-06 = ', ROUND(@x, 4), N' (JSON 7,22); 2024 sin valor');
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 4 Horizontal Pichincha: ', @x, N'; valores de 2024: ', @n); END

DELETE FROM @ve;
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI03', @IFIIDs = '184';
SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = '@5A' AND v.Periodo = '2026-07';
SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = '@5A' AND v.Periodo = '2025-01';
IF ABS(@x - 50.1663) < 0.00005 AND ABS(@y - 44.5582) < 0.00005
    PRINT N'OK    5 EFI03 @5A BP Amazonas: 2026-07 = 50,1663 y 2025-01 = 44,5582 (anualizado)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 5 EFI03 @5A: ', @x, N' / ', @y); END

DELETE FROM @ve;
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI04', @IFIIDs = '260';
SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
WHERE f.Etiqueta = N'ACTIVO' AND REPLACE(UPPER(f.Grupo), N'Ó', N'O') = N'VARIACION MENSUAL' AND v.Periodo = '2026-06';
-- 2024-01 es el primer mes de B11: sin valor en toda fila con operación en el tiempo. Solo INGRESOS, GASTOS e
-- INGRESOS − GASTOS (niveles de las cuentas 5 y 4, desde 11_fuentes_usos.sql) lo tienen, igual que en el JSON.
SELECT @n = COUNT(*) FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
WHERE v.Periodo = '2024-01' AND NOT (f.Grupo = N'RESULTADOS' AND f.Etiqueta IN (N'INGRESOS', N'GASTOS', N'INGRESOS - GASTOS'));
IF ABS(@x - (-341.04)) < 0.005 AND @n = 0
    PRINT N'OK    6 EFI04 variación mensual ACTIVO Pichincha 2026-06 = −341,04; 2024-01 sin valor (salvo los niveles de RESULTADOS)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 6 EFI04 ACTIVO: ', @x, N'; valores de 2024-01: ', @n); END

DELETE FROM @ve;
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI07', @IFIIDs = '260', @IdSub = N'Cartera Total';
SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'tasa_IF011' AND v.Periodo = '2026-06';
IF ABS(@x - 7.2768) < 0.00005
    PRINT N'OK    7 EFI07 tasa_IF011 Pichincha 2026-06 = 7,2768';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 7 tasa_IF011: ', @x); END

DELETE FROM @ve;
INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI11', @IFIIDs = '260';
SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'IF002' AND v.Periodo = '2026-06';
SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'IF002' AND v.Periodo = '2025-12';
IF ABS(@x - 1.146) < 0.0005 AND ABS(@y - 1.1164) < 0.00005
    PRINT N'OK    8 ROA Pichincha: 2026-06 = 1,146 y 2025-12 = 1,1164 (diciembre con el activo del mes)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 8 ROA: ', @x, N' / ', @y); END

SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'IF004' AND v.Periodo = '2026-06';
SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'IF004' AND v.Periodo = '2025-12';
IF ABS(@x - 11.7935) < 0.00005 AND ABS(@y - 12.2043) < 0.00005
    PRINT N'OK    9 ROE Pichincha: 2026-06 = 11,7935 y 2025-12 = 12,2043 (diciembre: patrimonio − ganancia)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 9 ROE: ', @x, N' / ', @y); END

SELECT @n = COUNT(*) FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'IF002' AND v.Periodo BETWEEN '2024-01' AND '2024-11';
IF @n = 0 PRINT N'OK   10 ROA 2024-01 a 2024-11 sin valor (falta diciembre de 2023 en la BD)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 10 ROA con valor en 2024: ', @n); END

/* ---------- 3. Sector ---------- */
INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'CAR05', @TiposEntidad = 'BP,COOP,MU';
SELECT @n = COUNT(*) FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo IN ('IF002', 'IF004') AND v.Periodo = '2026-06';
IF @n = 2 PRINT N'OK   11 CAR05 sistema: ROA y ROE con valor en 2026-06';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 11 CAR05 ROA/ROE: ', @n, N' valores'); END

/* ---------- 4. Fórmulas sin nota técnica (07_formulas_sin_nota.sql) ---------- */
IF EXISTS (SELECT 1 FROM dbo.CuadroFila WHERE CuadroID = 'EFI03' AND Codigo = 'Gan_Eje_anual' AND Calculo = 'SUMA')
BEGIN
    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI03', @IFIIDs = '260';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'Gan_Eje_anual' AND v.Periodo = '2026-07';
    SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'Mar_Br_Fi_anual' AND v.Periodo = '2026-07';
    IF ABS(@x - 250.8412) < 0.001 AND ABS(@y - 1864.1852) < 0.001
        PRINT N'OK   12 EFI03 Pichincha 2026-07: Gan_Eje_anual = 250,8412 y Mar_Br_Fi_anual = 1 864,1852';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 12 Márgenes anualizados: ', @x, N' / ', @y); END

    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI07', @IFIIDs = '260', @IdSub = N'Cartera Total';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'Por_vencer' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'tasa_Por_vencer' AND v.Periodo = '2026-06';
    IF ABS(@x - 13677.0137) < 0.001 AND ABS(@y - 8.2709) < 0.00005
        PRINT N'OK   13 EFI07 Pichincha 2026-06: Por_vencer = 13 677,0137 y tasa_Por_vencer = 8,2709';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 13 Cartera por vencer: ', @x, N' / ', @y); END

    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI05', @IFIIDs = '260';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'PTR_9' AND v.Periodo = '2026-06';
    IF ABS(@x - 1652.433) < 0.001
        PRINT N'OK   14 EFI05 PTR_9 Pichincha 2026-06 = 1 652,433 (9 % de ACT_PON_RIESGO)';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 14 PTR_9: ', @x); END

    DELETE FROM @vs;
    INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN03', @TiposEntidad = 'BP,COOP,MU';
    SELECT @n = COUNT(*) FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo LIKE '%[_]anual' AND v.Periodo = '2026-06';
    IF @n = 7 PRINT N'OK   15 SFN03 sistema: los 7 márgenes anualizados con valor en 2026-06';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 15 SFN03 márgenes anualizados: ', @n, N' valores'); END
END
ELSE
    PRINT N'AVISO 12‑15 omitidas: falta ejecutar 07_formulas_sin_nota.sql';

/* ---------- 5. Anualizados validados con los saldos de la BD (09_anualizados_bd.sql) ---------- */
IF EXISTS (SELECT 1 FROM dbo.CuadroFila WHERE CuadroID = 'EFI03' AND Codigo = '@5406A' AND Calculo = 'SUMA')
BEGIN
    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI03', @IFIIDs = '260';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = '@5406A' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = '@5301A' AND v.Periodo = '2026-07';
    IF ABS(@x - 165.506) < 0.0001 AND ABS(@y - 70.534) < 0.0001
        PRINT N'OK   16 EFI03 Pichincha: @5406A 2026-06 = 165,506 y @5301A 2026-07 = 70,534 (anualizados)';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 16 EFI03 anualizados de la BD: ', @x, N' / ', @y); END

    DELETE FROM @vs;
    INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN03', @TiposEntidad = 'BP,COOP,MU';
    SELECT @x = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = '@5406A' AND v.Periodo = '2026-06';
    IF ABS(@x - 767.3342) < 0.0001
        PRINT N'OK   17 SFN03 sistema @5406A 2026-06 = 767,3342';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 17 SFN03 @5406A: ', @x); END

    SELECT @n = COUNT(*) FROM dbo.CuadroFila WHERE CuadroID IN ('EFI03', 'SFN03') AND Calculo = 'JSON';
    IF @n = 0 PRINT N'OK   18 EFI03 y SFN03 ya no tienen filas en JSON';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 18 EFI03/SFN03 con ', @n, N' filas en JSON'); END
END
ELSE
    PRINT N'AVISO 16‑18 omitidas: falta ejecutar 09_anualizados_bd.sql';

/* ---------- 6. Saldos de depósitos y sus tasas (10_depositos.sql) ---------- */
IF EXISTS (SELECT 1 FROM dbo.CuadroFila WHERE CuadroID = 'CAR04' AND Etiqueta = N'OBLIGACIONES CON EL PÚBLICO' AND Calculo = 'SUMA')
BEGIN
    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI10', @IFIIDs = '260';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'SB011' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.Codigo = 'tasa_SB2101' AND v.Periodo = '2026-06';
    IF ABS(@x - 18389.7371) < 0.0001 AND ABS(@y - 9.8438) < 0.00005
        PRINT N'OK   19 EFI10 Pichincha 2026-06: SB011 = 18 389,7371 (2101 + 2102 + 2103) y tasa_SB2101 = 9,8438';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 19 EFI10 depósitos: ', @x, N' / ', @y); END

    DELETE FROM @vs;
    INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'CAR04', @TiposEntidad = 'BP';
    SELECT @x = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.CuadroID = 'CAR04' AND f.Etiqueta = N'DEPÓSITOS A CORTO PLAZO (Saldo)' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID WHERE f.CuadroID = 'CAR04' AND f.Etiqueta = N'OBLIGACIONES CON EL PÚBLICO (%)' AND v.Periodo = '2026-06';
    IF ABS(@x - 61383.9679) < 0.0001 AND ABS(@y - 11.5781) < 0.00005
        PRINT N'OK   20 CAR04 sector privado 2026-06: corto plazo = 61 383,9679 y tasa de obligaciones = 11,5781';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 20 CAR04 sector privado: ', @x, N' / ', @y); END

    SELECT @n = COUNT(*) FROM dbo.CuadroFila
    WHERE CuadroID IN ('CAR04', 'EFI10') AND Calculo = 'JSON'
      AND NOT (Grupo = N'MONTO DE OPERACIONES PASIVAS (FLUJOS)' OR Etiqueta LIKE N'MOP - %' OR Etiqueta LIKE N'NUM - %' OR Etiqueta LIKE N'USD - %');
    IF @n = 0 PRINT N'OK   21 CAR04 y EFI10: solo los flujos (MOP, NUM, USD) siguen en JSON';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 21 CAR04/EFI10: ', @n, N' saldos o tasas siguen en JSON'); END
END
ELSE
    PRINT N'AVISO 19‑21 omitidas: falta ejecutar 10_depositos.sql';

/* ---------- 7. Fuentes y usos con la operación por término (03 + 11_fuentes_usos.sql) ---------- */
-- El JSON publica los totales como suma de valores ya redondeados (270,49 y 1 228,62); la BD da el valor exacto.
IF COL_LENGTH('dbo.CuadroFilaTermino', 'Operacion') IS NOT NULL
   AND EXISTS (SELECT 1 FROM dbo.CuadroFila WHERE CuadroID = 'EFI04' AND Grupo = N'FUENTES' AND Calculo = 'SUMA')
BEGIN
    DELETE FROM @ve;
    INSERT INTO @ve EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI04', @IFIIDs = '260';
    SELECT @x = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'EFI04' AND f.Grupo = N'FUENTES' AND f.Etiqueta = N'ACTIVO' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'EFI04' AND f.Grupo = N'USOS' AND f.Etiqueta = N'TOTAL USOS' AND v.Periodo = '2026-06';
    SELECT @n = COUNT(*) FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'EFI04' AND f.Grupo = N'FUENTES' AND v.Periodo = '2024-01';
    -- INGRESOS es el nivel de la cuenta 5: sí tiene valor en el primer mes (JSON 188,9437).
    SELECT @z = v.Valor FROM @ve v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'EFI04' AND f.Grupo = N'RESULTADOS' AND f.Etiqueta = N'INGRESOS' AND v.Periodo = '2024-01';
    IF ABS(@x - 270.4801) < 0.0001 AND ABS(@y - 1228.6174) < 0.0001 AND @n = 0 AND ABS(@z - 188.9437) < 0.0001
        PRINT N'OK   22 EFI04 Pichincha 2026-06: FUENTES ACTIVO = 270,4801 y TOTAL USOS = 1 228,6174; 2024-01: FUENTES sin valor, INGRESOS = 188,9437';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 22 EFI04 fuentes y usos: ', @x, N' / ', @y, N' / FUENTES 2024-01: ', @n, N' / INGRESOS 2024-01: ', @z); END

    DELETE FROM @vs;
    INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN04', @TiposEntidad = 'BP';
    SELECT @x = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'SFN04' AND f.Grupo = N'FUENTES' AND f.Etiqueta = N'ACTIVO' AND v.Periodo = '2026-06';
    SELECT @y = v.Valor FROM @vs v JOIN dbo.CuadroFila f ON f.CuadroFilaID = v.CuadroFilaID
    WHERE f.CuadroID = 'SFN04' AND f.Etiqueta = N'RESULTADOS + FUENTES - USOS' AND v.Periodo = '2026-06';
    IF ABS(@x - 1404.0597) < 0.0001 AND ABS(@y - 2282.0467) < 0.0001
        PRINT N'OK   23 SFN04 sector privado 2026-06: FUENTES ACTIVO = 1 404,0597 y RESULTADOS + FUENTES - USOS = 2 282,0467';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 23 SFN04 sector privado: ', @x, N' / ', @y); END

    SELECT @n = COUNT(*) FROM dbo.CuadroFila WHERE CuadroID IN ('EFI04', 'SFN04') AND Calculo = 'JSON';
    IF @n = 0 PRINT N'OK   24 EFI04 y SFN04 ya no tienen filas en JSON';
    ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 24 EFI04/SFN04 con ', @n, N' filas en JSON'); END
END
ELSE
    PRINT N'AVISO 22‑24 omitidas: falta ejecutar 03 (operación por término) y 11_fuentes_usos.sql';

/* ---------- Resumen: filas que siguen en JSON por cuadro ---------- */
PRINT N'';
PRINT N'Filas que siguen tomando su valor del JSON:';
DECLARE @c varchar(16), @k int;
DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
    SELECT CuadroID, COUNT(*) FROM dbo.CuadroFila WHERE Calculo = 'JSON' GROUP BY CuadroID ORDER BY CuadroID;
OPEN cur;
FETCH NEXT FROM cur INTO @c, @k;
WHILE @@FETCH_STATUS = 0
BEGIN
    PRINT CONCAT(N'  ', @c, N': ', @k);
    FETCH NEXT FROM cur INTO @c, @k;
END
CLOSE cur; DEALLOCATE cur;

IF @fallas = 0 PRINT N'==> 06_pruebas_tiempo: TODAS OK';
ELSE THROW 50098, N'06_pruebas_tiempo: hay fallas', 1;
GO
