/* =====================================================================================
   ETL RStudio · Fase 2 · 30 — base_sis (cuentas) a Tmp: dbo.TmpBaseSis, dbo.TmpBaseSisEntidad
   y dbo.sp_baseSis

   base_sis.rds viene ancho: una fila por entidad y mes con unas 2.000 cuentas @<código>. R lo pasa
   a largo: TmpBaseSis (FechaID, RUC, cuenta, Saldo; los ceros se guardan, los NA no) y los datos
   de la entidad a TmpBaseSisEntidad (una fila por entidad y mes; Tamaño se llama Tamano).
   Las columnas @ con código no numérico no llegan aquí (van con los indicadores).

   dbo.sp_baseSis, opciones de la etapa A (la etapa B agregará 'C' y 'M' hacia Ifi y B11):
     'T'   vacía TmpBaseSis y TmpBaseSisEntidad.
     'V'   valida y escribe en ObservacionesCargaTmp (Origen 'SQL'); requiere @i_loteCarga.
           Compara contra B11 los meses que ya existen (COMPARACION_B11 por mes, DIFERENCIA_B11 por
           entidad, CUENTA_SIN_B11 por cuenta) y marca MES_NUEVO los que no.
           Devuelve el resumen por severidad y tipo.
     'BD'  filas con la clave (FechaID, RUC, cuenta) repetida, para revisarlas.
     'R'   cuadre por mes: filas, entidades y suma de Saldo.
   @i_fechaid limita 'V', 'BD' y 'R' a un mes (NULL = todos). @i_archivoOrigen, @i_fechaArchivo y
   @i_hashArchivo identifican el .rds en las observaciones que escribe el procedimiento.

   WITH EXECUTE AS OWNER porque TRUNCATE no se cubre con el encadenamiento de propiedad; el
   usuario real se registra con ORIGINAL_LOGIN(). Lee B11, Ifi y Cuenta (el rol no tiene permisos
   sobre ellas: los obtiene por el procedimiento).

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

/* ---------- 1. Tablas ---------- */
IF OBJECT_ID(N'dbo.TmpBaseSis') IS NULL
BEGIN
    CREATE TABLE dbo.TmpBaseSis (
        FechaID int            NULL,
        RUC     varchar(20)    NULL,
        cuenta  varchar(12)    NULL,
        Saldo   decimal(19, 4) NULL
    ) WITH (DATA_COMPRESSION = PAGE);
    PRINT N'Creada dbo.TmpBaseSis';
END
GO

IF OBJECT_ID(N'dbo.TmpBaseSisEntidad') IS NULL
BEGIN
    CREATE TABLE dbo.TmpBaseSisEntidad (
        fecha            date          NULL,
        FechaID          int           NULL,
        RUC              varchar(20)   NULL,
        Tipo_entidad     int           NULL,
        Tipoentidad      nvarchar(10)  NULL,
        cod_tipo_entidad int           NULL,
        segmento         nvarchar(10)  NULL,
        cod_entidad      varchar(20)   NULL,
        cod_ifi          varchar(20)   NULL,
        Estado           nvarchar(20)  NULL,
        Nom_Efi          nvarchar(200) NULL,
        DPA_PR           nvarchar(60)  NULL,
        Tamano           nvarchar(60)  NULL,
        cod_tamano       int           NULL,
        IFI              nvarchar(200) NULL,
        MatchP           int           NULL
    ) WITH (DATA_COMPRESSION = PAGE);
    PRINT N'Creada dbo.TmpBaseSisEntidad';
END
GO

/* ---------- 2. Procedimiento ---------- */
CREATE OR ALTER PROCEDURE dbo.sp_baseSis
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

    DECLARE @proceso varchar(30) = 'BASESIS',
            @usuario sysname     = ORIGINAL_LOGIN(),
            @msg     nvarchar(2048);

    BEGIN TRY
        /* ---------- T: vaciar ---------- */
        IF @i_opcion = 'T'
        BEGIN
            TRUNCATE TABLE dbo.TmpBaseSis;
            TRUNCATE TABLE dbo.TmpBaseSisEntidad;
            RETURN;
        END

        /* ---------- BD: claves repetidas ---------- */
        IF @i_opcion = 'BD'
        BEGIN
            WITH t AS (
                SELECT *, COUNT(*) OVER (PARTITION BY FechaID, RUC, cuenta) AS Repeticiones
                FROM dbo.TmpBaseSis
                WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            )
            SELECT * FROM t WHERE Repeticiones > 1
            ORDER BY FechaID, RUC, cuenta;
            RETURN;
        END

        /* ---------- R: cuadre por mes ---------- */
        IF @i_opcion = 'R'
        BEGIN
            SELECT FechaID, COUNT(*) AS Filas, COUNT(DISTINCT RUC) AS Entidades, SUM(Saldo) AS Saldo
            FROM dbo.TmpBaseSis
            WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            GROUP BY FechaID
            ORDER BY FechaID;
            RETURN;
        END

        /* ---------- V: validar ---------- */
        IF @i_opcion = 'V'
        BEGIN
            IF @i_loteCarga IS NULL
                THROW 50110, N'sp_baseSis V: falta @i_loteCarga.', 1;

            DECLARE @obs TABLE (
                FechaID int NULL, Tipo varchar(40) NOT NULL, Severidad varchar(10) NOT NULL,
                Clave nvarchar(400) NULL, Detalle nvarchar(1000) NULL, Filas int NULL,
                ValorControl decimal(38, 4) NULL, Accion nvarchar(400) NULL);

            SELECT FechaID, RUC, cuenta, Saldo INTO #s FROM dbo.TmpBaseSis WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid;
            SELECT * INTO #e FROM dbo.TmpBaseSisEntidad WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid;

            -- Campos obligatorios vacíos: ese mes no puede pasar a la etapa B.
            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CAMPO_VACIO', 'ERROR', N'Cuentas sin mes, RUC, código o saldo', COUNT(*), SUM(Saldo),
                   N'Corregir el .rds y repetir la carga'
            FROM #s
            WHERE FechaID IS NULL OR NULLIF(LTRIM(RUC), '') IS NULL OR NULLIF(LTRIM(cuenta), '') IS NULL OR Saldo IS NULL
            GROUP BY FechaID
            UNION ALL
            SELECT FechaID, 'CAMPO_VACIO', 'ERROR', N'Entidades sin mes, RUC o tipo de entidad', COUNT(*), NULL,
                   N'Corregir el .rds y repetir la carga'
            FROM #e
            WHERE FechaID IS NULL OR NULLIF(LTRIM(RUC), '') IS NULL OR NULLIF(LTRIM(Tipoentidad), '') IS NULL
            GROUP BY FechaID;

            -- En B11 la clave es (mes, entidad, cuenta): un repetido no se puede sumar sin saber por qué.
            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CLAVE_DUPLICADA', 'ERROR', CONCAT(N'RUC=', RUC),
                   CONCAT(N'Cuentas repetidas de la entidad en el mes: ', COUNT(DISTINCT cuenta)), COUNT(*), SUM(Saldo),
                   N'Revisar el RUC en el .rds (dos entidades con el mismo RUC)'
            FROM (SELECT FechaID, RUC, cuenta, Saldo, COUNT(*) OVER (PARTITION BY FechaID, RUC, cuenta) AS n FROM #s) AS x
            WHERE n > 1
            GROUP BY FechaID, RUC;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, Accion)
            SELECT COALESCE(s.FechaID, e.FechaID), 'ENTIDAD_SIN_DATOS', 'ERROR', CONCAT(N'RUC=', COALESCE(s.RUC, e.RUC)),
                   CASE WHEN e.RUC IS NULL THEN N'Tiene cuentas en TmpBaseSis pero no fila en TmpBaseSisEntidad'
                        ELSE N'Tiene fila en TmpBaseSisEntidad pero ninguna cuenta en TmpBaseSis' END,
                   s.Filas, N'Repetir la carga'
            FROM (SELECT FechaID, RUC, COUNT(*) AS Filas FROM #s GROUP BY FechaID, RUC) AS s
            FULL JOIN (SELECT DISTINCT FechaID, RUC FROM #e) AS e ON e.FechaID = s.FechaID AND e.RUC = s.RUC
            WHERE s.RUC IS NULL OR e.RUC IS NULL;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, Accion)
            SELECT 'RUC_SIN_IFI', 'AVISO', CONCAT(N'RUC=', e.RUC),
                   CONCAT(MIN(e.Nom_Efi), N' (', MIN(e.Tipoentidad), N', ', MIN(e.Tamano), N'), meses ', COUNT(DISTINCT e.FechaID)),
                   COUNT(*), N'Etapa B: insertar en Ifi (decisión pendiente)'
            FROM #e AS e
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Ifi AS i WHERE i.RUC = e.RUC)
            GROUP BY e.RUC;

            -- Válidos: S1-S5 en cooperativas; en el resto, el mismo tipo de entidad (BP, MU).
            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, Accion)
            SELECT 'SEGMENTO_INVALIDO', 'AVISO', CONCAT(N'segmento=', ISNULL(segmento, N'NULL'), N'; tipo=', Tipoentidad),
                   LEFT(CONCAT(COUNT(DISTINCT RUC), N' entidades, p. ej. ', MIN(Nom_Efi), N'; Tamaño: ', MIN(Tamano),
                               CASE WHEN MIN(Tamano) <> MAX(Tamano) THEN CONCAT(N' a ', MAX(Tamano)) END), 1000),
                   COUNT(*), N'Etapa B: tomar el segmento de Tamaño o el último válido (decisión pendiente)'
            FROM #e
            WHERE NOT ((Tipoentidad = N'Coop' AND segmento LIKE N'S[1-5]') OR (Tipoentidad <> N'Coop' AND segmento = Tipoentidad))
            GROUP BY segmento, Tipoentidad;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CUENTA_NUEVA', CASE WHEN MAX(ABS(s.Saldo)) > 0 THEN 'AVISO' ELSE 'INFO' END, CONCAT(N'cuenta=', s.cuenta),
                   CONCAT(N'Cuenta que no está en dbo.Cuenta', CASE WHEN MAX(ABS(s.Saldo)) > 0 THEN N'; tiene saldos' ELSE N'; todo en cero' END),
                   COUNT(*), SUM(s.Saldo), N'Etapa B: agregar a Cuenta o no cargarla'
            FROM #s AS s
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Cuenta AS c WHERE c.CuentaID = TRY_CONVERT(int, s.cuenta))
            GROUP BY s.cuenta;

            -- Sobre toda la Tmp (no solo @i_fechaid), para comparar con el mes anterior.
            WITH n AS (
                SELECT FechaID, Tipoentidad, COUNT(DISTINCT RUC) AS Entidades, COUNT(*) AS Filas
                FROM dbo.TmpBaseSisEntidad GROUP BY FechaID, Tipoentidad
            ), g AS (
                SELECT m.FechaID, s.Tipoentidad, ISNULL(n.Entidades, 0) AS Entidades, ISNULL(n.Filas, 0) AS Filas,
                       LAG(ISNULL(n.Entidades, 0)) OVER (PARTITION BY s.Tipoentidad ORDER BY m.FechaID) AS Anterior
                FROM (SELECT DISTINCT FechaID FROM dbo.TmpBaseSisEntidad) AS m
                CROSS JOIN (SELECT DISTINCT Tipoentidad FROM dbo.TmpBaseSisEntidad) AS s
                LEFT JOIN n ON n.FechaID = m.FechaID AND n.Tipoentidad = s.Tipoentidad
            )
            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, Accion)
            SELECT FechaID, 'MES_INCOMPLETO', CASE WHEN Entidades = 0 THEN 'ERROR' ELSE 'AVISO' END,
                   CONCAT(N'Tipoentidad=', Tipoentidad),
                   CONCAT(N'Entidades en el mes: ', Entidades, N'; en el mes anterior: ', Anterior), Filas,
                   CASE WHEN Entidades = 0 THEN N'Mes no apto para la etapa B (el MERGE borraría ese tipo de entidad): pedir el .rds completo'
                        ELSE N'Revisar si faltan entidades en el .rds' END
            FROM g
            WHERE Anterior > 0 AND (Entidades = 0 OR (Anterior >= 10 AND Entidades < 0.8 * Anterior))
              AND (@i_fechaid IS NULL OR FechaID = @i_fechaid);

            /* ---------- Comparación contra B11 ---------- */
            DECLARE @meses TABLE (FechaID int PRIMARY KEY, EnB11 bit NOT NULL);
            INSERT INTO @meses (FechaID, EnB11)
            SELECT m.FechaID, CASE WHEN EXISTS (SELECT 1 FROM dbo.B11 AS b WHERE b.FechaID = m.FechaID) THEN 1 ELSE 0 END
            FROM (SELECT DISTINCT FechaID FROM #s WHERE FechaID IS NOT NULL) AS m;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT s.FechaID, 'MES_NUEVO', 'INFO', CONCAT(N'Mes que no está en B11: ', COUNT(DISTINCT s.RUC), N' entidades'),
                   COUNT(*), SUM(s.Saldo), N'La etapa B lo agregará a B11'
            FROM #s AS s JOIN @meses AS m ON m.FechaID = s.FechaID AND m.EnB11 = 0
            GROUP BY s.FechaID;

            SELECT b.FechaID, CAST(i.RUC AS varchar(20)) AS RUC, b.CuentaID, CAST(b.Saldo AS decimal(19, 4)) AS Saldo
            INTO #b
            FROM dbo.B11 AS b
            JOIN dbo.Ifi AS i ON i.IFIID = b.IFIID
            WHERE b.FechaID IN (SELECT FechaID FROM @meses WHERE EnB11 = 1);
            CREATE CLUSTERED INDEX IX_b ON #b (FechaID, RUC, CuentaID);

            -- Solo las cuentas que B11 guarda ese mes: las demás se informan aparte (CUENTA_SIN_B11).
            SELECT s.FechaID, s.RUC, TRY_CONVERT(int, s.cuenta) AS CuentaID, s.Saldo
            INTO #t
            FROM #s AS s
            WHERE s.FechaID IN (SELECT FechaID FROM @meses WHERE EnB11 = 1)
              AND EXISTS (SELECT 1 FROM #b AS b WHERE b.FechaID = s.FechaID AND b.CuentaID = TRY_CONVERT(int, s.cuenta));
            CREATE CLUSTERED INDEX IX_t ON #t (FechaID, RUC, CuentaID);

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CUENTA_SIN_B11', CASE WHEN MAX(ABS(s.Saldo)) > 0 THEN 'AVISO' ELSE 'INFO' END, CONCAT(N'cuenta=', s.cuenta),
                   CONCAT(N'Cuenta de dbo.Cuenta que B11 no guarda en ', COUNT(DISTINCT s.FechaID), N' de los meses comparados',
                          CASE WHEN MAX(ABS(s.Saldo)) > 0 THEN N'; tiene saldos' ELSE N'; todo en cero' END),
                   COUNT(*), SUM(s.Saldo), N'Etapa B: decidir si se agrega a B11'
            FROM #s AS s
            WHERE s.FechaID IN (SELECT FechaID FROM @meses WHERE EnB11 = 1)
              AND EXISTS (SELECT 1 FROM dbo.Cuenta AS c WHERE c.CuentaID = TRY_CONVERT(int, s.cuenta))
              AND NOT EXISTS (SELECT 1 FROM #b AS b WHERE b.FechaID = s.FechaID AND b.CuentaID = TRY_CONVERT(int, s.cuenta))
            GROUP BY s.cuenta;

            SELECT COALESCE(t.FechaID, b.FechaID) AS FechaID, COALESCE(t.RUC, b.RUC) AS RUC,
                   SUM(CASE WHEN t.RUC IS NOT NULL AND b.RUC IS NOT NULL THEN 1 ELSE 0 END) AS Comparadas,
                   SUM(CASE WHEN t.RUC IS NOT NULL AND b.RUC IS NOT NULL AND ABS(t.Saldo - b.Saldo) > 0.01 THEN 1 ELSE 0 END) AS Distintas,
                   SUM(CASE WHEN b.RUC IS NULL AND t.Saldo <> 0 THEN 1 ELSE 0 END) AS SoloRds,
                   SUM(CASE WHEN t.RUC IS NULL AND b.Saldo <> 0 THEN 1 ELSE 0 END) AS SoloB11,
                   SUM(CASE WHEN ABS(ISNULL(t.Saldo, 0) - ISNULL(b.Saldo, 0)) > 0.01 THEN ABS(ISNULL(t.Saldo, 0) - ISNULL(b.Saldo, 0)) ELSE 0 END) AS SumaDif,
                   MAX(CASE WHEN t.RUC IS NOT NULL THEN 1 ELSE 0 END) AS EnRds,
                   MAX(CASE WHEN b.RUC IS NOT NULL THEN 1 ELSE 0 END) AS EnB11
            INTO #c
            FROM #t AS t
            FULL JOIN #b AS b ON b.FechaID = t.FechaID AND b.RUC = t.RUC AND b.CuentaID = t.CuentaID
            GROUP BY COALESCE(t.FechaID, b.FechaID), COALESCE(t.RUC, b.RUC);

            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'COMPARACION_B11', 'INFO',
                   CONCAT(N'Entidades: ', SUM(EnRds * EnB11), N' en ambos, ', SUM(EnRds) - SUM(EnRds * EnB11), N' solo en el .rds, ',
                          SUM(EnB11) - SUM(EnRds * EnB11), N' solo en B11; ', SUM(CASE WHEN Distintas + SoloRds + SoloB11 > 0 THEN 1 ELSE 0 END),
                          N' con diferencias. Cuentas comparadas ', SUM(Comparadas), N', distintas ', SUM(Distintas),
                          N'. ValorControl = suma de |diferencia|'),
                   SUM(Comparadas), SUM(SumaDif), N'Revisar DIFERENCIA_B11 antes de la etapa B (el MERGE reemplaza B11 con el .rds)'
            FROM #c
            GROUP BY FechaID;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT c.FechaID, 'DIFERENCIA_B11', 'AVISO', CONCAT(N'RUC=', c.RUC),
                   LEFT(CONCAT(COALESCE(e.Nom_Efi, i.Nombre), N': ',
                        CASE WHEN c.EnRds = 0 THEN CONCAT(N'está en B11 pero no en el .rds (', c.SoloB11, N' cuentas con saldo)')
                             WHEN c.EnB11 = 0 THEN CONCAT(N'está en el .rds pero no en B11 (', c.SoloRds, N' cuentas con saldo)')
                             ELSE CONCAT(N'cuentas con saldo distinto ', c.Distintas, N'; solo en el .rds ', c.SoloRds,
                                         N'; solo en B11 ', c.SoloB11) END), 1000),
                   c.Distintas + c.SoloRds + c.SoloB11, c.SumaDif,
                   CASE WHEN c.EnRds = 0 THEN N'Etapa B: la entidad se conserva en B11 tal como está'
                        ELSE N'Etapa B: el MERGE deja los valores del .rds' END
            FROM #c AS c
            LEFT JOIN (SELECT FechaID, RUC, MIN(Nom_Efi) AS Nom_Efi FROM #e GROUP BY FechaID, RUC) AS e
                   ON e.FechaID = c.FechaID AND e.RUC = c.RUC
            LEFT JOIN dbo.Ifi AS i ON i.RUC = c.RUC
            WHERE c.Distintas + c.SoloRds + c.SoloB11 > 0;

            INSERT INTO dbo.ObservacionesCargaTmp
                (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion, Usuario)
            SELECT @i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, FechaID, 'SQL', Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion, @usuario
            FROM @obs;

            SELECT Severidad, Tipo, COUNT(*) AS Observaciones, SUM(Filas) AS Filas
            FROM @obs
            GROUP BY Severidad, Tipo
            ORDER BY CASE Severidad WHEN 'ERROR' THEN 1 WHEN 'AVISO' THEN 2 ELSE 3 END, Tipo;
            RETURN;
        END

        SET @msg = CONCAT(N'sp_baseSis: opción no válida ''', @i_opcion, N''' (T, V, BD, R).');
        THROW 50111, @msg, 1;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF @i_loteCarga IS NOT NULL
            INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen, Tipo, Severidad, Detalle, Accion, Usuario)
            VALUES (@i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, @i_fechaid, 'SQL', 'ERROR_VALIDACION', 'ERROR',
                    LEFT(CONCAT(N'sp_baseSis ', @i_opcion, N': ', ERROR_MESSAGE(), N' (línea ', ERROR_LINE(), N')'), 1000),
                    N'Carga detenida; corregir y repetir', @usuario);
        THROW;
    END CATCH
END
GO
PRINT N'Creado o actualizado dbo.sp_baseSis';
GO

/* ---------- 3. Permisos del rol del ETL ---------- */
GRANT SELECT, INSERT ON dbo.TmpBaseSis        TO etl_carga;
GRANT SELECT, INSERT ON dbo.TmpBaseSisEntidad TO etl_carga;
GRANT EXECUTE        ON dbo.sp_baseSis        TO etl_carga;
GO

PRINT N'==> 30_basesis_tmp: OK';
GO
