/* =====================================================================================
   Fase 4 · 03 — Pruebas del precálculo en el servidor (solo lectura)

   Requiere una carga LISTA para la firma actual de B11 (api.CalcularCuadros, a mano o
   disparado por la API). Compara el precalculado con el cálculo en vivo en TODOS los
   cuadros de esa carga, para una muestra:
     entidades: BP Pichincha (260), COAC Juventud Ecuatoriana Progresista (272) y una mutualista
     sectores:  1 nacional, 3 popular y solidario, 7 Coop. Segmento 1
   Los valores se guardan sin pérdida, pero el propio cálculo en vivo no es idéntico entre dos
   ejecuciones: SQL Server suma en paralelo y el orden de la suma cambia el último dígito binario
   (medido: hasta 3e-11 sobre valores de 1e5). Por eso se acepta una diferencia de redondeo de
   punto flotante, |a − b| ≤ 1e-9 · (|a| + |b|) + 1e-9, millones de veces menor que los decimales
   publicados. Cualquier otra diferencia, o un valor que falte en un lado, es una falla.
   Además mide la lectura.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;

DECLARE @fallas int = 0, @n int, @m int, @carga int, @firma varchar(100), @cid varchar(16), @amb varchar(10),
        @sid tinyint, @tipos varchar(100), @segs varchar(100), @ids varchar(100), @mu int, @t datetime2(7),
        @msVivo int, @msPre int, @msg nvarchar(400), @noVigentes nvarchar(max);
DECLARE @vivo TABLE (Unidad int, CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @vs TABLE (CuadroFilaID int, Periodo char(7), Valor float);
DECLARE @dif TABLE (CuadroID varchar(16), Unidad int, Comparados int, Exactos int, Redondeo int, Distintos int, MaxDif float);
DECLARE @lect TABLE (Unidad int, IdSub nvarchar(80), CuadroFilaID int, Desde char(7), Serie varbinary(max));
DECLARE @sectores TABLE (SectorID tinyint PRIMARY KEY);
INSERT INTO @sectores VALUES (1), (3), (7);

SET @firma = (SELECT Firma FROM api.vVentana);
SET @carga = (SELECT MAX(CargaID) FROM dbo.CargaCalculo WHERE Estado = 'LISTA' AND FirmaB11 = @firma);
IF @carga IS NULL
    THROW 50092, N'No hay una carga LISTA para la firma actual de B11: ejecutar antes api.CalcularCuadros.', 1;

SET @mu = (SELECT TOP (1) v.Unidad FROM dbo.CuadroValor AS v INNER JOIN dbo.Ifi AS i ON i.IFIID = v.Unidad
           WHERE v.CargaID = @carga AND v.CuadroID = 'EFI01' AND i.TipoEntidad = 'MU' ORDER BY v.Unidad);
SET @ids = CONCAT('260,272', ',' + CAST(@mu AS varchar(12)));

SELECT @n = COUNT(*), @m = SUM(Filas) FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga;
-- Cuadros cuya fórmula cambió después de calcular: la API no los lee de aquí (usa el cálculo en vivo).
SET @noVigentes = (SELECT STRING_AGG(CuadroID, ', ') FROM dbo.CargaCalculoCuadro
                   WHERE CargaID = @carga AND FirmaCuadro <> api.fnFirmaCuadro(CuadroID));
IF @noVigentes IS NOT NULL
BEGIN
    SET @msg = CONCAT(N'AVISO: cuadros no vigentes (fórmula cambiada; se recalculan en la próxima ejecución): ', @noVigentes);
    PRINT @msg;
END
SET @msg = CONCAT(N'Carga ', @carga, N': ', @n, N' cuadros, ', @m, N' series; entidades de prueba ', @ids);
PRINT @msg;

DECLARE cq CURSOR LOCAL FAST_FORWARD FOR
    SELECT cc.CuadroID, c.Ambito FROM dbo.CargaCalculoCuadro AS cc INNER JOIN dbo.Cuadro AS c ON c.CuadroID = cc.CuadroID
    WHERE cc.CargaID = @carga AND cc.FirmaCuadro = api.fnFirmaCuadro(cc.CuadroID) ORDER BY c.Orden;
OPEN cq; FETCH NEXT FROM cq INTO @cid, @amb;
WHILE @@FETCH_STATUS = 0
BEGIN
    DELETE FROM @vivo;
    IF @amb = 'ENTIDAD'
        INSERT INTO @vivo EXEC api.ObtenerValoresCuadroEntidades @CuadroID = @cid, @IFIIDs = @ids;
    ELSE
    BEGIN
        DECLARE cs CURSOR LOCAL FAST_FORWARD FOR
            SELECT s.SectorID, s.TiposEntidad, s.Segmentos FROM dbo.SectorCalculo AS s INNER JOIN @sectores AS x ON x.SectorID = s.SectorID;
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

    INSERT INTO @dif (CuadroID, Unidad, Comparados, Exactos, Redondeo, Distintos, MaxDif)
    SELECT @cid, ISNULL(a.Unidad, b.Unidad), COUNT(*),
           SUM(CASE WHEN a.Valor = b.Valor THEN 1 ELSE 0 END),
           SUM(CASE WHEN a.Valor <> b.Valor AND ABS(a.Valor - b.Valor) <= 1e-9 * (ABS(a.Valor) + ABS(b.Valor)) + 1e-9 THEN 1 ELSE 0 END),
           SUM(CASE WHEN a.Valor IS NULL OR b.Valor IS NULL OR ABS(a.Valor - b.Valor) > 1e-9 * (ABS(a.Valor) + ABS(b.Valor)) + 1e-9 THEN 1 ELSE 0 END),
           MAX(ABS(a.Valor - b.Valor))
    FROM (SELECT * FROM @vivo WHERE Valor IS NOT NULL) AS a
    FULL JOIN (SELECT v.Unidad, v.CuadroFilaID, s.Periodo, s.Valor
               FROM dbo.CuadroValor AS v CROSS APPLY api.fnDesempacarSerie(v.Desde, v.Serie) AS s
               WHERE v.CargaID = @carga AND v.CuadroID = @cid
                 AND v.Unidad IN (SELECT DISTINCT Unidad FROM @vivo
                                  UNION SELECT TRY_CONVERT(int, value) FROM STRING_SPLIT(CASE WHEN @amb = 'ENTIDAD' THEN @ids END, ',')
                                  UNION SELECT SectorID FROM @sectores WHERE @amb = 'SECTOR')) AS b
      ON a.Unidad = b.Unidad AND a.CuadroFilaID = b.CuadroFilaID AND a.Periodo = b.Periodo
    GROUP BY ISNULL(a.Unidad, b.Unidad);

    FETCH NEXT FROM cq INTO @cid, @amb;
END
CLOSE cq; DEALLOCATE cq;

DECLARE @comp int, @exac int, @red int, @maxDif float;
SELECT @comp = SUM(Comparados), @exac = SUM(Exactos), @red = SUM(Redondeo), @m = SUM(Distintos), @maxDif = MAX(MaxDif) FROM @dif;
SET @n = (SELECT COUNT(*) FROM @dif WHERE Distintos > 0);
SET @msg = CONCAT(N'Comparados ', @comp, N' valores: ', @exac, N' idénticos, ', @red,
                  N' distintos solo por redondeo de punto flotante (máx. ', CONVERT(varchar(30), @maxDif, 3), N'), ', @m, N' distintos de verdad');
PRINT @msg;
IF @m > 0
BEGIN
    SET @fallas += 1;
    SET @msg = CONCAT(N'FALLA 1: ', @m, N' valores distintos del cálculo en vivo (o que faltan en un lado) en ', @n, N' (cuadro, unidad)');
    PRINT @msg;
    SELECT * FROM @dif WHERE Distintos > 0 ORDER BY CuadroID, Unidad;
END
ELSE PRINT N'OK 1: precalculado = cálculo en vivo (salvo redondeo de punto flotante) en todos los cuadros vigentes, para la muestra';

-- Lectura: EFI06 horizontal de Pichincha, en vivo frente a precalculado (tiempo en el servidor).
DELETE FROM @vivo;
SET @t = SYSUTCDATETIME();
INSERT INTO @vivo EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'EFI06', @IFIIDs = '260', @IdSub = N'Análisis Horizontal (%)';
SET @msVivo = DATEDIFF(millisecond, @t, SYSUTCDATETIME());
SET @t = SYSUTCDATETIME();
INSERT INTO @lect EXEC api.ObtenerValoresPrecalculados @CargaID = @carga, @CuadroID = 'EFI06', @Unidades = '260',
                                                       @IdSub = N'Análisis Horizontal (%)';
SET @msPre = DATEDIFF(millisecond, @t, SYSUTCDATETIME());
SET @msg = CONCAT(N'Lectura EFI06 horizontal de Pichincha: en vivo ', @msVivo, N' ms; precalculado ', @msPre, N' ms (',
                  (SELECT COUNT(*) FROM @lect), N' series)');
PRINT @msg;

-- Resumen de la carga.
SELECT c.CargaID, c.Estado, c.Inicio, c.Fin, DATEDIFF(second, c.Inicio, c.Fin) AS Segundos, c.Unidades,
       (SELECT COUNT(*) FROM dbo.CargaCalculoCuadro WHERE CargaID = c.CargaID AND Reusado = 1) AS CuadrosReusados
FROM dbo.CargaCalculo AS c WHERE c.CargaID = @carga;
SELECT CuadroID, Reusado, Unidades, Filas, Ms FROM dbo.CargaCalculoCuadro WHERE CargaID = @carga ORDER BY Ms DESC;

IF @fallas > 0
BEGIN
    SET @msg = CONCAT(N'03_pruebas_precalculo: ', @fallas, N' FALLAS');
    THROW 50093, @msg, 1;
END
PRINT N'03_pruebas_precalculo: TODAS OK';
GO
