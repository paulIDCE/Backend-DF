/* =====================================================================================
   ETL RStudio · Fase 2 · 20 — Captaciones a Tmp: dbo.TmpCaptaciones y dbo.sp_captaciones

   TmpCaptaciones tiene la forma de captaciones.rds, en largo como viene, sin `fec`, `mes` ni
   `year` (repiten Periodo). `fecha` es el Periodo (día 1 del mes) y `FechaID` lo calcula R igual
   que dbo.fn_fechaid(EOMONTH(fecha)). La columna Tamaño del .rds se llama Tamano. Cuentas y
   Clientes son enteros (R los redondea y avisa si traen decimales).

   dbo.sp_captaciones, opciones de la etapa A (la etapa B agregará 'M'):
     'T'   vacía TmpCaptaciones.
     'V'   valida y escribe en ObservacionesCargaTmp (Origen 'SQL'); requiere @i_loteCarga.
           Devuelve el resumen por severidad y tipo. MES_INCOMPLETO es ERROR cuando un sector que
           estaba el mes anterior no trae ninguna entidad (el MERGE de la etapa B lo borraría).
     'BD'  filas con la clave (FechaID, cod_cant, RUC, tipo_deposito) repetida, para revisarlas.
     'R'   cuadre por mes: filas y sumas de Saldo, Cuentas y Clientes.
   Etapa B (fase 3):
     'C'   llena Provincia, Canton y TipoDeposito con lo que falta, desde toda la Tmp y aplicando
           CorreccionGeografica (dbo.sp_catalogosEtl, en 40_catalogos_definitivas.sql). Deja una
           fila por catálogo en BitacoraCargaData.
   @i_fechaid limita 'V', 'BD' y 'R' a un mes (NULL = todos). @i_archivoOrigen, @i_fechaArchivo y
   @i_hashArchivo identifican el .rds en las observaciones que escribe el procedimiento.

   WITH EXECUTE AS OWNER porque TRUNCATE no se cubre con el encadenamiento de propiedad; el
   usuario real se registra con ORIGINAL_LOGIN().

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
IF OBJECT_ID(N'dbo.TmpCaptaciones') IS NULL
BEGIN
    CREATE TABLE dbo.TmpCaptaciones (
        fecha             date           NULL,
        FechaID           int            NULL,
        cod_prov          varchar(10)    NULL,
        cod_cant          varchar(10)    NULL,
        name_final_prov   nvarchar(100)  NULL,
        name_final_canton nvarchar(100)  NULL,
        shp_pro           varchar(20)    NULL,
        shp_can           varchar(60)    NULL,
        RUC               varchar(20)    NULL,
        IFI               nvarchar(150)  NULL,
        Tamano            nvarchar(60)   NULL,
        Sector            nvarchar(80)   NULL,
        tipo_deposito     nvarchar(40)   NULL,
        Saldo             decimal(19, 4) NULL,
        Cuentas           bigint         NULL,
        Clientes          bigint         NULL
    ) WITH (DATA_COMPRESSION = PAGE);
    PRINT N'Creada dbo.TmpCaptaciones';
END
GO

/* ---------- 2. Procedimiento ---------- */
CREATE OR ALTER PROCEDURE dbo.sp_captaciones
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

    DECLARE @proceso varchar(30) = 'CAPTACIONES',
            @usuario sysname     = ORIGINAL_LOGIN(),
            @msg     nvarchar(2048);

    BEGIN TRY
        /* ---------- T: vaciar ---------- */
        IF @i_opcion = 'T'
        BEGIN
            TRUNCATE TABLE dbo.TmpCaptaciones;
            RETURN;
        END

        /* ---------- C: catálogos (etapa B) ---------- */
        IF @i_opcion = 'C'
        BEGIN
            IF OBJECT_ID(N'dbo.sp_catalogosEtl') IS NULL
                THROW 50112, N'sp_captaciones C: falta ejecutar 40_catalogos_definitivas.sql.', 1;

            SELECT cod_prov AS cod_pro, cod_cant AS cod_can, name_final_prov AS nom_pro, name_final_canton AS nom_can,
                   shp_pro AS mapa_pro, shp_can AS mapa_can, COUNT(*) AS Filas
            INTO #geo
            FROM dbo.TmpCaptaciones
            GROUP BY cod_prov, cod_cant, name_final_prov, name_final_canton, shp_pro, shp_can;

            SELECT tipo_deposito AS Nombre, COUNT(*) AS Filas
            INTO #tipo
            FROM dbo.TmpCaptaciones
            GROUP BY tipo_deposito;

            EXEC dbo.sp_catalogosEtl @i_proceso = @proceso, @i_loteCarga = @i_loteCarga;
            RETURN;
        END

        /* ---------- BD: claves repetidas ---------- */
        IF @i_opcion = 'BD'
        BEGIN
            WITH t AS (
                SELECT *, COUNT(*) OVER (PARTITION BY FechaID, cod_cant, RUC, tipo_deposito) AS Repeticiones
                FROM dbo.TmpCaptaciones
                WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            )
            SELECT * FROM t WHERE Repeticiones > 1
            ORDER BY FechaID, RUC, cod_cant, tipo_deposito;
            RETURN;
        END

        /* ---------- R: cuadre por mes ---------- */
        IF @i_opcion = 'R'
        BEGIN
            SELECT FechaID, MIN(fecha) AS fecha, COUNT(*) AS Filas,
                   SUM(Saldo) AS Saldo, SUM(Cuentas) AS Cuentas, SUM(Clientes) AS Clientes
            FROM dbo.TmpCaptaciones
            WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            GROUP BY FechaID
            ORDER BY FechaID;
            RETURN;
        END

        /* ---------- V: validar ---------- */
        IF @i_opcion = 'V'
        BEGIN
            IF @i_loteCarga IS NULL
                THROW 50110, N'sp_captaciones V: falta @i_loteCarga.', 1;

            DECLARE @obs TABLE (
                FechaID int NULL, Tipo varchar(40) NOT NULL, Severidad varchar(10) NOT NULL,
                Clave nvarchar(400) NULL, Detalle nvarchar(1000) NULL, Filas int NULL,
                ValorControl decimal(38, 4) NULL, Accion nvarchar(400) NULL);

            SELECT * INTO #t FROM dbo.TmpCaptaciones WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid;

            -- Campos obligatorios vacíos: ese mes no puede pasar a la etapa B.
            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CAMPO_VACIO', 'ERROR',
                   N'Filas sin fecha, cantón, provincia, RUC, tipo de depósito o algún valor', COUNT(*), SUM(Saldo),
                   N'Corregir el .rds y repetir la carga'
            FROM #t
            WHERE fecha IS NULL OR FechaID IS NULL OR NULLIF(LTRIM(cod_prov), '') IS NULL OR NULLIF(LTRIM(cod_cant), '') IS NULL
               OR NULLIF(LTRIM(RUC), '') IS NULL OR NULLIF(LTRIM(tipo_deposito), '') IS NULL
               OR Saldo IS NULL OR Cuentas IS NULL OR Clientes IS NULL
            GROUP BY FechaID;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CLAVE_DUPLICADA', 'AVISO',
                   CONCAT(N'RUC=', RUC, N'; cod_cant=', cod_cant, N'; deposito=', tipo_deposito),
                   CONCAT(N'La misma entidad, cantón y tipo de depósito aparece ', COUNT(*), N' veces en el mes'),
                   COUNT(*), SUM(Saldo), N'En el MERGE se suman'
            FROM #t
            GROUP BY FechaID, RUC, cod_cant, tipo_deposito
            HAVING COUNT(*) > 1;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'PROVINCIA_INVALIDA', 'AVISO', CONCAT(N'cod_prov=', cod_prov),
                   CONCAT(N'Provincia fuera de 01-24: ', MIN(name_final_prov)), COUNT(*), SUM(Saldo),
                   N'Etapa B: decidir si se rechaza o se asigna a una provincia'
            FROM #t
            WHERE cod_prov NOT LIKE '[0-2][0-9]' OR cod_prov NOT BETWEEN '01' AND '24'
            GROUP BY cod_prov;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CANTON_INVALIDO', 'AVISO', CONCAT(N'cod_prov=', cod_prov, N'; cod_cant=', cod_cant),
                   CONCAT(N'Código de cantón que no es de 4 dígitos o no empieza por su provincia: ', MIN(name_final_canton)),
                   COUNT(*), SUM(Saldo), N'Etapa B: tabla de corrección o arreglo en el R de origen'
            FROM #t
            WHERE cod_cant NOT LIKE '[0-9][0-9][0-9][0-9]' OR LEFT(cod_cant, 2) <> cod_prov
            GROUP BY cod_prov, cod_cant;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CANTON_VARIOS_NOMBRES', 'AVISO', CONCAT(N'cod_cant=', n.cod_cant),
                   LEFT(CONCAT(N'Nombres: ', STRING_AGG(CAST(n.name_final_canton AS nvarchar(max)), N' | ')), 1000),
                   SUM(n.Filas), SUM(n.Total), N'Etapa B: elegir el nombre oficial del cantón'
            FROM (SELECT cod_cant, name_final_canton, COUNT(*) AS Filas, SUM(Saldo) AS Total FROM #t GROUP BY cod_cant, name_final_canton) AS n
            WHERE n.cod_cant IN (SELECT cod_cant FROM #t GROUP BY cod_cant HAVING COUNT(DISTINCT name_final_canton) > 1)
            GROUP BY n.cod_cant;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'MAPA_REPETIDO', 'AVISO', CONCAT(N'shp_can=', m.shp_can),
                   LEFT(CONCAT(N'Código de mapa usado por los cantones: ', STRING_AGG(CAST(m.cod_cant AS nvarchar(max)), N', ')), 1000),
                   SUM(m.Filas), SUM(m.Total), N'Etapa B: corregir el código de mapa'
            FROM (SELECT shp_can, cod_cant, COUNT(*) AS Filas, SUM(Saldo) AS Total FROM #t GROUP BY shp_can, cod_cant) AS m
            WHERE m.shp_can IN (SELECT shp_can FROM #t GROUP BY shp_can HAVING COUNT(DISTINCT cod_cant) > 1)
            GROUP BY m.shp_can
            UNION ALL
            SELECT 'MAPA_REPETIDO', 'AVISO', CONCAT(N'shp_pro=', m.shp_pro),
                   LEFT(CONCAT(N'Código de mapa usado por las provincias: ', STRING_AGG(CAST(m.cod_prov AS nvarchar(max)), N', ')), 1000),
                   SUM(m.Filas), SUM(m.Total), N'Etapa B: corregir el código de mapa'
            FROM (SELECT shp_pro, cod_prov, COUNT(*) AS Filas, SUM(Saldo) AS Total FROM #t GROUP BY shp_pro, cod_prov) AS m
            WHERE m.shp_pro IN (SELECT shp_pro FROM #t GROUP BY shp_pro HAVING COUNT(DISTINCT cod_prov) > 1)
            GROUP BY m.shp_pro;

            -- Sobre toda la Tmp (no solo @i_fechaid), para comparar con el mes anterior.
            WITH n AS (
                SELECT FechaID, Sector, COUNT(DISTINCT RUC) AS Entidades, COUNT(*) AS Filas, SUM(Saldo) AS Total
                FROM dbo.TmpCaptaciones GROUP BY FechaID, Sector
            ), g AS (
                SELECT m.FechaID, s.Sector, ISNULL(n.Entidades, 0) AS Entidades, ISNULL(n.Filas, 0) AS Filas, n.Total,
                       LAG(ISNULL(n.Entidades, 0)) OVER (PARTITION BY s.Sector ORDER BY m.FechaID) AS Anterior
                FROM (SELECT DISTINCT FechaID FROM dbo.TmpCaptaciones) AS m
                CROSS JOIN (SELECT DISTINCT Sector FROM dbo.TmpCaptaciones) AS s
                LEFT JOIN n ON n.FechaID = m.FechaID AND n.Sector = s.Sector
            )
            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'MES_INCOMPLETO', CASE WHEN Entidades = 0 THEN 'ERROR' ELSE 'AVISO' END,
                   CONCAT(N'Sector=', Sector),
                   CONCAT(N'Entidades en el mes: ', Entidades, N'; en el mes anterior: ', Anterior),
                   Filas, Total,
                   CASE WHEN Entidades = 0 THEN N'Mes no apto para la etapa B (el MERGE borraría el sector): pedir el .rds completo'
                        ELSE N'Revisar si faltan entidades en el .rds' END
            FROM g
            WHERE Anterior > 0 AND (Entidades = 0 OR (Anterior >= 10 AND Entidades < 0.8 * Anterior))
              AND (@i_fechaid IS NULL OR FechaID = @i_fechaid);

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'RUC_SIN_IFI', 'AVISO', CONCAT(N'RUC=', t.RUC),
                   CONCAT(MIN(t.IFI), N' (', MIN(t.Tamano), N'), meses ', COUNT(DISTINCT t.FechaID)),
                   COUNT(*), SUM(t.Saldo), N'Etapa B: insertar en Ifi o rechazar (decisión pendiente)'
            FROM #t AS t
            WHERE NOT EXISTS (SELECT 1 FROM dbo.Ifi AS i WHERE i.RUC = t.RUC)
            GROUP BY t.RUC;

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

        SET @msg = CONCAT(N'sp_captaciones: opción no válida ''', @i_opcion, N''' (T, V, BD, R, C).');
        THROW 50111, @msg, 1;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF @i_loteCarga IS NOT NULL
            INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen, Tipo, Severidad, Detalle, Accion, Usuario)
            VALUES (@i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, @i_fechaid, 'SQL', 'ERROR_VALIDACION', 'ERROR',
                    LEFT(CONCAT(N'sp_captaciones ', @i_opcion, N': ', ERROR_MESSAGE(), N' (línea ', ERROR_LINE(), N')'), 1000),
                    N'Carga detenida; corregir y repetir', @usuario);
        THROW;
    END CATCH
END
GO
PRINT N'Creado o actualizado dbo.sp_captaciones';
GO

/* ---------- 3. Permisos del rol del ETL ---------- */
GRANT SELECT, INSERT ON dbo.TmpCaptaciones TO etl_carga;
GRANT EXECUTE        ON dbo.sp_captaciones TO etl_carga;
GO

PRINT N'==> 20_captaciones_tmp: OK';
GO
