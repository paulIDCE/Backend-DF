/* =====================================================================================
   ETL RStudio · Fase 2 · 35 — Indicadores de base_sis: inventario de las columnas calculadas

   base_sis.rds trae, además de las cuentas @<código> (ETL 3, 30_basesis_tmp.sql), unas 2.400
   columnas calculadas por el pipeline en R: indicadores (SOLVENCIA, pasipat…), columnas @ que no
   son cuentas (@1499_acum, @149905_nuevo…) y datos de la entidad. Antes de decidir cuáles pasan a
   IndicadorFin/IndicadorData, el inventario las clasifica sin tocar ninguna tabla de la API.

   dbo.TmpBaseSisInventario: una fila por columna del .rds con su perfil en el período cargado
   (la escribe tools/etl/r/inventario_baseSisIndicadores.R).

   dbo.sp_baseSisIndicadores, opciones:
     'T'   vacía TmpBaseSisInventario.
     'I'   clasifica cada columna contra el catálogo y la devuelve; deja en ObservacionesCargaTmp
           una fila INVENTARIO_INDICADORES (INFO) por categoría. Requiere @i_loteCarga.
             A_DESCARTAR  texto, vacía o constante (salvo que la use un cuadro con Calculo JSON).
             B_EN_BD      ya está en IndicadorFin, o todas las filas de cuadro que la usan las
                          calcula la BD (SUMA o RATIO).
             C_CARGAR     la usa alguna fila de un cuadro activo con Calculo = 'JSON': cargarla
                          permite pasar esa fila a Fuente = 'INDICADOR'.
             D_PENDIENTE  numérica con datos que ningún cuadro usa: decisión de negocio.
           El cruce es por nombre: la columna del .rds es el Codigo publicado de CuadroFila (o el
           IndicadorCodigo de un término) y el Codigo de IndicadorFin.
   La etapa A de los indicadores aprobados (TmpBaseSisIndicadores, 'V', 'R') y la opción 'M' se
   agregan después de la decisión.

   WITH EXECUTE AS OWNER: el rol etl_carga no lee el catálogo (Cuadro, CuadroFila, IndicadorFin);
   el procedimiento sí, por el encadenamiento de propiedad.

   Idempotente. Requiere 00_registro_carga.sql y 01_seguridad_etl.sql.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.ObservacionesCargaTmp') IS NULL OR DATABASE_PRINCIPAL_ID(N'etl_carga') IS NULL
    THROW 50100, N'Falta la fase 0: ejecutar 00_registro_carga.sql y 01_seguridad_etl.sql.', 1;
GO

/* ---------- 1. Tabla ---------- */
IF OBJECT_ID(N'dbo.TmpBaseSisInventario') IS NULL
BEGIN
    CREATE TABLE dbo.TmpBaseSisInventario (
        Columna            nvarchar(128)  NOT NULL,
        Posicion           int            NOT NULL,   -- orden en el .rds
        TipoR              varchar(20)    NOT NULL,   -- numeric, integer, character, logical…
        EsArroba           bit            NOT NULL,   -- empieza con @ (no es una cuenta contable)
        Filas              int            NOT NULL,   -- filas del .rds en el período
        NoNulos            int            NOT NULL,
        NoFinitos          int            NOT NULL,   -- Inf, -Inf o NaN (cocientes por cero en R)
        Distintos          int            NOT NULL,   -- valores distintos entre los no nulos
        Ceros              int            NOT NULL,
        Minimo             float          NULL,
        Maximo             float          NULL,
        Promedio           float          NULL,
        MesesConDato       int            NOT NULL,
        EntidadesUltimoMes int            NOT NULL,   -- entidades con valor en el último mes
        TiposEntidad       nvarchar(200)  NULL,       -- Tipoentidad con algún valor (BP, COOP…)
        DesdeFechaID       int            NULL,
        HastaFechaID       int            NULL,
        CONSTRAINT PK_TmpBaseSisInventario PRIMARY KEY CLUSTERED (Columna)
    );
    PRINT N'Creada dbo.TmpBaseSisInventario';
END
GO

/* ---------- 2. Procedimiento ---------- */
CREATE OR ALTER PROCEDURE dbo.sp_baseSisIndicadores
    @i_opcion    varchar(5),
    @i_loteCarga uniqueidentifier = NULL,
    @i_fechaid   int              = NULL,
    @i_archivoOrigen nvarchar(260) = NULL,
    @i_fechaArchivo  datetime2(0)  = NULL,
    @i_hashArchivo   varchar(64)   = NULL
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @proceso varchar(30) = 'BASESIS_INDICADORES',
            @usuario sysname     = ORIGINAL_LOGIN(),
            @msg     nvarchar(2048);

    BEGIN TRY
        /* ---------- T: vaciar ---------- */
        IF @i_opcion = 'T'
        BEGIN
            TRUNCATE TABLE dbo.TmpBaseSisInventario;
            RETURN;
        END

        /* ---------- I: inventario ---------- */
        IF @i_opcion = 'I'
        BEGIN
            IF @i_loteCarga IS NULL
                THROW 50110, N'sp_baseSisIndicadores I: falta @i_loteCarga.', 1;
            IF OBJECT_ID(N'dbo.CuadroFila') IS NULL OR OBJECT_ID(N'dbo.IndicadorFin') IS NULL
                THROW 50119, N'sp_baseSisIndicadores I: faltan dbo.CuadroFila o dbo.IndicadorFin (fase 2 del repositorio).', 1;

            SELECT DISTINCT f.Codigo, f.CuadroID, f.Calculo
            INTO #uso
            FROM dbo.CuadroFila AS f
            JOIN dbo.Cuadro AS c ON c.CuadroID = f.CuadroID AND c.Activo = 1
            WHERE f.Codigo IS NOT NULL
            UNION
            SELECT DISTINCT t.IndicadorCodigo, f.CuadroID, 'TERMINO'
            FROM dbo.CuadroFilaTermino AS t
            JOIN dbo.CuadroFila AS f ON f.CuadroFilaID = t.CuadroFilaID
            JOIN dbo.Cuadro AS c ON c.CuadroID = f.CuadroID AND c.Activo = 1
            WHERE t.Fuente = 'INDICADOR' AND t.IndicadorCodigo IS NOT NULL;

            SELECT i.Columna,
                   SUM(CASE WHEN u.Calculo = 'JSON' THEN 1 ELSE 0 END)                       AS CuadrosJson,
                   SUM(CASE WHEN u.Calculo IN ('SUMA', 'RATIO', 'TERMINO') THEN 1 ELSE 0 END) AS CuadrosBd,
                   LEFT(STRING_AGG(CAST(CONCAT(u.CuadroID, N':', u.Calculo) AS nvarchar(max)), N', ')
                        WITHIN GROUP (ORDER BY u.CuadroID), 1000)                           AS Cuadros
            INTO #cruce
            FROM dbo.TmpBaseSisInventario AS i
            JOIN #uso AS u ON u.Codigo = i.Columna
            GROUP BY i.Columna;

            SELECT i.*, ISNULL(x.CuadrosJson, 0) AS CuadrosJson, ISNULL(x.CuadrosBd, 0) AS CuadrosBd, x.Cuadros,
                   CASE WHEN EXISTS (SELECT 1 FROM dbo.IndicadorFin AS f WHERE f.Codigo = i.Columna) THEN 1 ELSE 0 END AS EnIndicadorFin,
                   k.Categoria, k.Motivo
            INTO #r
            FROM dbo.TmpBaseSisInventario AS i
            LEFT JOIN #cruce AS x ON x.Columna = i.Columna
            CROSS APPLY (SELECT CASE WHEN i.TipoR NOT IN ('numeric', 'integer', 'double') THEN 'TEXTO'
                                     WHEN i.NoNulos = 0 THEN 'VACIA'
                                     WHEN i.Distintos <= 1 THEN 'CONSTANTE' END AS Descarte) AS d
            CROSS APPLY (SELECT CASE
                    WHEN d.Descarte IN ('TEXTO', 'VACIA') OR (d.Descarte = 'CONSTANTE' AND ISNULL(x.CuadrosJson, 0) = 0)
                        THEN 'A_DESCARTAR'
                    WHEN EXISTS (SELECT 1 FROM dbo.IndicadorFin AS f WHERE f.Codigo = i.Columna) THEN 'B_EN_BD'
                    WHEN ISNULL(x.CuadrosJson, 0) > 0 THEN 'C_CARGAR'
                    WHEN ISNULL(x.CuadrosBd, 0) > 0 THEN 'B_EN_BD'
                    ELSE 'D_PENDIENTE' END AS Categoria,
                CASE
                    WHEN d.Descarte = 'TEXTO' THEN N'No es numérica'
                    WHEN d.Descarte = 'VACIA' THEN N'Sin valores en el período'
                    WHEN d.Descarte = 'CONSTANTE' AND ISNULL(x.CuadrosJson, 0) = 0 THEN N'Un solo valor en el período'
                    WHEN EXISTS (SELECT 1 FROM dbo.IndicadorFin AS f WHERE f.Codigo = i.Columna) THEN
                        CASE WHEN ISNULL(x.CuadrosJson, 0) > 0 THEN N'Ya existe en IndicadorFin; sus filas JSON pueden pasar a INDICADOR'
                             ELSE N'Ya existe en IndicadorFin' END
                    WHEN ISNULL(x.CuadrosJson, 0) > 0 THEN
                        CASE WHEN d.Descarte = 'CONSTANTE' THEN N'Cuadro con Calculo JSON (constante en el período)'
                             ELSE N'Cuadro con Calculo JSON' END
                    WHEN ISNULL(x.CuadrosBd, 0) > 0 THEN N'Los cuadros que la usan ya la calculan en la BD'
                    ELSE N'Ningún cuadro activo la usa' END AS Motivo) AS k;

            INSERT INTO dbo.ObservacionesCargaTmp
                (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, Origen, Tipo, Severidad, Clave, Detalle, Filas, Accion, Usuario)
            SELECT @i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, 'SQL', 'INVENTARIO_INDICADORES', 'INFO',
                   CONCAT(N'Categoria=', Categoria),
                   LEFT(CONCAT(COUNT(*), N' columnas. Ejemplos: ',
                               STRING_AGG(CAST(CASE WHEN rn <= 15 THEN Columna END AS nvarchar(max)), N', ')), 1000),
                   COUNT(*),
                   CASE Categoria WHEN 'C_CARGAR' THEN N'Cargar en IndicadorFin/IndicadorData y pasar la fila a INDICADOR'
                                  WHEN 'D_PENDIENTE' THEN N'Decisión de negocio: cargar o descartar'
                                  WHEN 'B_EN_BD' THEN N'No hace falta cargarla'
                                  ELSE N'Se descarta' END,
                   @usuario
            FROM (SELECT Categoria, Columna, ROW_NUMBER() OVER (PARTITION BY Categoria ORDER BY Posicion) AS rn FROM #r) AS c
            GROUP BY Categoria;

            SELECT Categoria, Motivo, Columna, Posicion, TipoR, EsArroba, Filas, NoNulos, NoFinitos, Distintos, Ceros,
                   Minimo, Maximo, Promedio, MesesConDato, EntidadesUltimoMes, TiposEntidad,
                   EnIndicadorFin, CuadrosJson, CuadrosBd, Cuadros, DesdeFechaID, HastaFechaID
            FROM #r
            ORDER BY Categoria, Posicion;
            RETURN;
        END

        SET @msg = CONCAT(N'sp_baseSisIndicadores: opción no válida ''', @i_opcion, N''' (T, I).');
        THROW 50111, @msg, 1;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF @i_loteCarga IS NOT NULL
            INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen, Tipo, Severidad, Detalle, Accion, Usuario)
            VALUES (@i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, @i_fechaid, 'SQL', 'ERROR_VALIDACION', 'ERROR',
                    LEFT(CONCAT(N'sp_baseSisIndicadores ', @i_opcion, N': ', ERROR_MESSAGE(), N' (línea ', ERROR_LINE(), N')'), 1000),
                    N'Inventario detenido; corregir y repetir', @usuario);
        THROW;
    END CATCH
END
GO
PRINT N'Creado o actualizado dbo.sp_baseSisIndicadores';
GO

/* ---------- 3. Permisos del rol del ETL ---------- */
GRANT SELECT, INSERT ON dbo.TmpBaseSisInventario TO etl_carga;
GRANT EXECUTE        ON dbo.sp_baseSisIndicadores TO etl_carga;
GO

PRINT N'==> 35_basesis_indicadores_tmp: OK';
GO
