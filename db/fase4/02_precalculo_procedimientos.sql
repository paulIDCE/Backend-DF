/* =====================================================================================
   Fase 4 · 02 — Procedimientos del precálculo de cuadros

   Para el backend:
     api.CalcularCuadros           calcula todos los cuadros del catálogo para la carga actual de
                                   B11 y los guarda en dbo.CuadroValor (lo dispara la API al ver
                                   una carga nueva; también se puede correr a mano)
     api.ObtenerEstadoCalculo      estado barato: carga lista para una firma, cuadros vigentes
                                   (su fórmula no cambió), si hay un cálculo en curso y los sectores
     api.ObtenerValoresPrecalculados  valores de un cuadro para una o varias unidades (una búsqueda)
   Internos y de prueba:
     api.fnFirmaCuadro             suma de verificación de las filas y términos de un cuadro
     api.fnDesempacarSerie         (Periodo, Valor) de una serie guardada, para pruebas y consultas
     dbo.EmpaquetarSeries          guarda #v del llamador como series en dbo.CuadroValor

   Los valores salen de api.ObtenerValoresCuadroEntidades / api.ObtenerValoresCuadroSector SIN
   cambios: son los mismos que el cálculo en vivo por construcción. Cada valor se guarda con
   CONVERT(…, 3) (17 dígitos, conversión sin pérdida), así que se recupera exacto; el cero se
   escribe "0". Cada serie se guarda comprimida con COMPRESS (gzip): la mitad de los valores
   son ceros y lo que más tarda en una lectura es el envío a la API.

   Requiere fase 0, fase 2, fase 3 · 03 (operaciones en el tiempo) y fase 4 · 01. Idempotente.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- Estos procedimientos escriben y leen la serie comprimida: 01 debe haber convertido la tabla.
IF NOT EXISTS (SELECT 1 FROM sys.columns
               WHERE object_id = OBJECT_ID(N'dbo.CuadroValor') AND name = N'Serie' AND system_type_id = TYPE_ID(N'varbinary'))
    THROW 50042, N'dbo.CuadroValor.Serie no está en el formato comprimido: ejecute antes db/fase4/01_precalculo_tablas.sql.', 1;
GO

-- La firma de un cuadro incluye la operación por término (db/fase3/03, desde el 2026-11-18).
IF COL_LENGTH('dbo.CuadroFilaTermino', 'Operacion') IS NULL
    THROW 50043, N'dbo.CuadroFilaTermino no tiene la columna Operacion: ejecute antes db/fase3/03_operaciones_tiempo.sql.', 1;
GO

/* -------------------------------------------------------------------------------------
   api.fnFirmaCuadro — cambia si cambia cualquier fila o término del cuadro (fórmula,
   escala, operación, variante, sub-vista). Es una suma de verificación: si alguna vez
   hiciera falta forzar el recálculo, usar api.CalcularCuadros @Forzar = 1.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION api.fnFirmaCuadro (@CuadroID varchar(16))
RETURNS int
AS
BEGIN
    DECLARE @f int, @t int;
    SELECT @f = CHECKSUM_AGG(CHECKSUM(f.CuadroFilaID, f.Variante, f.IdSub, f.Calculo, f.Escala, f.OperacionN, f.OperacionD))
    FROM dbo.CuadroFila AS f
    WHERE f.CuadroID = @CuadroID;

    -- La operación por término (db/fase3/03) entra solo si la hay: así la firma de los cuadros que no la
    -- usan no cambia al instalarla y no se recalculan.
    SELECT @t = CHECKSUM_AGG(CASE WHEN t.Operacion IS NULL
                                  THEN CHECKSUM(t.CuadroFilaID, t.Rol, t.Fuente, t.CuentaID, t.IndicadorCodigo, t.Factor)
                                  ELSE CHECKSUM(t.CuadroFilaID, t.Rol, t.Fuente, t.CuentaID, t.IndicadorCodigo, t.Factor, t.Operacion)
                             END)
    FROM dbo.CuadroFilaTermino AS t
    INNER JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = t.CuadroFilaID
    WHERE f.CuadroID = @CuadroID;

    RETURN CHECKSUM(ISNULL(@f, 0), ISNULL(@t, 0));
END
GO

/* -------------------------------------------------------------------------------------
   api.fnDesempacarSerie — una serie guardada como filas (Periodo, Valor); sin los null.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION api.fnDesempacarSerie (@Desde char(7), @Serie varbinary(max))
RETURNS TABLE
AS
RETURN
    SELECT CONVERT(char(7), DATEADD(month, CAST(j.[key] AS int), CAST(@Desde + '-01' AS date)), 126) AS Periodo,
           CONVERT(float, j.[value])                                                           AS Valor
    FROM OPENJSON(CAST(DECOMPRESS(@Serie) AS varchar(max))) AS j
    WHERE j.[type] <> 0;      -- 0 = null: mes sin valor
GO

/* -------------------------------------------------------------------------------------
   dbo.EmpaquetarSeries — guarda #v (Unidad, CuadroFilaID, Periodo, Valor) del llamador en
   dbo.CuadroValor: una fila por (unidad, fila del cuadro) con la serie mes a mes, desde el
   primer mes con dato hasta el último (los meses intermedios sin dato van como null).
   Usa #m (n, Periodo) del llamador: los meses de la ventana numerados.

   Formato: COMPRESS del texto [v1,v2,…]. Cada valor con CONVERT(…, 3) y el cero como "0" (el
   REPLACE deja "-0" para el cero negativo: también exacto). Es el formato que lee el backend
   (SeriePrecalculadaBd) y que desempaca api.fnDesempacarSerie.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.EmpaquetarSeries
    @CargaID  int,
    @CuadroID varchar(16),
    @Filas    int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.CuadroValor (CargaID, CuadroID, Unidad, IdSub, CuadroFilaID, Desde, Serie)
    SELECT @CargaID, @CuadroID, r.Unidad, f.IdSub, r.CuadroFilaID, d.Periodo,
           COMPRESS(REPLACE(('[' + STRING_AGG(CAST(ISNULL(CONVERT(varchar(30), v.Valor, 3), 'null') AS varchar(max)), ',')
                                       WITHIN GROUP (ORDER BY m.n) + ']') COLLATE Latin1_General_BIN2,
                            '0.0000000000000000e+000', '0'))
    FROM (SELECT x.Unidad, x.CuadroFilaID, MIN(mm.n) AS n1, MAX(mm.n) AS n2
          FROM #v AS x
          INNER JOIN #m AS mm ON mm.Periodo = x.Periodo
          GROUP BY x.Unidad, x.CuadroFilaID) AS r
    INNER JOIN #m AS d ON d.n = r.n1
    INNER JOIN #m AS m ON m.n BETWEEN r.n1 AND r.n2
    LEFT JOIN #v AS v ON v.Unidad = r.Unidad AND v.CuadroFilaID = r.CuadroFilaID AND v.Periodo = m.Periodo
    INNER JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = r.CuadroFilaID
    GROUP BY r.Unidad, r.CuadroFilaID, f.IdSub, d.Periodo;

    SET @Filas = @@ROWCOUNT;
END
GO

/* -------------------------------------------------------------------------------------
   api.CalcularCuadros — precalcula todos los cuadros activos que tienen filas con fórmula,
   para la carga actual de B11.

     @IFIIDs  entidades a calcular (la API pasa las de su mapa); NULL = todas las de B11
     @Lote    entidades por llamada al SP de valores
     @Forzar  1 = recalcular todo aunque nada haya cambiado

   - Una sola ejecución a la vez (sp_getapplock). Si ya hay otra, devuelve Estado = OCUPADO.
   - Reutiliza (copia) los cuadros cuya fórmula no cambió si la carga anterior es de la misma
     firma de B11 y de las mismas entidades: editar una fórmula recalcula solo ese cuadro.
   - La carga en uso (la última LISTA) se conserva hasta que la nueva termina; se borra al
     empezar la siguiente ejecución. Así ninguna lectura en curso se queda sin datos.
   - Si B11 cambia mientras calcula, la carga queda en ERROR (habrá que calcular la nueva).
   Devuelve una fila: CargaID, Estado, Mensaje.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE api.CalcularCuadros
    @IFIIDs varchar(max) = NULL,
    @Lote   int          = 40,
    @Forzar bit          = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @r int;
    EXEC @r = sp_getapplock @Resource = N'api.CalcularCuadros', @LockMode = 'Exclusive', @LockOwner = 'Session', @LockTimeout = 0;
    IF @r < 0
    BEGIN
        SELECT CAST(NULL AS int) AS CargaID, 'OCUPADO' AS Estado, N'Ya hay un precálculo en curso.' AS Mensaje;
        RETURN;
    END

    DECLARE @carga int, @prev int, @firma varchar(100), @firmaFin varchar(100), @desde date, @hasta date,
            @firmaUnidades int, @unidades int, @cid varchar(16), @amb varchar(10), @firmaCuadro int,
            @t0 datetime2(3), @filas int, @f int, @reusado bit, @nLote int, @ids varchar(max),
            @sid tinyint, @tipos varchar(100), @segs varchar(100);
    BEGIN TRY
        -- Restos de una ejecución interrumpida: con el candado en la mano, nadie la está corriendo.
        UPDATE dbo.CargaCalculo SET Estado = 'ERROR', Fin = SYSUTCDATETIME(), Mensaje = N'Interrumpida antes de terminar.'
        WHERE Estado = 'EN_CURSO';

        -- Valores que ya nadie lee (cargas anteriores o con error), por tandas para no inflar el log.
        WHILE 1 = 1
        BEGIN
            DELETE TOP (50000) v
            FROM dbo.CuadroValor AS v
            WHERE v.CargaID IN (SELECT CargaID FROM dbo.CargaCalculo WHERE Estado IN ('ANTERIOR', 'ERROR'));
            IF @@ROWCOUNT = 0 BREAK;
        END

        SELECT @firma = Firma,
               @desde = DATEADD(day, DesdeFechaID, '19500101'),
               @hasta = DATEADD(day, HastaFechaID, '19500101')
        FROM api.vVentana;

        -- Meses de la ventana, numerados.
        CREATE TABLE #m (n int NOT NULL PRIMARY KEY, Periodo char(7) NOT NULL UNIQUE);
        WITH n AS (SELECT 0 AS i UNION ALL SELECT i + 1 FROM n WHERE i < DATEDIFF(month, @desde, @hasta))
        INSERT INTO #m (n, Periodo)
        SELECT i, CONVERT(char(7), DATEADD(month, i, @desde), 126) FROM n
        OPTION (MAXRECURSION 2000);

        -- Entidades, en lotes.
        CREATE TABLE #ifi (IFIID int NOT NULL PRIMARY KEY, Lote int NOT NULL DEFAULT (0));
        IF @IFIIDs IS NULL
            INSERT INTO #ifi (IFIID)
            SELECT i.IFIID FROM dbo.Ifi AS i WHERE EXISTS (SELECT 1 FROM dbo.B11 AS b WHERE b.IFIID = i.IFIID);
        ELSE
            INSERT INTO #ifi (IFIID)
            SELECT DISTINCT i.IFIID
            FROM dbo.Ifi AS i
            INNER JOIN (SELECT TRY_CONVERT(int, LTRIM(RTRIM(value))) AS IFIID FROM STRING_SPLIT(@IFIIDs, ',')) AS p ON p.IFIID = i.IFIID;
        UPDATE x SET Lote = r.rn / CASE WHEN @Lote > 0 THEN @Lote ELSE 40 END
        FROM #ifi AS x
        INNER JOIN (SELECT IFIID, ROW_NUMBER() OVER (ORDER BY IFIID) - 1 AS rn FROM #ifi) AS r ON r.IFIID = x.IFIID;
        SELECT @unidades = COUNT(*), @firmaUnidades = CHECKSUM_AGG(CHECKSUM(IFIID)) FROM #ifi;

        -- Carga en uso: candidata a reutilizar si es de la misma firma de B11 y las mismas entidades.
        SELECT TOP (1) @prev = CargaID
        FROM dbo.CargaCalculo
        WHERE Estado = 'LISTA' AND FirmaB11 = @firma AND Unidades = @unidades AND FirmaUnidades = @firmaUnidades
        ORDER BY CargaID DESC;

        INSERT INTO dbo.CargaCalculo (FirmaB11, Estado, Unidades, FirmaUnidades) VALUES (@firma, 'EN_CURSO', @unidades, @firmaUnidades);
        SET @carga = SCOPE_IDENTITY();

        CREATE TABLE #c (CuadroID varchar(16) NOT NULL PRIMARY KEY, Ambito varchar(10) NOT NULL, Firma int NOT NULL, Orden int NOT NULL);
        INSERT INTO #c (CuadroID, Ambito, Firma, Orden)
        SELECT c.CuadroID, c.Ambito, api.fnFirmaCuadro(c.CuadroID), c.Orden
        FROM dbo.Cuadro AS c
        WHERE c.Activo = 1
          AND EXISTS (SELECT 1 FROM dbo.CuadroFila AS f WHERE f.CuadroID = c.CuadroID AND f.Calculo IN ('SUMA', 'RATIO'));

        CREATE TABLE #v  (Unidad int NOT NULL, CuadroFilaID int NOT NULL, Periodo char(7) NOT NULL, Valor float NULL,
                          PRIMARY KEY (Unidad, CuadroFilaID, Periodo));
        CREATE TABLE #ve (IFIID int NOT NULL, CuadroFilaID int NOT NULL, Periodo char(7) NOT NULL, Valor float NULL);
        CREATE TABLE #vs (CuadroFilaID int NOT NULL, Periodo char(7) NOT NULL, Valor float NULL);

        DECLARE cuadros CURSOR LOCAL FAST_FORWARD FOR SELECT CuadroID, Ambito, Firma FROM #c ORDER BY Orden, CuadroID;
        OPEN cuadros;
        FETCH NEXT FROM cuadros INTO @cid, @amb, @firmaCuadro;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @t0 = SYSUTCDATETIME();
            SET @filas = 0;
            SET @reusado = 0;

            IF @Forzar = 0 AND @prev IS NOT NULL
               AND EXISTS (SELECT 1 FROM dbo.CargaCalculoCuadro
                           WHERE CargaID = @prev AND CuadroID = @cid AND FirmaCuadro = @firmaCuadro)
            BEGIN
                INSERT INTO dbo.CuadroValor (CargaID, CuadroID, Unidad, IdSub, CuadroFilaID, Desde, Serie)
                SELECT @carga, CuadroID, Unidad, IdSub, CuadroFilaID, Desde, Serie
                FROM dbo.CuadroValor
                WHERE CargaID = @prev AND CuadroID = @cid;
                SET @filas = @@ROWCOUNT;
                SET @reusado = 1;
            END
            ELSE IF @amb = 'ENTIDAD'
            BEGIN
                SET @nLote = 0;
                WHILE EXISTS (SELECT 1 FROM #ifi WHERE Lote = @nLote)
                BEGIN
                    SET @ids = (SELECT STRING_AGG(CAST(IFIID AS varchar(12)), ',') FROM #ifi WHERE Lote = @nLote);
                    TRUNCATE TABLE #ve;
                    INSERT INTO #ve (IFIID, CuadroFilaID, Periodo, Valor)
                    EXEC api.ObtenerValoresCuadroEntidades @CuadroID = @cid, @IFIIDs = @ids, @IdSub = NULL;
                    TRUNCATE TABLE #v;
                    INSERT INTO #v (Unidad, CuadroFilaID, Periodo, Valor) SELECT IFIID, CuadroFilaID, Periodo, Valor FROM #ve;
                    EXEC dbo.EmpaquetarSeries @CargaID = @carga, @CuadroID = @cid, @Filas = @f OUTPUT;
                    SET @filas += @f;
                    SET @nLote += 1;
                END
            END
            ELSE
            BEGIN
                TRUNCATE TABLE #v;
                DECLARE sectores CURSOR LOCAL FAST_FORWARD FOR
                    SELECT SectorID, TiposEntidad, Segmentos FROM dbo.SectorCalculo ORDER BY SectorID;
                OPEN sectores;
                FETCH NEXT FROM sectores INTO @sid, @tipos, @segs;
                WHILE @@FETCH_STATUS = 0
                BEGIN
                    TRUNCATE TABLE #vs;
                    INSERT INTO #vs (CuadroFilaID, Periodo, Valor)
                    EXEC api.ObtenerValoresCuadroSector @CuadroID = @cid, @TiposEntidad = @tipos, @Segmentos = @segs, @IdSub = NULL;
                    INSERT INTO #v (Unidad, CuadroFilaID, Periodo, Valor) SELECT @sid, CuadroFilaID, Periodo, Valor FROM #vs;
                    FETCH NEXT FROM sectores INTO @sid, @tipos, @segs;
                END
                CLOSE sectores;
                DEALLOCATE sectores;
                EXEC dbo.EmpaquetarSeries @CargaID = @carga, @CuadroID = @cid, @Filas = @filas OUTPUT;
            END

            INSERT INTO dbo.CargaCalculoCuadro (CargaID, CuadroID, FirmaCuadro, Reusado, Unidades, Filas, Ms)
            VALUES (@carga, @cid, @firmaCuadro, @reusado,
                    CASE WHEN @amb = 'ENTIDAD' THEN @unidades ELSE (SELECT COUNT(*) FROM dbo.SectorCalculo) END,
                    @filas, DATEDIFF(millisecond, @t0, SYSUTCDATETIME()));

            FETCH NEXT FROM cuadros INTO @cid, @amb, @firmaCuadro;
        END
        CLOSE cuadros;
        DEALLOCATE cuadros;

        -- Si el ETL cargó datos mientras se calculaba, esta carga ya no corresponde a B11.
        SET @firmaFin = (SELECT Firma FROM api.vVentana);
        IF @firmaFin <> @firma
            THROW 50041, N'B11 cambió durante el cálculo; hay que calcular la carga nueva.', 1;

        BEGIN TRANSACTION;
            UPDATE dbo.CargaCalculo SET Estado = 'ANTERIOR' WHERE Estado = 'LISTA';
            UPDATE dbo.CargaCalculo SET Estado = 'LISTA', Fin = SYSUTCDATETIME() WHERE CargaID = @carga;
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        IF @carga IS NOT NULL
            UPDATE dbo.CargaCalculo SET Estado = 'ERROR', Fin = SYSUTCDATETIME(), Mensaje = LEFT(ERROR_MESSAGE(), 4000)
            WHERE CargaID = @carga;
        EXEC sp_releaseapplock @Resource = N'api.CalcularCuadros', @LockOwner = 'Session';
        THROW;
    END CATCH

    EXEC sp_releaseapplock @Resource = N'api.CalcularCuadros', @LockOwner = 'Session';
    SELECT @carga AS CargaID, 'LISTA' AS Estado, CAST(NULL AS nvarchar(4000)) AS Mensaje;
END
GO

/* -------------------------------------------------------------------------------------
   api.ObtenerEstadoCalculo — lo que la API necesita para decidir, sin calcular nada:
     RS1  CargaLista (última LISTA de @FirmaB11, o NULL), su fin; última ejecución (firma,
          estado, inicio, fin, mensaje) y EnCurso (hay una ejecución con el candado tomado)
     RS2  cuadros vigentes de CargaLista: los que tienen la misma fórmula que hoy
     RS3  sectores precalculados (SectorID, Filtro)
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE api.ObtenerEstadoCalculo
    @FirmaB11 varchar(100)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @lista int = (SELECT MAX(CargaID) FROM dbo.CargaCalculo WHERE Estado = 'LISTA' AND FirmaB11 = @FirmaB11);

    SELECT @lista                                                         AS CargaLista,
           (SELECT Fin FROM dbo.CargaCalculo WHERE CargaID = @lista)      AS FinLista,
           u.CargaID                                                      AS UltimaCarga,
           u.FirmaB11                                                     AS UltimaFirma,
           u.Estado                                                       AS UltimoEstado,
           u.Inicio                                                       AS UltimoInicio,
           u.Fin                                                          AS UltimoFin,
           u.Mensaje                                                      AS UltimoMensaje,
           CAST(CASE WHEN APPLOCK_TEST('public', N'api.CalcularCuadros', 'Exclusive', 'Session') = 0
                     THEN 1 ELSE 0 END AS bit)                            AS EnCurso
    FROM (SELECT 1 AS x) AS uno
    OUTER APPLY (SELECT TOP (1) CargaID, FirmaB11, Estado, Inicio, Fin, Mensaje
                 FROM dbo.CargaCalculo ORDER BY CargaID DESC) AS u;

    SELECT cc.CuadroID
    FROM dbo.CargaCalculoCuadro AS cc
    INNER JOIN dbo.Cuadro AS c ON c.CuadroID = cc.CuadroID AND c.Activo = 1
    WHERE cc.CargaID = @lista
      AND cc.FirmaCuadro = api.fnFirmaCuadro(cc.CuadroID);

    SELECT SectorID, Filtro FROM dbo.SectorCalculo ORDER BY SectorID;
END
GO

/* -------------------------------------------------------------------------------------
   api.ObtenerValoresPrecalculados — series de un cuadro de una carga, para una lista de
   unidades (IFIID o SectorID; NULL = todas) y una sub-vista (NULL = todas). La serie sale
   comprimida, tal como está guardada: la descomprime la API, así viaja 5 veces menos.
   ------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE api.ObtenerValoresPrecalculados
    @CargaID  int,
    @CuadroID varchar(16),
    @Unidades varchar(max) = NULL,
    @IdSub    nvarchar(80) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @Unidades IS NULL
        SELECT v.Unidad, v.IdSub, v.CuadroFilaID, v.Desde, v.Serie
        FROM dbo.CuadroValor AS v
        WHERE v.CargaID = @CargaID AND v.CuadroID = @CuadroID
          AND (@IdSub IS NULL OR v.IdSub = @IdSub);
    ELSE
        SELECT v.Unidad, v.IdSub, v.CuadroFilaID, v.Desde, v.Serie
        FROM (SELECT DISTINCT TRY_CONVERT(int, LTRIM(RTRIM(value))) AS Unidad FROM STRING_SPLIT(@Unidades, ',')) AS u
        INNER JOIN dbo.CuadroValor AS v ON v.CargaID = @CargaID AND v.CuadroID = @CuadroID AND v.Unidad = u.Unidad
        WHERE (@IdSub IS NULL OR v.IdSub = @IdSub);
END
GO

PRINT N'02_precalculo_procedimientos: OK';
GO
