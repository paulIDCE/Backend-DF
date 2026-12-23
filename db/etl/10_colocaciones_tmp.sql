/* =====================================================================================
   ETL RStudio · Fase 1 · 10 — Colocaciones a Tmp: dbo.TmpColocaciones y dbo.sp_colocaciones

   TmpColocaciones tiene la forma de colocaciones.rds, en largo como viene, sin `fec`, `mes` ni
   `year` (son siempre iguales a Periodo). `fecha` es el Periodo del .rds (día 1 del mes) y
   `FechaID` lo calcula R igual que dbo.fn_fechaid(EOMONTH(fecha)). Los textos se guardan tal cual
   (también 'NA', '#N/D', '99'): la validación los marca y la etapa B decide.

   dbo.sp_colocaciones, opciones de la etapa A:
     'T'   vacía TmpColocaciones.
     'V'   valida y escribe en ObservacionesCargaTmp (Origen 'SQL'); requiere @i_loteCarga.
           Devuelve el resumen por severidad y tipo. MES_INCOMPLETO es ERROR cuando un sector que
           estaba el mes anterior no trae ninguna entidad (el MERGE de la etapa B lo borraría).
     'BD'  filas con la clave (FechaID, cod_can, RUC, name_credito) repetida, para revisarlas.
     'R'   cuadre por mes: filas y sumas de VENCER, DEVENGA, VENCIDA y TOTAL.
   Etapa B (fase 3):
     'C'   llena Provincia, Canton y TipoCredito con lo que falta, desde toda la Tmp y aplicando
           CorreccionGeografica (dbo.sp_catalogosEtl, en 40_catalogos_definitivas.sql). Deja una
           fila por catálogo en BitacoraCargaData.
   Etapa B (fase 4):
     'M'   MERGE de la Tmp a dbo.colocaciones, por la clave (FechaID, IFIID, CantonID, TipoCreditoID).
           La Tmp es del último lote del proceso; si @i_loteCarga viene, debe ser ese. No se ejecuta
           si el lote no terminó (sin RESUMEN_CARGA) o tiene observaciones ERROR en los meses a
           cargar. Corrige el cantón con fnGeoCorregido; las filas sin Ifi, Canton o TipoCredito se
           rechazan (no se insertan con NULL) y las claves repetidas se suman. Borra solo dentro de
           los meses de la carga. Deja una fila en BitacoraCargaData y la devuelve; TotalOrigen es
           la suma de TOTAL en la Tmp (con las rechazadas) y TotalDestino la de colocaciones.
   @i_fechaid limita 'V', 'BD', 'R' y 'M' a un mes (NULL = todos). @i_archivoOrigen, @i_fechaArchivo y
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
IF OBJECT_ID(N'dbo.TmpColocaciones') IS NULL
BEGIN
    CREATE TABLE dbo.TmpColocaciones (
        fecha        date           NULL,
        FechaID      int            NULL,
        cod_pro      varchar(10)    NULL,
        cod_can      varchar(10)    NULL,
        name_pro     nvarchar(100)  NULL,
        name_cant    nvarchar(100)  NULL,
        hc_prov      varchar(20)    NULL,
        hc_cant      varchar(60)    NULL,
        RUC          varchar(20)    NULL,
        name_efi     nvarchar(150)  NULL,
        Tamanio      nvarchar(60)   NULL,
        Sector       nvarchar(80)   NULL,
        name_credito nvarchar(40)   NULL,
        VENCER       decimal(19, 4) NULL,
        DEVENGA      decimal(19, 4) NULL,
        VENCIDA      decimal(19, 4) NULL,
        TOTAL        decimal(19, 4) NULL
    ) WITH (DATA_COMPRESSION = PAGE);
    PRINT N'Creada dbo.TmpColocaciones';
END
GO

/* ---------- 2. Procedimiento ---------- */
CREATE OR ALTER PROCEDURE dbo.sp_colocaciones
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

    DECLARE @proceso varchar(30) = 'COLOCACIONES',
            @usuario sysname     = ORIGINAL_LOGIN(),
            @msg     nvarchar(2048);

    BEGIN TRY
        /* ---------- T: vaciar ---------- */
        IF @i_opcion = 'T'
        BEGIN
            TRUNCATE TABLE dbo.TmpColocaciones;
            RETURN;
        END

        /* ---------- C: catálogos (etapa B) ---------- */
        IF @i_opcion = 'C'
        BEGIN
            IF OBJECT_ID(N'dbo.sp_catalogosEtl') IS NULL
                THROW 50112, N'sp_colocaciones C: falta ejecutar 40_catalogos_definitivas.sql.', 1;

            SELECT cod_pro, cod_can, name_pro AS nom_pro, name_cant AS nom_can, hc_prov AS mapa_pro, hc_cant AS mapa_can,
                   COUNT(*) AS Filas
            INTO #geo
            FROM dbo.TmpColocaciones
            GROUP BY cod_pro, cod_can, name_pro, name_cant, hc_prov, hc_cant;

            SELECT name_credito AS Nombre, COUNT(*) AS Filas
            INTO #tipo
            FROM dbo.TmpColocaciones
            GROUP BY name_credito;

            EXEC dbo.sp_catalogosEtl @i_proceso = @proceso, @i_loteCarga = @i_loteCarga;
            RETURN;
        END

        /* ---------- M: MERGE a dbo.colocaciones (etapa B) ---------- */
        IF @i_opcion = 'M'
        BEGIN
            IF OBJECT_ID(N'dbo.colocaciones') IS NULL
                THROW 50113, N'sp_colocaciones M: falta ejecutar 40_catalogos_definitivas.sql.', 1;

            DECLARE @lote uniqueidentifier, @bitacora int, @desde int, @hasta int, @leidas int, @rechazadas int,
                    @avisos int, @totalOrigen decimal(38, 4), @totalDestino decimal(38, 4);
            DECLARE @acciones TABLE (Accion nvarchar(10) NOT NULL);

            -- 'T' vacía la Tmp en cada carga: lo que tiene es del último lote del proceso.
            SELECT TOP (1) @lote = LoteCarga FROM dbo.ObservacionesCargaTmp
            WHERE Proceso = @proceso ORDER BY FechaRegistro DESC, ObservacionID DESC;

            INSERT INTO dbo.BitacoraCargaData (LoteCarga, Proceso, TablaDestino, Usuario) VALUES (@lote, @proceso, N'colocaciones', @usuario);
            SET @bitacora = SCOPE_IDENTITY();

            BEGIN TRY
                IF @lote IS NULL
                    THROW 50114, N'sp_colocaciones M: no hay ningún lote de la etapa A; ejecutar etl_colocaciones.R.', 1;
                IF @i_loteCarga IS NOT NULL AND @i_loteCarga <> @lote
                BEGIN
                    SET @msg = CONCAT(N'sp_colocaciones M: la Tmp tiene el lote ', @lote, N', no el ', @i_loteCarga, N'.');
                    THROW 50115, @msg, 1;
                END
                IF NOT EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'RESUMEN_CARGA')
                    THROW 50116, N'sp_colocaciones M: el último lote no terminó (no tiene RESUMEN_CARGA); repetir la etapa A.', 1;

                SELECT DISTINCT FechaID INTO #meses
                FROM dbo.TmpColocaciones WHERE FechaID IS NOT NULL AND (@i_fechaid IS NULL OR FechaID = @i_fechaid);
                IF NOT EXISTS (SELECT 1 FROM #meses)
                    THROW 50117, N'sp_colocaciones M: la Tmp no tiene filas en el mes pedido.', 1;
                SELECT @desde = MIN(FechaID), @hasta = MAX(FechaID) FROM #meses;

                -- Regla entre etapas. RESUMEN_CARGA es ERROR si hubo algún ERROR: no cuenta por sí mismo,
                -- para poder cargar los meses sanos con @i_fechaid.
                IF EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp AS o
                           WHERE o.LoteCarga = @lote AND o.Severidad = 'ERROR' AND o.Tipo <> 'RESUMEN_CARGA'
                             AND (o.FechaID IS NULL OR o.FechaID IN (SELECT FechaID FROM #meses)))
                BEGIN
                    SELECT @msg = LEFT(CONCAT(N'sp_colocaciones M: el lote tiene observaciones ERROR en los meses a cargar: ',
                                              STRING_AGG(CAST(CONCAT(o.Tipo, N' ', o.FechaID) AS nvarchar(max)), N', ')), 2000)
                    FROM (SELECT DISTINCT Tipo, FechaID FROM dbo.ObservacionesCargaTmp
                          WHERE LoteCarga = @lote AND Severidad = 'ERROR' AND Tipo <> 'RESUMEN_CARGA'
                            AND (FechaID IS NULL OR FechaID IN (SELECT FechaID FROM #meses))) AS o;
                    THROW 50118, @msg, 1;
                END
                SELECT @avisos = COUNT(*) FROM dbo.ObservacionesCargaTmp
                WHERE LoteCarga = @lote AND Severidad = 'AVISO' AND (FechaID IS NULL OR FechaID IN (SELECT FechaID FROM #meses));

                SELECT DISTINCT cod_pro, cod_can, name_cant INTO #geoTmp
                FROM dbo.TmpColocaciones WHERE FechaID IN (SELECT FechaID FROM #meses);
                SELECT g.cod_pro, g.cod_can, g.name_cant, c.CantonID
                INTO #geoId
                FROM #geoTmp AS g
                CROSS APPLY dbo.fnGeoCorregido(@proceso, g.cod_pro, g.cod_can, g.name_cant) AS f
                LEFT JOIN dbo.Canton AS c ON c.CantonID = f.CantonID AND c.ProvinciaID = f.ProvinciaID;

                -- Las filas sin entidad, cantón o tipo en los catálogos no entran: se cuentan como rechazadas.
                SELECT t.FechaID, i.IFIID, g.CantonID, tc.TipoCreditoID, t.VENCER, t.DEVENGA, t.VENCIDA, t.TOTAL,
                       CASE WHEN i.IFIID IS NULL OR g.CantonID IS NULL OR tc.TipoCreditoID IS NULL
                                 OR t.VENCER IS NULL OR t.DEVENGA IS NULL OR t.VENCIDA IS NULL OR t.TOTAL IS NULL
                            THEN 1 ELSE 0 END AS Rechazada
                INTO #m
                FROM dbo.TmpColocaciones AS t
                LEFT JOIN #geoId AS g ON g.cod_pro = t.cod_pro AND g.cod_can = t.cod_can
                                     AND (g.name_cant = t.name_cant OR (g.name_cant IS NULL AND t.name_cant IS NULL))
                LEFT JOIN dbo.Ifi AS i ON i.Ruc = t.RUC
                LEFT JOIN dbo.TipoCredito AS tc ON tc.Nombre = LTRIM(RTRIM(t.name_credito))
                WHERE t.FechaID IN (SELECT FechaID FROM #meses);

                SELECT @leidas = COUNT(*), @rechazadas = ISNULL(SUM(Rechazada), 0), @totalOrigen = SUM(TOTAL) FROM #m;

                -- Las claves repetidas (y las que coinciden tras corregir el cantón) se suman.
                SELECT FechaID, IFIID, CantonID, TipoCreditoID,
                       SUM(VENCER) AS PorVencer, SUM(DEVENGA) AS Devenga, SUM(VENCIDA) AS Vencida, SUM(TOTAL) AS Total
                INTO #src
                FROM #m WHERE Rechazada = 0
                GROUP BY FechaID, IFIID, CantonID, TipoCreditoID;

                BEGIN TRANSACTION;

                -- El destino se limita a los meses de la carga: los demás nunca se borran.
                WITH d AS (SELECT * FROM dbo.colocaciones WHERE FechaID IN (SELECT FechaID FROM #meses))
                MERGE d
                USING #src AS s
                   ON d.FechaID = s.FechaID AND d.IFIID = s.IFIID AND d.CantonID = s.CantonID AND d.TipoCreditoID = s.TipoCreditoID
                WHEN MATCHED AND EXISTS (SELECT s.PorVencer, s.Devenga, s.Vencida, s.Total
                                         EXCEPT SELECT d.PorVencer, d.Devenga, d.Vencida, d.Total) THEN
                    UPDATE SET PorVencer = s.PorVencer, Devenga = s.Devenga, Vencida = s.Vencida, Total = s.Total
                WHEN NOT MATCHED BY TARGET THEN
                    INSERT (FechaID, IFIID, CantonID, TipoCreditoID, PorVencer, Devenga, Vencida, Total)
                    VALUES (s.FechaID, s.IFIID, s.CantonID, s.TipoCreditoID, s.PorVencer, s.Devenga, s.Vencida, s.Total)
                WHEN NOT MATCHED BY SOURCE THEN DELETE
                OUTPUT $action INTO @acciones (Accion);

                COMMIT;

                SELECT @totalDestino = SUM(Total) FROM dbo.colocaciones WHERE FechaID IN (SELECT FechaID FROM #meses);

                UPDATE dbo.BitacoraCargaData
                SET DesdeFechaID = @desde, HastaFechaID = @hasta, FilasLeidas = @leidas, FilasRechazadas = @rechazadas,
                    FilasInsertadas   = (SELECT COUNT(*) FROM @acciones WHERE Accion = N'INSERT'),
                    FilasActualizadas = (SELECT COUNT(*) FROM @acciones WHERE Accion = N'UPDATE'),
                    FilasEliminadas   = (SELECT COUNT(*) FROM @acciones WHERE Accion = N'DELETE'),
                    TotalOrigen = @totalOrigen, TotalDestino = @totalDestino,
                    Estado = CASE WHEN @rechazadas > 0 OR @avisos > 0 THEN 'COMPLETADO_CON_OBSERVACIONES' ELSE 'COMPLETADO' END,
                    FechaFin = SYSDATETIME()
                WHERE BitacoraID = @bitacora;
            END TRY
            BEGIN CATCH
                IF @@TRANCOUNT > 0 ROLLBACK;
                UPDATE dbo.BitacoraCargaData
                SET DesdeFechaID = @desde, HastaFechaID = @hasta, Estado = 'ERROR', MensajeError = ERROR_MESSAGE(),
                    NumeroError = ERROR_NUMBER(), LineaError = ERROR_LINE(), ProcedimientoError = ERROR_PROCEDURE(), FechaFin = SYSDATETIME()
                WHERE BitacoraID = @bitacora;
                THROW;
            END CATCH

            SELECT TablaDestino, Estado, LoteCarga, DesdeFechaID, HastaFechaID, FilasLeidas, FilasInsertadas, FilasActualizadas,
                   FilasEliminadas, FilasRechazadas, TotalOrigen, TotalDestino
            FROM dbo.BitacoraCargaData WHERE BitacoraID = @bitacora;
            RETURN;
        END

        /* ---------- BD: claves repetidas ---------- */
        IF @i_opcion = 'BD'
        BEGIN
            WITH t AS (
                SELECT *, COUNT(*) OVER (PARTITION BY FechaID, cod_can, RUC, name_credito) AS Repeticiones
                FROM dbo.TmpColocaciones
                WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            )
            SELECT * FROM t WHERE Repeticiones > 1
            ORDER BY FechaID, RUC, cod_can, name_credito;
            RETURN;
        END

        /* ---------- R: cuadre por mes ---------- */
        IF @i_opcion = 'R'
        BEGIN
            SELECT FechaID, MIN(fecha) AS fecha, COUNT(*) AS Filas,
                   SUM(VENCER) AS VENCER, SUM(DEVENGA) AS DEVENGA, SUM(VENCIDA) AS VENCIDA, SUM(TOTAL) AS TOTAL
            FROM dbo.TmpColocaciones
            WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid
            GROUP BY FechaID
            ORDER BY FechaID;
            RETURN;
        END

        /* ---------- V: validar ---------- */
        IF @i_opcion = 'V'
        BEGIN
            IF @i_loteCarga IS NULL
                THROW 50110, N'sp_colocaciones V: falta @i_loteCarga.', 1;

            DECLARE @obs TABLE (
                FechaID int NULL, Tipo varchar(40) NOT NULL, Severidad varchar(10) NOT NULL,
                Clave nvarchar(400) NULL, Detalle nvarchar(1000) NULL, Filas int NULL,
                ValorControl decimal(38, 4) NULL, Accion nvarchar(400) NULL);

            SELECT * INTO #t FROM dbo.TmpColocaciones WHERE @i_fechaid IS NULL OR FechaID = @i_fechaid;

            -- Campos obligatorios vacíos: ese mes no puede pasar a la etapa B.
            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CAMPO_VACIO', 'ERROR',
                   N'Filas sin fecha, cantón, provincia, RUC, tipo de crédito o algún monto', COUNT(*), SUM(TOTAL),
                   N'Corregir el .rds y repetir la carga'
            FROM #t
            WHERE fecha IS NULL OR FechaID IS NULL OR NULLIF(LTRIM(cod_pro), '') IS NULL OR NULLIF(LTRIM(cod_can), '') IS NULL
               OR NULLIF(LTRIM(RUC), '') IS NULL OR NULLIF(LTRIM(name_credito), '') IS NULL
               OR VENCER IS NULL OR DEVENGA IS NULL OR VENCIDA IS NULL OR TOTAL IS NULL
            GROUP BY FechaID;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'CLAVE_DUPLICADA', 'AVISO',
                   CONCAT(N'RUC=', RUC, N'; cod_can=', cod_can, N'; credito=', name_credito),
                   CONCAT(N'La misma entidad, cantón y tipo de crédito aparece ', COUNT(*), N' veces en el mes'),
                   COUNT(*), SUM(TOTAL), N'En el MERGE se suman'
            FROM #t
            GROUP BY FechaID, RUC, cod_can, name_credito
            HAVING COUNT(*) > 1;

            INSERT INTO @obs (FechaID, Tipo, Severidad, Detalle, Filas, ValorControl, Accion)
            SELECT FechaID, 'TOTAL_NO_CUADRA', 'AVISO',
                   N'TOTAL distinto de VENCER + DEVENGA + VENCIDA (más de 0,01); ValorControl = suma de las diferencias absolutas',
                   COUNT(*), SUM(ABS(TOTAL - (VENCER + DEVENGA + VENCIDA))), N'Se carga TOTAL tal como viene'
            FROM #t
            WHERE ABS(TOTAL - (VENCER + DEVENGA + VENCIDA)) > 0.01
            GROUP BY FechaID;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'PROVINCIA_INVALIDA', 'AVISO', CONCAT(N'cod_pro=', cod_pro),
                   CONCAT(N'Provincia fuera de 01-24: ', MIN(name_pro)), COUNT(*), SUM(TOTAL),
                   N'Etapa B: decidir si se rechaza o se asigna a una provincia'
            FROM #t
            WHERE cod_pro NOT LIKE '[0-2][0-9]' OR cod_pro NOT BETWEEN '01' AND '24'
            GROUP BY cod_pro;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CANTON_INVALIDO', 'AVISO', CONCAT(N'cod_pro=', cod_pro, N'; cod_can=', cod_can),
                   CONCAT(N'Código de cantón que no es de 4 dígitos o no empieza por su provincia: ', MIN(name_cant)),
                   COUNT(*), SUM(TOTAL), N'Etapa B: tabla de corrección o arreglo en el R de origen'
            FROM #t
            WHERE cod_can NOT LIKE '[0-9][0-9][0-9][0-9]' OR LEFT(cod_can, 2) <> cod_pro
            GROUP BY cod_pro, cod_can;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'CANTON_VARIOS_NOMBRES', 'AVISO', CONCAT(N'cod_can=', n.cod_can),
                   LEFT(CONCAT(N'Nombres: ', STRING_AGG(CAST(n.name_cant AS nvarchar(max)), N' | ')), 1000),
                   SUM(n.Filas), SUM(n.Total), N'Etapa B: elegir el nombre oficial del cantón'
            FROM (SELECT cod_can, name_cant, COUNT(*) AS Filas, SUM(TOTAL) AS Total FROM #t GROUP BY cod_can, name_cant) AS n
            WHERE n.cod_can IN (SELECT cod_can FROM #t GROUP BY cod_can HAVING COUNT(DISTINCT name_cant) > 1)
            GROUP BY n.cod_can;

            INSERT INTO @obs (Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
            SELECT 'MAPA_REPETIDO', 'AVISO', CONCAT(N'hc_cant=', m.hc_cant),
                   LEFT(CONCAT(N'Código de mapa usado por los cantones: ', STRING_AGG(CAST(m.cod_can AS nvarchar(max)), N', ')), 1000),
                   SUM(m.Filas), SUM(m.Total), N'Etapa B: corregir el código de mapa'
            FROM (SELECT hc_cant, cod_can, COUNT(*) AS Filas, SUM(TOTAL) AS Total FROM #t GROUP BY hc_cant, cod_can) AS m
            WHERE m.hc_cant IN (SELECT hc_cant FROM #t GROUP BY hc_cant HAVING COUNT(DISTINCT cod_can) > 1)
            GROUP BY m.hc_cant
            UNION ALL
            SELECT 'MAPA_REPETIDO', 'AVISO', CONCAT(N'hc_prov=', m.hc_prov),
                   LEFT(CONCAT(N'Código de mapa usado por las provincias: ', STRING_AGG(CAST(m.cod_pro AS nvarchar(max)), N', ')), 1000),
                   SUM(m.Filas), SUM(m.Total), N'Etapa B: corregir el código de mapa'
            FROM (SELECT hc_prov, cod_pro, COUNT(*) AS Filas, SUM(TOTAL) AS Total FROM #t GROUP BY hc_prov, cod_pro) AS m
            WHERE m.hc_prov IN (SELECT hc_prov FROM #t GROUP BY hc_prov HAVING COUNT(DISTINCT cod_pro) > 1)
            GROUP BY m.hc_prov;

            -- Sobre toda la Tmp (no solo @i_fechaid), para comparar con el mes anterior.
            WITH n AS (
                SELECT FechaID, Sector, COUNT(DISTINCT RUC) AS Entidades, COUNT(*) AS Filas, SUM(TOTAL) AS Total
                FROM dbo.TmpColocaciones GROUP BY FechaID, Sector
            ), g AS (
                SELECT m.FechaID, s.Sector, ISNULL(n.Entidades, 0) AS Entidades, ISNULL(n.Filas, 0) AS Filas, n.Total,
                       LAG(ISNULL(n.Entidades, 0)) OVER (PARTITION BY s.Sector ORDER BY m.FechaID) AS Anterior
                FROM (SELECT DISTINCT FechaID FROM dbo.TmpColocaciones) AS m
                CROSS JOIN (SELECT DISTINCT Sector FROM dbo.TmpColocaciones) AS s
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
                   CONCAT(MIN(t.name_efi), N' (', MIN(t.Tamanio), N'), meses ', COUNT(DISTINCT t.FechaID)),
                   COUNT(*), SUM(t.TOTAL), N'Etapa B: insertar en Ifi o rechazar (decisión pendiente)'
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

        SET @msg = CONCAT(N'sp_colocaciones: opción no válida ''', @i_opcion, N''' (T, V, BD, R, C, M).');
        THROW 50111, @msg, 1;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        -- Los errores de la etapa B ('C', 'M') ya quedaron en BitacoraCargaData.
        IF @i_loteCarga IS NOT NULL AND @i_opcion NOT IN ('C', 'M')
            INSERT INTO dbo.ObservacionesCargaTmp (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen, Tipo, Severidad, Detalle, Accion, Usuario)
            VALUES (@i_loteCarga, @proceso, @i_archivoOrigen, @i_fechaArchivo, @i_hashArchivo, @i_fechaid, 'SQL', 'ERROR_VALIDACION', 'ERROR',
                    LEFT(CONCAT(N'sp_colocaciones ', @i_opcion, N': ', ERROR_MESSAGE(), N' (línea ', ERROR_LINE(), N')'), 1000),
                    N'Carga detenida; corregir y repetir', @usuario);
        THROW;
    END CATCH
END
GO
PRINT N'Creado o actualizado dbo.sp_colocaciones';
GO

/* ---------- 3. Permisos del rol del ETL ---------- */
GRANT SELECT, INSERT ON dbo.TmpColocaciones TO etl_carga;
GRANT EXECUTE        ON dbo.sp_colocaciones TO etl_carga;
GO

PRINT N'==> 10_colocaciones_tmp: OK';
GO
