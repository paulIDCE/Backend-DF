/* =====================================================================================
   ETL RStudio · Fase 3 · 40 — Catálogos y tablas definitivas de colocaciones y captaciones

   Catálogos (singular), con el código oficial como clave:
     dbo.Provincia (ProvinciaID char(2)), dbo.Canton (CantonID char(4)),
     dbo.TipoCredito y dbo.TipoDeposito (ID tinyint, nombre único).
   Tablas definitivas (minúscula y plural), vacías hasta la opción 'M' de la fase 4:
     dbo.colocaciones (FechaID, IFIID, CantonID, TipoCreditoID, PorVencer, Devenga, Vencida, Total)
     dbo.captaciones  (FechaID, IFIID, CantonID, TipoDepositoID, Saldo, Cuentas, Clientes)

   dbo.CorreccionGeografica guarda, a la vista, cómo se corrigen los códigos de provincia y cantón
   que el .rds trae mal. dbo.fnGeoCorregido la aplica a una fila; la usan la opción 'C' (aquí) y la
   'M' (fase 4). Una regla con NombreCantonOrigen solo aplica a filas con ese nombre exacto y gana
   sobre una sin nombre; una con Proceso gana sobre una general.

   dbo.sp_catalogosEtl hace la opción 'C' de sp_colocaciones y sp_captaciones: estas le pasan
   #geo (combinaciones de provincia y cantón de su Tmp) y #tipo (tipos de crédito o depósito).
     - Solo inserta lo que falta y completa CodigoMapa vacío: nunca cambia un nombre ya guardado
       ni toca las filas con Origen 'PROPIO' (códigos que no vienen del .rds).
     - El nombre y el código de mapa de cada provincia o cantón son los de la mayoría de las filas
       de la Tmp, prefiriendo las que no necesitaron corrección.
     - Una fila de la Tmp es válida si, ya corregida, la provincia tiene 2 dígitos, el cantón 4 y
       el cantón empieza por su provincia. Las demás se cuentan como rechazadas.
     - Deja una fila por catálogo en BitacoraCargaData. FilasLeidas y FilasRechazadas cuentan filas
       de la Tmp; FilasInsertadas y FilasActualizadas, filas del catálogo.

   Decisiones (2026-12-21): Las Golondrinas (provincia 99, cantón NA) se carga como 99 / 9901 con
   Origen 'PROPIO'; el cantón 1402 con nombre "1302 - BOLÍVAR" pasa a 1302; La Concordia con
   provincia 08 pasa a 23 (es de Santo Domingo de los Tsáchilas desde 2013).

   Idempotente. Requiere 00_registro_carga.sql, 01_seguridad_etl.sql, 10_colocaciones_tmp.sql y
   20_captaciones_tmp.sql. Lee dbo.Ifi para las claves foráneas.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.BitacoraCargaData') IS NULL OR OBJECT_ID(N'dbo.sp_colocaciones') IS NULL OR OBJECT_ID(N'dbo.sp_captaciones') IS NULL
    THROW 50100, N'Faltan las fases 0 a 2: ejecutar 00, 01, 10 y 20 de db/etl.', 1;
GO

/* ---------- 1. Catálogos geográficos ---------- */
IF OBJECT_ID(N'dbo.Provincia') IS NULL
BEGIN
    CREATE TABLE dbo.Provincia (
        ProvinciaID        char(2)       NOT NULL,
        Nombre             nvarchar(100) NOT NULL,
        CodigoMapa         varchar(20)   NULL,
        Origen             varchar(10)   NOT NULL CONSTRAINT DF_Provincia_Origen DEFAULT ('RDS'),
        FechaRegistro      datetime2(0)  NOT NULL CONSTRAINT DF_Provincia_Fecha  DEFAULT (SYSDATETIME()),
        FechaActualizacion datetime2(0)  NULL,
        CONSTRAINT PK_Provincia PRIMARY KEY CLUSTERED (ProvinciaID),
        CONSTRAINT CK_Provincia_ID     CHECK (ProvinciaID LIKE '[0-9][0-9]'),
        CONSTRAINT CK_Provincia_Origen CHECK (Origen IN ('RDS', 'PROPIO'))
    );
    PRINT N'Creada dbo.Provincia';
END
GO

IF OBJECT_ID(N'dbo.Canton') IS NULL
BEGIN
    CREATE TABLE dbo.Canton (
        CantonID           char(4)       NOT NULL,
        ProvinciaID        char(2)       NOT NULL,
        Nombre             nvarchar(100) NOT NULL,
        CodigoMapa         varchar(60)   NULL,
        Origen             varchar(10)   NOT NULL CONSTRAINT DF_Canton_Origen DEFAULT ('RDS'),
        FechaRegistro      datetime2(0)  NOT NULL CONSTRAINT DF_Canton_Fecha  DEFAULT (SYSDATETIME()),
        FechaActualizacion datetime2(0)  NULL,
        CONSTRAINT PK_Canton PRIMARY KEY CLUSTERED (CantonID),
        CONSTRAINT FK_Canton_Provincia FOREIGN KEY (ProvinciaID) REFERENCES dbo.Provincia (ProvinciaID),
        CONSTRAINT CK_Canton_ID        CHECK (CantonID LIKE '[0-9][0-9][0-9][0-9]' AND LEFT(CantonID, 2) = ProvinciaID),
        CONSTRAINT CK_Canton_Origen    CHECK (Origen IN ('RDS', 'PROPIO'))
    );
    PRINT N'Creada dbo.Canton';
END
GO

IF NOT EXISTS (SELECT 1 FROM dbo.Provincia WHERE ProvinciaID = '99')
    INSERT INTO dbo.Provincia (ProvinciaID, Nombre, CodigoMapa, Origen) VALUES ('99', N'Zonas no delimitadas', 'ec-99', 'PROPIO');
IF NOT EXISTS (SELECT 1 FROM dbo.Canton WHERE CantonID = '9901')
    INSERT INTO dbo.Canton (CantonID, ProvinciaID, Nombre, CodigoMapa, Origen) VALUES ('9901', '99', N'LAS GOLONDRINAS', 'ec-90-nodel', 'PROPIO');
GO

/* ---------- 2. Catálogos de tipos ---------- */
IF OBJECT_ID(N'dbo.TipoCredito') IS NULL
BEGIN
    CREATE TABLE dbo.TipoCredito (
        TipoCreditoID tinyint      IDENTITY(1, 1) NOT NULL,
        Nombre        nvarchar(40) NOT NULL,
        FechaRegistro datetime2(0) NOT NULL CONSTRAINT DF_TipoCredito_Fecha DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_TipoCredito PRIMARY KEY CLUSTERED (TipoCreditoID),
        CONSTRAINT UX_TipoCredito_Nombre UNIQUE (Nombre)
    );
    PRINT N'Creada dbo.TipoCredito';
END
GO

IF OBJECT_ID(N'dbo.TipoDeposito') IS NULL
BEGIN
    CREATE TABLE dbo.TipoDeposito (
        TipoDepositoID tinyint      IDENTITY(1, 1) NOT NULL,
        Nombre         nvarchar(40) NOT NULL,
        FechaRegistro  datetime2(0) NOT NULL CONSTRAINT DF_TipoDeposito_Fecha DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_TipoDeposito PRIMARY KEY CLUSTERED (TipoDepositoID),
        CONSTRAINT UX_TipoDeposito_Nombre UNIQUE (Nombre)
    );
    PRINT N'Creada dbo.TipoDeposito';
END
GO

/* ---------- 3. Correcciones geográficas ---------- */
IF OBJECT_ID(N'dbo.CorreccionGeografica') IS NULL
BEGIN
    CREATE TABLE dbo.CorreccionGeografica (
        CorreccionID       int           IDENTITY(1, 1) NOT NULL,
        Proceso            varchar(30)   NULL,      -- NULL = colocaciones y captaciones
        CodProvOrigen      varchar(10)   NOT NULL,
        CodCanOrigen       varchar(10)   NOT NULL,
        NombreCantonOrigen nvarchar(100) NULL,      -- NULL = cualquier nombre
        ProvinciaID        char(2)       NOT NULL,
        CantonID           char(4)       NOT NULL,
        Motivo             nvarchar(400) NOT NULL,
        Activa             bit           NOT NULL CONSTRAINT DF_CorreccionGeografica_Activa  DEFAULT (1),
        Usuario            sysname       NOT NULL CONSTRAINT DF_CorreccionGeografica_Usuario DEFAULT (SUSER_SNAME()),
        FechaRegistro      datetime2(0)  NOT NULL CONSTRAINT DF_CorreccionGeografica_Fecha   DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_CorreccionGeografica PRIMARY KEY CLUSTERED (CorreccionID),
        CONSTRAINT UX_CorreccionGeografica_Origen UNIQUE (Proceso, CodProvOrigen, CodCanOrigen, NombreCantonOrigen),
        CONSTRAINT CK_CorreccionGeografica_Proceso CHECK (Proceso IS NULL OR Proceso IN ('COLOCACIONES', 'CAPTACIONES')),
        CONSTRAINT CK_CorreccionGeografica_Destino
            CHECK (ProvinciaID LIKE '[0-9][0-9]' AND CantonID LIKE '[0-9][0-9][0-9][0-9]' AND LEFT(CantonID, 2) = ProvinciaID)
    );
    PRINT N'Creada dbo.CorreccionGeografica';
END
GO

IF NOT EXISTS (SELECT 1 FROM dbo.CorreccionGeografica WHERE CodProvOrigen = '13' AND CodCanOrigen = '1402')
    INSERT INTO dbo.CorreccionGeografica (Proceso, CodProvOrigen, CodCanOrigen, NombreCantonOrigen, ProvinciaID, CantonID, Motivo)
    VALUES (NULL, '13', '1402', N'1302 - BOLÍVAR', '13', '1302',
            N'Código de Gualaquiza (1402) con el nombre, la provincia y el mapa de Bolívar (Manabí)');
IF NOT EXISTS (SELECT 1 FROM dbo.CorreccionGeografica WHERE CodProvOrigen = '08' AND CodCanOrigen = '2302')
    INSERT INTO dbo.CorreccionGeografica (Proceso, CodProvOrigen, CodCanOrigen, NombreCantonOrigen, ProvinciaID, CantonID, Motivo)
    VALUES (NULL, '08', '2302', NULL, '23', '2302',
            N'La Concordia es de Santo Domingo de los Tsáchilas desde 2013; el .rds trae la provincia anterior (Esmeraldas)');
IF NOT EXISTS (SELECT 1 FROM dbo.CorreccionGeografica WHERE CodProvOrigen = '99' AND CodCanOrigen = 'NA')
    INSERT INTO dbo.CorreccionGeografica (Proceso, CodProvOrigen, CodCanOrigen, NombreCantonOrigen, ProvinciaID, CantonID, Motivo)
    VALUES (NULL, '99', 'NA', NULL, '99', '9901',
            N'Las Golondrinas, zona no delimitada: el .rds no trae código de cantón; 9901 es un código propio');
GO

CREATE OR ALTER FUNCTION dbo.fnGeoCorregido (
    @proceso varchar(30), @cod_pro varchar(10), @cod_can varchar(10), @nombre_canton nvarchar(100))
RETURNS TABLE
AS
RETURN
    SELECT CAST(COALESCE(c.ProvinciaID, LTRIM(RTRIM(@cod_pro))) AS varchar(10)) AS ProvinciaID,
           CAST(COALESCE(c.CantonID,    LTRIM(RTRIM(@cod_can))) AS varchar(10)) AS CantonID,
           c.CorreccionID
    FROM (SELECT 1 AS uno) AS u
    OUTER APPLY (
        SELECT TOP (1) r.CorreccionID, r.ProvinciaID, r.CantonID
        FROM dbo.CorreccionGeografica AS r
        WHERE r.Activa = 1
          AND (r.Proceso IS NULL OR r.Proceso = @proceso)
          AND r.CodProvOrigen = @cod_pro AND r.CodCanOrigen = @cod_can
          AND (r.NombreCantonOrigen IS NULL OR r.NombreCantonOrigen = @nombre_canton)
        ORDER BY CASE WHEN r.NombreCantonOrigen IS NULL THEN 1 ELSE 0 END,
                 CASE WHEN r.Proceso IS NULL THEN 1 ELSE 0 END,
                 r.CorreccionID
    ) AS c;
GO

/* ---------- 4. Tablas definitivas ---------- */
IF OBJECT_ID(N'dbo.colocaciones') IS NULL
BEGIN
    CREATE TABLE dbo.colocaciones (
        FechaID       int            NOT NULL,
        IFIID         int            NOT NULL,
        CantonID      char(4)        NOT NULL,
        TipoCreditoID tinyint        NOT NULL,
        PorVencer     decimal(19, 4) NOT NULL,
        Devenga       decimal(19, 4) NOT NULL,
        Vencida       decimal(19, 4) NOT NULL,
        Total         decimal(19, 4) NOT NULL,
        CONSTRAINT PK_colocaciones PRIMARY KEY CLUSTERED (FechaID, IFIID, CantonID, TipoCreditoID) WITH (DATA_COMPRESSION = PAGE),
        CONSTRAINT FK_colocaciones_Ifi         FOREIGN KEY (IFIID)         REFERENCES dbo.Ifi (IFIID),
        CONSTRAINT FK_colocaciones_Canton      FOREIGN KEY (CantonID)      REFERENCES dbo.Canton (CantonID),
        CONSTRAINT FK_colocaciones_TipoCredito FOREIGN KEY (TipoCreditoID) REFERENCES dbo.TipoCredito (TipoCreditoID)
    );
    PRINT N'Creada dbo.colocaciones';
END
GO

IF OBJECT_ID(N'dbo.captaciones') IS NULL
BEGIN
    CREATE TABLE dbo.captaciones (
        FechaID        int            NOT NULL,
        IFIID          int            NOT NULL,
        CantonID       char(4)        NOT NULL,
        TipoDepositoID tinyint        NOT NULL,
        Saldo          decimal(19, 4) NOT NULL,
        Cuentas        bigint         NULL,
        Clientes       bigint         NULL,
        CONSTRAINT PK_captaciones PRIMARY KEY CLUSTERED (FechaID, IFIID, CantonID, TipoDepositoID) WITH (DATA_COMPRESSION = PAGE),
        CONSTRAINT FK_captaciones_Ifi          FOREIGN KEY (IFIID)          REFERENCES dbo.Ifi (IFIID),
        CONSTRAINT FK_captaciones_Canton       FOREIGN KEY (CantonID)       REFERENCES dbo.Canton (CantonID),
        CONSTRAINT FK_captaciones_TipoDeposito FOREIGN KEY (TipoDepositoID) REFERENCES dbo.TipoDeposito (TipoDepositoID)
    );
    PRINT N'Creada dbo.captaciones';
END
GO

/* ---------- 5. Opción 'C' común ---------- */
CREATE OR ALTER PROCEDURE dbo.sp_catalogosEtl
    @i_proceso   varchar(30),
    @i_loteCarga uniqueidentifier = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF OBJECT_ID(N'tempdb..#geo') IS NULL OR OBJECT_ID(N'tempdb..#tipo') IS NULL
        THROW 50120, N'sp_catalogosEtl: se ejecuta desde sp_colocaciones o sp_captaciones con la opción C.', 1;
    IF @i_proceso NOT IN ('COLOCACIONES', 'CAPTACIONES')
        THROW 50121, N'sp_catalogosEtl: @i_proceso debe ser COLOCACIONES o CAPTACIONES.', 1;

    DECLARE @usuario   sysname = ORIGINAL_LOGIN(),
            @tablaTipo sysname = CASE @i_proceso WHEN 'COLOCACIONES' THEN N'TipoCredito' ELSE N'TipoDeposito' END,
            @bProv int, @bCan int, @bTipo int,
            @leidas int, @rechazadas int, @tipoLeidas int, @tipoRechazadas int;
    DECLARE @acciones TABLE (Tabla sysname NOT NULL, Accion nvarchar(10) NOT NULL);

    INSERT INTO dbo.BitacoraCargaData (LoteCarga, Proceso, TablaDestino, Usuario) VALUES (@i_loteCarga, @i_proceso, N'Provincia', @usuario);
    SET @bProv = SCOPE_IDENTITY();
    INSERT INTO dbo.BitacoraCargaData (LoteCarga, Proceso, TablaDestino, Usuario) VALUES (@i_loteCarga, @i_proceso, N'Canton', @usuario);
    SET @bCan = SCOPE_IDENTITY();
    INSERT INTO dbo.BitacoraCargaData (LoteCarga, Proceso, TablaDestino, Usuario) VALUES (@i_loteCarga, @i_proceso, @tablaTipo, @usuario);
    SET @bTipo = SCOPE_IDENTITY();

    BEGIN TRY
        -- Los nombres del .rds traen espacios no separables (NCHAR(160)) en varias provincias.
        SELECT g.Filas, g.mapa_pro, g.mapa_can, c.CorreccionID,
               c.ProvinciaID, c.CantonID,
               CASE WHEN c.ProvinciaID = LTRIM(RTRIM(g.cod_pro)) THEN 1 ELSE 0 END AS ProvinciaOriginal,
               CASE WHEN c.CantonID    = LTRIM(RTRIM(g.cod_can)) AND c.CorreccionID IS NULL THEN 1 ELSE 0 END AS CantonOriginal,
               CASE WHEN CHARINDEX(N' - ', n.pro) > 0 THEN LTRIM(RTRIM(SUBSTRING(n.pro, CHARINDEX(N' - ', n.pro) + 3, 100)))
                    ELSE LTRIM(RTRIM(n.pro)) END AS NombreProvincia,
               CASE WHEN CHARINDEX(N' - ', n.can) > 0 THEN LTRIM(RTRIM(SUBSTRING(n.can, CHARINDEX(N' - ', n.can) + 3, 100)))
                    ELSE LTRIM(RTRIM(n.can)) END AS NombreCanton,
               CASE WHEN c.ProvinciaID LIKE '[0-9][0-9]' AND c.CantonID LIKE '[0-9][0-9][0-9][0-9]'
                         AND LEFT(c.CantonID, 2) = c.ProvinciaID THEN 1 ELSE 0 END AS Valida
        INTO #g
        FROM #geo AS g
        CROSS APPLY dbo.fnGeoCorregido(@i_proceso, g.cod_pro, g.cod_can, g.nom_can) AS c
        CROSS APPLY (SELECT REPLACE(g.nom_pro, NCHAR(160), N' ') AS pro, REPLACE(g.nom_can, NCHAR(160), N' ') AS can) AS n;

        SELECT @leidas = ISNULL(SUM(Filas), 0), @rechazadas = ISNULL(SUM(CASE WHEN Valida = 0 THEN Filas ELSE 0 END), 0) FROM #g;
        SELECT @tipoLeidas = ISNULL(SUM(Filas), 0), @tipoRechazadas = ISNULL(SUM(CASE WHEN NULLIF(LTRIM(RTRIM(Nombre)), N'') IS NULL THEN Filas ELSE 0 END), 0)
        FROM #tipo;

        -- Nombre y mapa de la mayoría, prefiriendo las filas que no necesitaron corrección.
        WITH n AS (
            SELECT ProvinciaID, NombreProvincia AS Valor,
                   ROW_NUMBER() OVER (PARTITION BY ProvinciaID ORDER BY MAX(ProvinciaOriginal) DESC, SUM(Filas) DESC, NombreProvincia) AS rn
            FROM #g WHERE Valida = 1 AND NULLIF(NombreProvincia, N'') IS NOT NULL GROUP BY ProvinciaID, NombreProvincia
        ), m AS (
            SELECT ProvinciaID, mapa_pro AS Valor,
                   ROW_NUMBER() OVER (PARTITION BY ProvinciaID ORDER BY MAX(ProvinciaOriginal) DESC, SUM(Filas) DESC, mapa_pro) AS rn
            FROM #g WHERE Valida = 1 AND NULLIF(mapa_pro, '') IS NOT NULL GROUP BY ProvinciaID, mapa_pro
        )
        SELECT CAST(n.ProvinciaID AS char(2)) AS ProvinciaID, n.Valor AS Nombre, CAST(m.Valor AS varchar(20)) AS CodigoMapa
        INTO #prov
        FROM n LEFT JOIN m ON m.ProvinciaID = n.ProvinciaID AND m.rn = 1
        WHERE n.rn = 1;

        WITH n AS (
            SELECT CantonID, NombreCanton AS Valor,
                   ROW_NUMBER() OVER (PARTITION BY CantonID ORDER BY MAX(CantonOriginal) DESC, SUM(Filas) DESC, NombreCanton) AS rn
            FROM #g WHERE Valida = 1 AND NULLIF(NombreCanton, N'') IS NOT NULL GROUP BY CantonID, NombreCanton
        ), m AS (
            SELECT CantonID, mapa_can AS Valor,
                   ROW_NUMBER() OVER (PARTITION BY CantonID ORDER BY MAX(CantonOriginal) DESC, SUM(Filas) DESC, mapa_can) AS rn
            FROM #g WHERE Valida = 1 AND NULLIF(mapa_can, '') IS NOT NULL GROUP BY CantonID, mapa_can
        )
        SELECT CAST(n.CantonID AS char(4)) AS CantonID, CAST(LEFT(n.CantonID, 2) AS char(2)) AS ProvinciaID,
               n.Valor AS Nombre, CAST(m.Valor AS varchar(60)) AS CodigoMapa
        INTO #can
        FROM n LEFT JOIN m ON m.CantonID = n.CantonID AND m.rn = 1
        WHERE n.rn = 1;

        BEGIN TRANSACTION;

        MERGE dbo.Provincia AS d
        USING #prov AS s ON d.ProvinciaID = s.ProvinciaID
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (ProvinciaID, Nombre, CodigoMapa, Origen) VALUES (s.ProvinciaID, s.Nombre, s.CodigoMapa, 'RDS')
        WHEN MATCHED AND d.Origen = 'RDS' AND d.CodigoMapa IS NULL AND s.CodigoMapa IS NOT NULL THEN
            UPDATE SET CodigoMapa = s.CodigoMapa, FechaActualizacion = SYSDATETIME()
        OUTPUT N'Provincia', $action INTO @acciones (Tabla, Accion);

        MERGE dbo.Canton AS d
        USING #can AS s ON d.CantonID = s.CantonID
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (CantonID, ProvinciaID, Nombre, CodigoMapa, Origen) VALUES (s.CantonID, s.ProvinciaID, s.Nombre, s.CodigoMapa, 'RDS')
        WHEN MATCHED AND d.Origen = 'RDS' AND d.CodigoMapa IS NULL AND s.CodigoMapa IS NOT NULL THEN
            UPDATE SET CodigoMapa = s.CodigoMapa, FechaActualizacion = SYSDATETIME()
        OUTPUT N'Canton', $action INTO @acciones (Tabla, Accion);

        IF @i_proceso = 'COLOCACIONES'
            MERGE dbo.TipoCredito AS d
            USING (SELECT DISTINCT LTRIM(RTRIM(Nombre)) AS Nombre FROM #tipo WHERE NULLIF(LTRIM(RTRIM(Nombre)), N'') IS NOT NULL) AS s
               ON d.Nombre = s.Nombre
            WHEN NOT MATCHED BY TARGET THEN INSERT (Nombre) VALUES (s.Nombre)
            OUTPUT @tablaTipo, $action INTO @acciones (Tabla, Accion);
        ELSE
            MERGE dbo.TipoDeposito AS d
            USING (SELECT DISTINCT LTRIM(RTRIM(Nombre)) AS Nombre FROM #tipo WHERE NULLIF(LTRIM(RTRIM(Nombre)), N'') IS NOT NULL) AS s
               ON d.Nombre = s.Nombre
            WHEN NOT MATCHED BY TARGET THEN INSERT (Nombre) VALUES (s.Nombre)
            OUTPUT @tablaTipo, $action INTO @acciones (Tabla, Accion);

        COMMIT;

        UPDATE b
        SET FilasLeidas       = CASE WHEN b.BitacoraID = @bTipo THEN @tipoLeidas ELSE @leidas END,
            FilasRechazadas   = CASE WHEN b.BitacoraID = @bTipo THEN @tipoRechazadas ELSE @rechazadas END,
            FilasInsertadas   = (SELECT COUNT(*) FROM @acciones AS a WHERE a.Tabla = b.TablaDestino AND a.Accion = N'INSERT'),
            FilasActualizadas = (SELECT COUNT(*) FROM @acciones AS a WHERE a.Tabla = b.TablaDestino AND a.Accion = N'UPDATE'),
            Estado            = CASE WHEN (CASE WHEN b.BitacoraID = @bTipo THEN @tipoRechazadas ELSE @rechazadas END) > 0
                                     THEN 'COMPLETADO_CON_OBSERVACIONES' ELSE 'COMPLETADO' END,
            FechaFin          = SYSDATETIME()
        FROM dbo.BitacoraCargaData AS b
        WHERE b.BitacoraID IN (@bProv, @bCan, @bTipo);

        SELECT TablaDestino, Estado, FilasLeidas, FilasInsertadas, FilasActualizadas, FilasRechazadas
        FROM dbo.BitacoraCargaData WHERE BitacoraID IN (@bProv, @bCan, @bTipo) ORDER BY BitacoraID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        UPDATE dbo.BitacoraCargaData
        SET Estado = 'ERROR', MensajeError = ERROR_MESSAGE(), NumeroError = ERROR_NUMBER(), LineaError = ERROR_LINE(),
            ProcedimientoError = ERROR_PROCEDURE(), FechaFin = SYSDATETIME()
        WHERE BitacoraID IN (@bProv, @bCan, @bTipo);
        THROW;
    END CATCH
END
GO
PRINT N'Creado o actualizado dbo.sp_catalogosEtl';
GO

PRINT N'==> 40_catalogos_definitivas: OK';
GO
