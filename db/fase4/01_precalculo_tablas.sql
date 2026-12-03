/* =====================================================================================
   Fase 4 · 01 — Tablas del precálculo de cuadros

   "Calcular al cargar, leer al servir": después de cada carga de datos se guardan los
   valores de cada cuadro del catálogo ya calculados, para que ninguna petición calcule
   fórmulas. La API los lee con una sola búsqueda (ver 02_precalculo_procedimientos.sql).

     dbo.SectorCalculo       los 10 sectores que se precalculan (igual que el backend,
                             Data/FuenteSql/FiltrosSistema.cs; una prueba .NET lo verifica)
     dbo.CargaCalculo        una ejecución del precálculo para una firma de B11
     dbo.CargaCalculoCuadro  qué cuadros tiene cada carga, con la firma de su fórmula
     dbo.CuadroValor         los valores: una fila por (carga, cuadro, unidad, vista, fila),
                             con la serie como arreglo JSON desde el mes "Desde", comprimido
                             con COMPRESS (gzip)

   Unidad = IFIID en los cuadros de entidad y SectorID en los de sector.
   Idempotente: no borra datos si las tablas ya existen. Requiere fase 2 (dbo.Cuadro).

   Si dbo.CuadroValor es de la primera versión (serie en texto sin comprimir), la convierte una
   sola vez al formato comprimido, sin recalcular: los valores no cambian.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID(N'dbo.SectorCalculo', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.SectorCalculo
    (
        SectorID     tinyint       NOT NULL CONSTRAINT PK_SectorCalculo PRIMARY KEY,
        Filtro       nvarchar(100) NOT NULL CONSTRAINT UX_SectorCalculo_Filtro UNIQUE,
        TiposEntidad varchar(100)  NOT NULL,
        Segmentos    varchar(100)  NULL
    );
    PRINT N'Creada dbo.SectorCalculo';
END
GO

-- Los 10 sectores, con el texto exacto del filtro y la regla de agregación de FiltrosSistema.cs.
MERGE dbo.SectorCalculo AS d
USING (VALUES
    (1,  N'Sistema Financiero Nacional (privado y eps)', 'BP,COOP,MU', NULL),
    (2,  N'Sector Financiero Privado',                     'BP',         NULL),
    (3,  N'Sector Financiero Popular y Solidario',         'COOP',       NULL),
    (4,  N'Bancos Privados Grandes',                       'BP',         '1'),
    (5,  N'Bancos Privados Medianos',                      'BP',         '2'),
    (6,  N'Bancos Privados Pequeños',                      'BP',         '3'),
    (7,  N'Coop. Segmento 1',                              'COOP',       '1'),
    (8,  N'Coop. Segmento 2',                              'COOP',       '2'),
    (9,  N'Coop. Segmento 3',                              'COOP',       '3'),
    (10, N'Asociación Mutualistas de Ahorro y Crédito para la Vivienda', 'MU', NULL)
) AS o (SectorID, Filtro, TiposEntidad, Segmentos)
ON d.SectorID = o.SectorID
WHEN MATCHED AND (d.Filtro <> o.Filtro OR d.TiposEntidad <> o.TiposEntidad OR ISNULL(d.Segmentos, '') <> ISNULL(o.Segmentos, ''))
    THEN UPDATE SET Filtro = o.Filtro, TiposEntidad = o.TiposEntidad, Segmentos = o.Segmentos
WHEN NOT MATCHED BY TARGET
    THEN INSERT (SectorID, Filtro, TiposEntidad, Segmentos) VALUES (o.SectorID, o.Filtro, o.TiposEntidad, o.Segmentos);
GO

IF OBJECT_ID(N'dbo.CargaCalculo', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.CargaCalculo
    (
        CargaID  int            NOT NULL IDENTITY (1, 1) CONSTRAINT PK_CargaCalculo PRIMARY KEY,
        FirmaB11 varchar(100)   NOT NULL,      -- api.vVentana.Firma al empezar
        Estado   varchar(10)    NOT NULL CONSTRAINT CK_CargaCalculo_Estado
                                CHECK (Estado IN ('EN_CURSO', 'LISTA', 'ERROR', 'ANTERIOR')),
        Inicio   datetime2(0)   NOT NULL CONSTRAINT DF_CargaCalculo_Inicio DEFAULT (SYSUTCDATETIME()),
        Fin      datetime2(0)   NULL,
        Unidades int            NULL,          -- entidades pedidas (los sectores son siempre 10)
        FirmaUnidades int       NULL,          -- suma de verificación de esas entidades
        Mensaje  nvarchar(4000) NULL
    );
    PRINT N'Creada dbo.CargaCalculo';
END
GO

IF OBJECT_ID(N'dbo.CargaCalculoCuadro', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.CargaCalculoCuadro
    (
        CargaID     int         NOT NULL CONSTRAINT FK_CargaCalculoCuadro_Carga REFERENCES dbo.CargaCalculo (CargaID),
        CuadroID    varchar(16) NOT NULL,
        FirmaCuadro int         NOT NULL,      -- api.fnFirmaCuadro: cambia si cambia la fórmula
        Reusado     bit         NOT NULL,      -- 1 = copiado de la carga anterior (misma firma de B11 y de cuadro)
        Unidades    int         NOT NULL,
        Filas       int         NOT NULL,      -- filas de dbo.CuadroValor
        Ms          int         NOT NULL,
        CONSTRAINT PK_CargaCalculoCuadro PRIMARY KEY (CargaID, CuadroID)
    );
    PRINT N'Creada dbo.CargaCalculoCuadro';
END
GO

IF OBJECT_ID(N'dbo.CuadroValor', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.CuadroValor
    (
        CargaID      int           NOT NULL,
        CuadroID     varchar(16)   NOT NULL,
        Unidad       int           NOT NULL,   -- IFIID (entidad) o SectorID (sector)
        IdSub        nvarchar(80)  NOT NULL,   -- sub-vista de la fila ('' si no aplica)
        CuadroFilaID int           NOT NULL,
        Desde        char(7)       NOT NULL,   -- mes del primer elemento de la serie (yyyy-MM)
        Serie        varbinary(max) NOT NULL,  -- COMPRESS de [v1,v2,…] mes a mes desde Desde; null = sin valor
        CONSTRAINT PK_CuadroValor PRIMARY KEY CLUSTERED (CargaID, CuadroID, Unidad, IdSub, CuadroFilaID)
            WITH (DATA_COMPRESSION = PAGE)
    );
    PRINT N'Creada dbo.CuadroValor';
END
GO

/* -------------------------------------------------------------------------------------
   Conversión de la primera versión (2026-11-16): la serie pasa de texto a COMPRESS del mismo
   texto, con los ceros escritos como "0" en lugar de "0.0000000000000000e+000".

   Por qué: la mitad de los valores son ceros. La lectura de una entidad bajaba de 2,4 MB a
   0,4 MB, que es lo que más tarda en llegar a la API; la tabla ocupa unas 5 veces menos.

   Los valores no cambian: "0" se lee como el mismo cero, y "-0.000…" queda "-0", también exacto.
   Se copia a una tabla nueva y se intercambian, con el bloqueo del cálculo: si hay un
   api.CalcularCuadros en curso, el script se detiene sin tocar nada.
   ------------------------------------------------------------------------------------- */
IF EXISTS (SELECT 1 FROM sys.columns
           WHERE object_id = OBJECT_ID(N'dbo.CuadroValor') AND name = N'Serie' AND system_type_id = TYPE_ID(N'varchar'))
BEGIN
    DECLARE @r int, @filas int;
    EXEC @r = sp_getapplock @Resource = N'api.CalcularCuadros', @LockMode = 'Exclusive', @LockOwner = 'Session', @LockTimeout = 0;
    IF @r < 0
        THROW 50041, N'Hay un precálculo en curso (api.CalcularCuadros): ejecute este script cuando termine.', 1;

    BEGIN TRY
        IF OBJECT_ID(N'dbo.CuadroValor_gzip', N'U') IS NOT NULL
            DROP TABLE dbo.CuadroValor_gzip;      -- restos de una conversión interrumpida

        CREATE TABLE dbo.CuadroValor_gzip
        (
            CargaID      int            NOT NULL,
            CuadroID     varchar(16)    NOT NULL,
            Unidad       int            NOT NULL,
            IdSub        nvarchar(80)   NOT NULL,
            CuadroFilaID int            NOT NULL,
            Desde        char(7)        NOT NULL,
            Serie        varbinary(max) NOT NULL,
            CONSTRAINT PK_CuadroValor_gzip PRIMARY KEY CLUSTERED (CargaID, CuadroID, Unidad, IdSub, CuadroFilaID)
                WITH (DATA_COMPRESSION = PAGE)
        );

        -- Dinámico: con la tabla ya convertida (Serie varbinary) este texto no compilaría.
        EXEC sp_executesql N'
            INSERT INTO dbo.CuadroValor_gzip WITH (TABLOCK) (CargaID, CuadroID, Unidad, IdSub, CuadroFilaID, Desde, Serie)
            SELECT CargaID, CuadroID, Unidad, IdSub, CuadroFilaID, Desde,
                   COMPRESS(REPLACE(Serie COLLATE Latin1_General_BIN2, ''0.0000000000000000e+000'', ''0''))
            FROM dbo.CuadroValor;
            SET @filas = @@ROWCOUNT;', N'@filas int OUTPUT', @filas = @filas OUTPUT;

        BEGIN TRANSACTION;
            DROP TABLE dbo.CuadroValor;
            EXEC sp_rename N'dbo.CuadroValor_gzip', N'CuadroValor';
            EXEC sp_rename N'dbo.PK_CuadroValor_gzip', N'PK_CuadroValor', N'OBJECT';
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK;
        EXEC sp_releaseapplock @Resource = N'api.CalcularCuadros', @LockOwner = 'Session';
        THROW;
    END CATCH;

    EXEC sp_releaseapplock @Resource = N'api.CalcularCuadros', @LockOwner = 'Session';
    PRINT CONCAT(N'dbo.CuadroValor convertida a series comprimidas: ', @filas, N' filas');
END
GO

PRINT N'01_precalculo_tablas: OK';
GO
