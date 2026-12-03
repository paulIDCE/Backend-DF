/* =====================================================================================
   Fase 4 · LocalDB · 01 — Pruebas del precálculo con la base sintética de
   db/fase3/localdb/00_base_minima.sql (nunca contra el servidor).

   Orden: 00_base_minima, fase0 00‑03, fase2 00‑02, fase3 01, 03, 04 y 07, fase4 01 y 02
   (dos veces), este script y db/fase3/localdb/99_borrar.sql. Ver db/fase4/README.md.

   Comprueba:
     1. Precalculado = cálculo en vivo (diferencia 0) en todos los cuadros, las 3 entidades
        y los 10 sectores.
     2. Una segunda ejecución sin cambios reutiliza todos los cuadros y da lo mismo.
     3. Editar la fórmula de un cuadro: el estado lo marca como no vigente, la siguiente
        ejecución recalcula solo ese cuadro y borra la carga ya reemplazada.
     4. api.ObtenerValoresPrecalculados filtra por unidad y sub-vista.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

IF SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Estas pruebas modifican datos: solo se ejecutan en LocalDB.', 1;

DECLARE @fallas int = 0, @n int, @m int, @carga int, @carga1 int, @carga2 int, @cid varchar(16), @amb varchar(10),
        @sid tinyint, @tipos varchar(100), @segs varchar(100), @ids varchar(100) = '1001,1002,1003',
        @fila int, @escala float, @msg nvarchar(400);
DECLARE @vivo TABLE (Unidad int, CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @vs TABLE (CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @dif TABLE (Carga int, CuadroID varchar(16), Unidad int, Diferencias int);

/* ---------- 1. Primera ejecución y comparación con el cálculo en vivo ---------- */
-- (api.CalcularCuadros usa INSERT…EXEC por dentro: no se puede capturar con otro INSERT…EXEC)
EXEC api.CalcularCuadros @IFIIDs = @ids, @Lote = 2;
SET @carga1 = (SELECT MAX(CargaID) FROM dbo.CargaCalculo);
IF (SELECT Estado FROM dbo.CargaCalculo WHERE CargaID = @carga1) <> 'LISTA'
BEGIN SET @fallas += 1; PRINT N'FALLA 1a: la primera ejecución no quedó LISTA'; END

-- Compara la carga contra el vivo en todos los cuadros calculados.
SET @carga = @carga1;
DECLARE cq CURSOR LOCAL FAST_FORWARD FOR
    SELECT cc.CuadroID, c.Ambito FROM dbo.CargaCalculoCuadro AS cc INNER JOIN dbo.Cuadro AS c ON c.CuadroID = cc.CuadroID
    WHERE cc.CargaID = @carga;
OPEN cq; FETCH NEXT FROM cq INTO @cid, @amb;
WHILE @@FETCH_STATUS = 0
BEGIN
    DELETE FROM @vivo;
    IF @amb = 'ENTIDAD'
        INSERT INTO @vivo EXEC api.ObtenerValoresCuadroEntidades @CuadroID = @cid, @IFIIDs = @ids;
    ELSE
    BEGIN
        DECLARE cs CURSOR LOCAL FAST_FORWARD FOR SELECT SectorID, TiposEntidad, Segmentos FROM dbo.SectorCalculo;
        OPEN cs; FETCH NEXT FROM cs INTO @sid, @tipos, @segs;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            DELETE FROM @vs;
            INSERT INTO @vs EXEC api.ObtenerValoresCuadroSector @CuadroID = @cid, @TiposEntidad = @tipos, @Segmentos = @segs;
            INSERT INTO @vivo SELECT @sid, CuadroFilaID, Periodo, Valor FROM @vs;
            FETCH NEXT FROM cs INTO @sid, @tipos, @segs;
        END
        CLOSE cs; DEALLOCATE cs;
    END

    INSERT INTO @dif (Carga, CuadroID, Unidad, Diferencias)
    SELECT @carga, @cid, ISNULL(a.Unidad, b.Unidad), COUNT(*)
    FROM (SELECT * FROM @vivo WHERE Valor IS NOT NULL) AS a
    FULL JOIN (SELECT v.Unidad, v.CuadroFilaID, s.Periodo, s.Valor
               FROM dbo.CuadroValor AS v CROSS APPLY api.fnDesempacarSerie(v.Desde, v.Serie) AS s
               WHERE v.CargaID = @carga AND v.CuadroID = @cid) AS b
      ON a.Unidad = b.Unidad AND a.CuadroFilaID = b.CuadroFilaID AND a.Periodo = b.Periodo
    WHERE a.Valor IS NULL OR b.Valor IS NULL OR ABS(a.Valor - b.Valor) > 1e-9 * (ABS(a.Valor) + ABS(b.Valor)) + 1e-9   -- redondeo de punto flotante: ver db/fase4/03
    GROUP BY ISNULL(a.Unidad, b.Unidad);

    FETCH NEXT FROM cq INTO @cid, @amb;
END
CLOSE cq; DEALLOCATE cq;

SELECT @n = COUNT(*), @m = ISNULL(SUM(Diferencias), 0) FROM @dif;
IF @carga1 IS NULL OR NOT EXISTS (SELECT 1 FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga1)
BEGIN SET @fallas += 1; PRINT N'FALLA 1c: la primera ejecución no calculó ningún cuadro'; END
ELSE IF @n > 0
BEGIN
    SET @fallas += 1;
    SET @msg = CONCAT(N'FALLA 1b: ', @m, N' valores distintos del vivo en ', @n, N' (cuadro, unidad)');
    PRINT @msg;
    SELECT * FROM @dif;
END
ELSE
BEGIN
    SELECT @n = COUNT(*), @m = SUM(Filas) FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga1;
    SET @msg = CONCAT(N'OK 1: precalculado = vivo en ', @n, N' cuadros (', @m, N' series)');
    PRINT @msg;
END

/* ---------- 2. Segunda ejecución sin cambios: reutiliza todo ---------- */
EXEC api.CalcularCuadros @IFIIDs = @ids, @Lote = 2;
SET @carga2 = (SELECT MAX(CargaID) FROM dbo.CargaCalculo);
SELECT @n = COUNT(*) FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga2 AND Reusado = 0;
SELECT @m = COUNT(*) FROM (SELECT * FROM dbo.CuadroValor WHERE CargaID = @carga2) AS a
         FULL JOIN (SELECT * FROM dbo.CuadroValor WHERE CargaID = @carga1) AS b
           ON b.CuadroID = a.CuadroID AND b.Unidad = a.Unidad AND b.IdSub = a.IdSub AND b.CuadroFilaID = a.CuadroFilaID
         WHERE a.Serie IS NULL OR b.Serie IS NULL OR a.Serie <> b.Serie;
IF @carga2 IS NULL OR @carga2 = @carga1 OR NOT EXISTS (SELECT 1 FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga2)
   OR @n > 0 OR @m > 0 OR (SELECT Estado FROM dbo.CargaCalculo WHERE CargaID = @carga1) <> 'ANTERIOR'
BEGIN SET @fallas += 1; SET @msg = CONCAT(N'FALLA 2: recalculados ', @n, N', series distintas ', @m); PRINT @msg; END
ELSE PRINT N'OK 2: la segunda ejecución reutilizó todos los cuadros, mismas series, y la primera quedó como ANTERIOR';

/* ---------- 3. Editar una fórmula: vigencia, recálculo de ese cuadro y limpieza ---------- */
SELECT TOP (1) @fila = CuadroFilaID, @escala = Escala FROM dbo.CuadroFila
WHERE CuadroID = 'EFI01' AND Calculo = 'SUMA' ORDER BY CuadroFilaID;
UPDATE dbo.CuadroFila SET Escala = Escala * 2 WHERE CuadroFilaID = @fila;

DECLARE @vig TABLE (CuadroID varchar(16));
-- Un SP con varios resultsets no se puede capturar con INSERT…EXEC: se replica su consulta de vigencia.
INSERT INTO @vig SELECT cc.CuadroID FROM dbo.CargaCalculoCuadro AS cc
                 WHERE cc.CargaID = @carga2 AND cc.FirmaCuadro = api.fnFirmaCuadro(cc.CuadroID);
IF EXISTS (SELECT 1 FROM @vig WHERE CuadroID = 'EFI01')
       OR (SELECT COUNT(*) FROM @vig) <> (SELECT COUNT(*) - 1 FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga2)
BEGIN SET @fallas += 1; PRINT N'FALLA 3a: la edición de EFI01 no lo dejó como no vigente (y solo a él)'; END
ELSE PRINT N'OK 3a: editar EFI01 lo deja no vigente y al resto vigente';

EXEC api.CalcularCuadros @IFIIDs = @ids, @Lote = 2;
SET @carga = (SELECT MAX(CargaID) FROM dbo.CargaCalculo);
SELECT @n = COUNT(*) FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga AND Reusado = 0;
IF @n <> 1 OR NOT EXISTS (SELECT 1 FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga AND CuadroID = 'EFI01' AND Reusado = 0)
BEGIN SET @fallas += 1; SET @msg = CONCAT(N'FALLA 3b: se recalcularon ', @n, N' cuadros; se esperaba solo EFI01'); PRINT @msg; END
ELSE PRINT N'OK 3b: la tercera ejecución recalculó solo EFI01';

-- EFI01 recalculado = vivo con la fórmula nueva.
DELETE FROM @vivo;
INSERT INTO @vivo EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI01', @IFIIDs = @ids;
SELECT @n = COUNT(*)
FROM (SELECT * FROM @vivo WHERE Valor IS NOT NULL) AS a
FULL JOIN (SELECT v.Unidad, v.CuadroFilaID, s.Periodo, s.Valor
           FROM dbo.CuadroValor AS v CROSS APPLY api.fnDesempacarSerie(v.Desde, v.Serie) AS s
           WHERE v.CargaID = @carga AND v.CuadroID = 'EFI01') AS b
  ON a.Unidad = b.Unidad AND a.CuadroFilaID = b.CuadroFilaID AND a.Periodo = b.Periodo
WHERE a.Valor IS NULL OR b.Valor IS NULL OR ABS(a.Valor - b.Valor) > 1e-9 * (ABS(a.Valor) + ABS(b.Valor)) + 1e-9;
IF @n > 0
BEGIN SET @fallas += 1; SET @msg = CONCAT(N'FALLA 3c: EFI01 recalculado difiere del vivo en ', @n, N' valores'); PRINT @msg; END
ELSE PRINT N'OK 3c: EFI01 recalculado = vivo con la fórmula nueva';

IF EXISTS (SELECT 1 FROM dbo.CuadroValor WHERE CargaID = @carga1)
   OR NOT EXISTS (SELECT 1 FROM dbo.CuadroValor WHERE CargaID = @carga2)
BEGIN SET @fallas += 1; PRINT N'FALLA 3d: limpieza: la carga reemplazada antes no se borró, o se borró la que estaba en uso'; END
ELSE PRINT N'OK 3d: se borró la carga ya reemplazada y se conservó la que estaba en uso';

UPDATE dbo.CuadroFila SET Escala = @escala WHERE CuadroFilaID = @fila;
EXEC api.CalcularCuadros @IFIIDs = @ids, @Lote = 2;   -- deja la base coherente con la fórmula original
SET @carga = (SELECT MAX(CargaID) FROM dbo.CargaCalculo);

/* ---------- 4. Lectura filtrada ---------- */
DECLARE @lect TABLE (Unidad int, IdSub nvarchar(80), CuadroFilaID int, Desde char(7), Serie varbinary(max));
INSERT INTO @lect EXEC api.ObtenerValoresPrecalculados @CargaID = @carga, @CuadroID = 'EFI06', @Unidades = '1001',
                                                       @IdSub = N'Análisis Horizontal (%)';
IF NOT EXISTS (SELECT 1 FROM @lect) OR EXISTS (SELECT 1 FROM @lect WHERE Unidad <> 1001 OR IdSub <> N'Análisis Horizontal (%)')
BEGIN SET @fallas += 1; PRINT N'FALLA 4a: la lectura por unidad y sub-vista no filtró bien'; END
ELSE PRINT N'OK 4a: lectura por unidad y sub-vista';

DELETE FROM @lect;
INSERT INTO @lect EXEC api.ObtenerValoresPrecalculados @CargaID = @carga, @CuadroID = 'SFN01';
-- Sectores con alguna entidad (en la base sintética no todos tienen: igual que en vivo, sin valores).
SET @n = (SELECT COUNT(*) FROM dbo.SectorCalculo AS s
          WHERE EXISTS (SELECT 1 FROM dbo.Ifi AS i
                        WHERE i.TipoEntidad IN (SELECT value FROM STRING_SPLIT(s.TiposEntidad, ','))
                          AND (s.Segmentos IS NULL OR CAST(i.Segmento AS varchar(3)) IN (SELECT value FROM STRING_SPLIT(s.Segmentos, ',')))));
IF (SELECT COUNT(DISTINCT Unidad) FROM @lect) <> @n
BEGIN SET @fallas += 1; SET @msg = CONCAT(N'FALLA 4b: SFN01 no trae los ', @n, N' sectores con entidades'); PRINT @msg; END
ELSE BEGIN SET @msg = CONCAT(N'OK 4b: SFN01 trae los ', @n, N' sectores con entidades'); PRINT @msg; END

/* ---------- 5. Formato: series comprimidas, ceros como "0" ---------- */
SELECT @n = COUNT(*),
       @m = SUM(CASE WHEN t.Texto IS NULL OR t.Texto NOT LIKE '[[]%]' OR ISJSON(t.Texto) = 0
                       OR t.Texto LIKE '%0.0000000000000000e+000%' THEN 1 ELSE 0 END)
FROM dbo.CuadroValor AS v
CROSS APPLY (SELECT CAST(DECOMPRESS(v.Serie) AS varchar(max)) AS Texto) AS t
WHERE v.CargaID = @carga;
IF @n = 0 OR @m > 0 OR NOT EXISTS (SELECT 1 FROM dbo.CuadroValor AS v
                                   CROSS APPLY OPENJSON(CAST(DECOMPRESS(v.Serie) AS varchar(max))) AS j
                                   WHERE v.CargaID = @carga AND j.[value] = '0')
BEGIN SET @fallas += 1; SET @msg = CONCAT(N'FALLA 5: ', @m, N' de ', @n, N' series mal guardadas (o ningún cero como "0")'); PRINT @msg; END
ELSE BEGIN SET @msg = CONCAT(N'OK 5: las ', @n, N' series están comprimidas, son JSON y los ceros van como "0"'); PRINT @msg; END

IF @fallas > 0
BEGIN
    SET @msg = CONCAT(N'01_pruebas_precalculo: ', @fallas, N' FALLAS');
    THROW 50091, @msg, 1;
END
PRINT N'01_pruebas_precalculo: TODAS OK';
GO
