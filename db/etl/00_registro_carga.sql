/* =====================================================================================
   ETL RStudio · Fase 0 · 00 — Tablas de registro de las cargas

   Los cinco ETL de los .rds (colocaciones, captaciones, base_sis cuentas, base_sis indicadores,
   base_sector) dejan su rastro en dos tablas, una por etapa:

     - dbo.ObservacionesCargaTmp (etapa A, del .rds a la Tmp*): una fila RESUMEN_CARGA por
       ejecución y una fila por cada novedad o error. La escriben el script R (Origen 'R') y la
       opción 'V' de cada sp_<proceso> (Origen 'SQL'). No se vacía entre cargas.
     - dbo.BitacoraCargaData (etapa B, de la Tmp* a las tablas definitivas): una fila por proceso
       y ejecución de la opción 'M' (MERGE), con su estado, conteos y el error si lo hubo.

   LoteCarga une las dos: lo genera R al empezar la etapa A y la opción 'M' lo recibe.

   Severidad ERROR en ObservacionesCargaTmp = ese mes (FechaID) o, si FechaID es NULL, la carga
   completa no debe pasar a la etapa B.

   Idempotente. No toca ninguna tabla que use la API.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

/* ---------- 1. Etapa A: ObservacionesCargaTmp ---------- */
IF OBJECT_ID(N'dbo.ObservacionesCargaTmp') IS NULL
BEGIN
    CREATE TABLE dbo.ObservacionesCargaTmp (
        ObservacionID int              IDENTITY(1, 1) NOT NULL,
        LoteCarga     uniqueidentifier NOT NULL,
        Proceso       varchar(30)      NOT NULL,
        ArchivoOrigen nvarchar(260)    NULL,
        FechaArchivo  datetime2(0)     NULL,
        HashArchivo   varchar(64)      NULL,      -- SHA-256 en hexadecimal
        FechaID       int              NULL,      -- NULL = afecta a todo el archivo
        Origen        varchar(10)      NOT NULL,
        Tipo          varchar(40)      NOT NULL,
        Severidad     varchar(10)      NOT NULL,
        Clave         nvarchar(400)    NULL,
        Detalle       nvarchar(1000)   NULL,
        Filas         int              NULL,
        ValorControl  decimal(38, 4)   NULL,
        Accion        nvarchar(400)    NULL,
        Usuario       sysname          NOT NULL CONSTRAINT DF_ObservacionesCargaTmp_Usuario DEFAULT (SUSER_SNAME()),
        FechaRegistro datetime2(3)     NOT NULL CONSTRAINT DF_ObservacionesCargaTmp_Fecha   DEFAULT (SYSDATETIME()),
        CONSTRAINT PK_ObservacionesCargaTmp PRIMARY KEY CLUSTERED (ObservacionID),
        CONSTRAINT CK_ObservacionesCargaTmp_Proceso
            CHECK (Proceso IN ('COLOCACIONES', 'CAPTACIONES', 'BASESIS', 'BASESIS_INDICADORES', 'BASESECTOR')),
        CONSTRAINT CK_ObservacionesCargaTmp_Origen    CHECK (Origen IN ('R', 'SQL')),
        CONSTRAINT CK_ObservacionesCargaTmp_Severidad CHECK (Severidad IN ('INFO', 'AVISO', 'ERROR')),
        CONSTRAINT CK_ObservacionesCargaTmp_Filas     CHECK (Filas IS NULL OR Filas >= 0)
    );
    PRINT N'Creada dbo.ObservacionesCargaTmp';
END
GO

-- La regla entre etapas busca los ERROR del último lote de un proceso.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.ObservacionesCargaTmp') AND name = N'IX_ObservacionesCargaTmp_Lote')
    CREATE NONCLUSTERED INDEX IX_ObservacionesCargaTmp_Lote
        ON dbo.ObservacionesCargaTmp (LoteCarga, Severidad, FechaID)
        INCLUDE (Tipo, Filas);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.ObservacionesCargaTmp') AND name = N'IX_ObservacionesCargaTmp_Proceso')
    CREATE NONCLUSTERED INDEX IX_ObservacionesCargaTmp_Proceso
        ON dbo.ObservacionesCargaTmp (Proceso, FechaRegistro DESC)
        INCLUDE (LoteCarga, Tipo, Severidad);
GO

/* ---------- 2. Etapa B: BitacoraCargaData ---------- */
IF OBJECT_ID(N'dbo.BitacoraCargaData') IS NULL
BEGIN
    CREATE TABLE dbo.BitacoraCargaData (
        BitacoraID         int              IDENTITY(1, 1) NOT NULL,
        LoteCarga          uniqueidentifier NULL,     -- NULL si 'M' se rechaza antes de saber el lote
        Proceso            varchar(30)      NOT NULL,
        TablaDestino       sysname          NOT NULL,
        DesdeFechaID       int              NULL,
        HastaFechaID       int              NULL,
        FilasLeidas        int              NOT NULL CONSTRAINT DF_BitacoraCargaData_Leidas       DEFAULT (0),
        FilasInsertadas    int              NOT NULL CONSTRAINT DF_BitacoraCargaData_Insertadas   DEFAULT (0),
        FilasActualizadas  int              NOT NULL CONSTRAINT DF_BitacoraCargaData_Actualizadas DEFAULT (0),
        FilasEliminadas    int              NOT NULL CONSTRAINT DF_BitacoraCargaData_Eliminadas   DEFAULT (0),
        FilasRechazadas    int              NOT NULL CONSTRAINT DF_BitacoraCargaData_Rechazadas   DEFAULT (0),
        TotalOrigen        decimal(38, 4)   NULL,
        TotalDestino       decimal(38, 4)   NULL,
        Estado             varchar(30)      NOT NULL CONSTRAINT DF_BitacoraCargaData_Estado DEFAULT ('EN_PROCESO'),
        MensajeError       nvarchar(max)    NULL,
        NumeroError        int              NULL,
        LineaError         int              NULL,
        ProcedimientoError sysname          NULL,
        Usuario            sysname          NOT NULL CONSTRAINT DF_BitacoraCargaData_Usuario DEFAULT (SUSER_SNAME()),
        Equipo             nvarchar(128)    NULL     CONSTRAINT DF_BitacoraCargaData_Equipo  DEFAULT (HOST_NAME()),
        FechaInicio        datetime2(3)     NOT NULL CONSTRAINT DF_BitacoraCargaData_Inicio  DEFAULT (SYSDATETIME()),
        FechaFin           datetime2(3)     NULL,
        DuracionSeg        AS (DATEDIFF(second, FechaInicio, FechaFin)),
        CONSTRAINT PK_BitacoraCargaData PRIMARY KEY CLUSTERED (BitacoraID),
        CONSTRAINT CK_BitacoraCargaData_Proceso
            CHECK (Proceso IN ('COLOCACIONES', 'CAPTACIONES', 'BASESIS', 'BASESIS_INDICADORES', 'BASESECTOR')),
        CONSTRAINT CK_BitacoraCargaData_Estado
            CHECK (Estado IN ('EN_PROCESO', 'COMPLETADO', 'COMPLETADO_CON_OBSERVACIONES', 'ERROR')),
        CONSTRAINT CK_BitacoraCargaData_Rango  CHECK (HastaFechaID >= DesdeFechaID),
        CONSTRAINT CK_BitacoraCargaData_Fechas CHECK (FechaFin >= FechaInicio),
        CONSTRAINT CK_BitacoraCargaData_Filas
            CHECK (FilasLeidas >= 0 AND FilasInsertadas >= 0 AND FilasActualizadas >= 0
                   AND FilasEliminadas >= 0 AND FilasRechazadas >= 0)
    );
    PRINT N'Creada dbo.BitacoraCargaData';
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.BitacoraCargaData') AND name = N'IX_BitacoraCargaData_Proceso')
    CREATE NONCLUSTERED INDEX IX_BitacoraCargaData_Proceso
        ON dbo.BitacoraCargaData (Proceso, FechaInicio DESC)
        INCLUDE (Estado, LoteCarga);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.BitacoraCargaData') AND name = N'IX_BitacoraCargaData_Lote')
    CREATE NONCLUSTERED INDEX IX_BitacoraCargaData_Lote
        ON dbo.BitacoraCargaData (LoteCarga);
GO

PRINT N'==> 00_registro_carga: OK';
GO
