/* =====================================================================================
   Benchmark de costos — DataFinanciera / idce_bco_coop

   Cómo correrlo (SSMS):
   1. Parte A: solo lectura, sobre la base real. No cambia nada.
   2. Partes B a E: SOLO sobre una copia llamada idce_bco_coop_bench. Crean, deshabilitan y
      borran índices y vacían cachés. Hay una guarda que las anula en cualquier otra base.
      Restaura la copia antes (plantilla comentada abajo).
   3. Activa "Discard results after execution" (Query Options > Results > Grid): así no se mide
      el pintado de filas en SSMS. Los resultados de las partes A y E sí hacen falta: ejecútalas
      aparte, con el descarte desactivado.
   4. Devuelve los resultados de A y E.

   Tres cosas que difieren del pedido original, con su motivo:
   - El índice pedido (FechaID, IFIID, CuentaID) YA EXISTE: es la PK clustered PK_B11Seps. No se
     puede medir "sin" él: la vista indexada api.vSaldoAgregado depende de B11 y su ETL también.
     Se comparan en su lugar: (F1) estado actual, (F2) sin IX_B11_IFIID_Cuenta_Fecha y
     (F3) con un candidato real, (FechaID, CuentaID) INCLUDE (IFIID, Saldo).
   - Los SPs de api no reciben corte ni ventana: siempre leen toda la historia de la entidad o
     del sector. "Último corte" y "12 cortes" solo se pueden medir en las consultas de n8n (#n8n).
   - dbo.sp_etl_bce NO se ejecuta: borra y carga datos. dbo.AplicarOperacionesTiempo se mide
     anidado (exige #base del llamador). Para el ETL, anota el tiempo de la próxima carga real.

   Plantilla de copia (ajusta rutas y nombres lógicos con RESTORE FILELISTONLY):
     BACKUP DATABASE idce_bco_coop TO DISK = N'C:\SQLData\bench.bak' WITH COPY_ONLY, COMPRESSION;
     RESTORE DATABASE idce_bco_coop_bench FROM DISK = N'C:\SQLData\bench.bak'
       WITH MOVE N'idce_bco_coop'     TO N'C:\SQLData\idce_bco_coop_bench.mdf',
            MOVE N'idce_bco_coop_Log' TO N'C:\SQLData\idce_bco_coop_bench.ldf';
   ===================================================================================== */

/* =====================================================================================
   PARTE A — Solo lectura sobre la base real: tamaños, memoria, uso real e historial
   ===================================================================================== */
USE idce_bco_coop;
GO

-- A1. Tamaño real por índice (el MCP no tiene permiso para verlo).
SELECT s.name AS esquema, o.name AS objeto, i.name AS indice, i.type_desc AS tipo,
       SUM(ps.row_count) AS filas, SUM(ps.used_page_count) * 8 / 1024 AS mb,
       MAX(pa.data_compression_desc) AS compresion
FROM sys.dm_db_partition_stats ps
JOIN sys.indexes i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
JOIN sys.objects o ON o.object_id = ps.object_id
JOIN sys.schemas s ON s.schema_id = o.schema_id
JOIN sys.partitions pa ON pa.partition_id = ps.partition_id
WHERE o.is_ms_shipped = 0
GROUP BY s.name, o.name, i.name, i.type_desc
ORDER BY mb DESC;

-- A2. Memoria que ocupa cada índice en el buffer pool: alimenta el término "memoria / 3" del
--     cobro serverless. Córrela después de un día de uso normal.
SELECT o.name AS objeto, i.name AS indice, COUNT_BIG(*) * 8 / 1024 AS mb_en_memoria
FROM sys.dm_os_buffer_descriptors bd
JOIN sys.allocation_units au ON au.allocation_unit_id = bd.allocation_unit_id
JOIN sys.partitions p ON p.hobt_id = au.container_id
JOIN sys.indexes i ON i.object_id = p.object_id AND i.index_id = p.index_id
JOIN sys.objects o ON o.object_id = i.object_id
WHERE bd.database_id = DB_ID() AND o.is_ms_shipped = 0
GROUP BY o.name, i.name
ORDER BY mb_en_memoria DESC;

SELECT COUNT_BIG(*) * 8 / 1024 AS mb_en_memoria_total_bd
FROM sys.dm_os_buffer_descriptors WHERE database_id = DB_ID();

-- A3. Uso real de los índices desde el último arranque de la instancia.
SELECT (SELECT sqlserver_start_time FROM sys.dm_os_sys_info) AS arranque,
       o.name AS tabla, i.name AS indice, u.user_seeks, u.user_scans, u.user_lookups, u.user_updates,
       u.last_user_seek, u.last_user_scan
FROM sys.dm_db_index_usage_stats u
JOIN sys.indexes i ON i.object_id = u.object_id AND i.index_id = u.index_id
JOIN sys.objects o ON o.object_id = u.object_id
WHERE u.database_id = DB_ID() AND o.is_ms_shipped = 0
ORDER BY u.user_seeks + u.user_scans DESC;

-- A4. Query Store está activo en esta base: es uso REAL, con CPU real. Actividad por día y hora
--     (sirve también como sustituto de los logs de acceso).
SELECT CAST(i.start_time AS date) AS dia, DATEPART(hour, i.start_time) AS hora_utc,
       SUM(rs.count_executions) AS ejecuciones,
       CAST(SUM(rs.count_executions * rs.avg_cpu_time) / 1000000.0 AS decimal(12,2)) AS cpu_s,
       CAST(SUM(rs.count_executions * rs.avg_duration) / 1000000.0 AS decimal(12,2)) AS duracion_s
FROM sys.query_store_runtime_stats rs
JOIN sys.query_store_runtime_stats_interval i ON i.runtime_stats_interval_id = rs.runtime_stats_interval_id
GROUP BY CAST(i.start_time AS date), DATEPART(hour, i.start_time)
ORDER BY dia, hora_utc;

-- A5. Query Store: costo real por SP.
SELECT OBJECT_SCHEMA_NAME(q.object_id) + '.' + OBJECT_NAME(q.object_id) AS sp,
       SUM(rs.count_executions) AS ejecuciones,
       CAST(SUM(rs.count_executions * rs.avg_cpu_time) / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(12,2)) AS cpu_prom_ms,
       CAST(SUM(rs.count_executions * rs.avg_logical_io_reads) / NULLIF(SUM(rs.count_executions), 0) AS decimal(14,0)) AS lecturas_prom,
       CAST(SUM(rs.count_executions * rs.avg_duration) / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(12,2)) AS duracion_prom_ms,
       CAST(MAX(rs.max_query_max_used_memory) * 8 / 1024.0 AS decimal(12,1)) AS mem_max_mb
FROM sys.query_store_runtime_stats rs
JOIN sys.query_store_plan pl ON pl.plan_id = rs.plan_id
JOIN sys.query_store_query q ON q.query_id = pl.query_id
WHERE q.object_id <> 0
GROUP BY q.object_id
ORDER BY cpu_prom_ms DESC;

-- A6. Sesiones y logins distintos que tocaron la base (solo si hay auditoría; lo normal es que no).
SELECT login_name, host_name, program_name, COUNT(*) AS sesiones, MAX(login_time) AS ultima
FROM sys.dm_exec_sessions
WHERE is_user_process = 1
GROUP BY login_name, host_name, program_name
ORDER BY sesiones DESC;
GO

/* =====================================================================================
   PARTE B — Guarda y preparación. Todo lo que sigue solo corre en la copia.
   ===================================================================================== */
USE idce_bco_coop_bench;
GO
IF DB_NAME() <> N'idce_bco_coop_bench'
BEGIN
    RAISERROR(N'Esta parte solo corre en idce_bco_coop_bench. Se anula el resto del script.', 16, 1);
    SET NOEXEC ON;
END
GO

IF OBJECT_ID('tempdb..#res') IS NOT NULL DROP TABLE #res;
CREATE TABLE #res
(
    fase         varchar(40)   NOT NULL,
    tipo         varchar(10)   NOT NULL,
    objeto       nvarchar(200) NOT NULL,
    ejecuciones  bigint        NOT NULL,
    cpu_prom_ms  decimal(14,2) NOT NULL,
    lect_prom    decimal(18,0) NOT NULL,
    dur_prom_ms  decimal(14,2) NOT NULL
);
GO

-- Las consultas de n8n, con su texto exacto (generadas desde el workflow "Informes (determinista,
-- multi-tipo)"). n8n las manda como texto con literales: RECOMPILE imita eso con parámetros.
IF OBJECT_ID('tempdb..#n8n') IS NOT NULL DROP PROCEDURE #n8n;
GO
CREATE PROCEDURE #n8n @ifi int, @mes char(7)
AS
BEGIN
    SET NOCOUNT ON;

    -- Pares (común)
    WITH /*BENCH:Pares_1corte*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c),
s AS (SELECT b.IFIID, SUM(CASE WHEN b.CuentaID=1 THEN CAST(b.Saldo AS float) END) act, SUM(CASE WHEN b.CuentaID=3 THEN CAST(b.Saldo AS float) END) pat, SUM(CASE WHEN b.CuentaID=21 THEN CAST(b.Saldo AS float) END) dep, SUM(CASE WHEN b.CuentaID=11 THEN CAST(b.Saldo AS float) END) fd, SUM(CASE WHEN b.CuentaID IN (2101,210305,210310) THEN CAST(b.Saldo AS float) END) dep_cp, SUM(CASE WHEN b.CuentaID BETWEEN 1401 AND 1496 THEN CAST(b.Saldo AS float) END) cbruta, SUM(CASE WHEN b.CuentaID BETWEEN 1425 AND 1472 OR b.CuentaID IN (1479,1481,1483,1485,1487,1489) THEN CAST(b.Saldo AS float) END) improd, SUM(CASE WHEN b.CuentaID=1499 THEN -CAST(b.Saldo AS float) END) prov, SUM(CASE WHEN b.CuentaID=5 THEN CAST(b.Saldo AS float) WHEN b.CuentaID=4 THEN -CAST(b.Saldo AS float) END) res, SUM(CASE WHEN b.CuentaID=45 THEN CAST(b.Saldo AS float) END) gop FROM B11 b JOIN p ON b.FechaID=p.corte WHERE (b.CuentaID IN (1,3,4,5,11,21,45,1499,2101,210305,210310) OR b.CuentaID BETWEEN 1401 AND 1496) GROUP BY b.IFIID),
ind AS (SELECT d.IFIID, MAX(CASE WHEN d.IndicadorFinID=5 THEN CAST(d.Valor AS float) END) solv, MAX(CASE WHEN d.IndicadorFinID=2 THEN CAST(d.Valor AS float) END) ptp, MAX(CASE WHEN d.IndicadorFinID=4 THEN CAST(d.Valor AS float) END) ptc FROM IndicadorData d JOIN p ON d.FechaID=p.corte GROUP BY d.IFIID),
ref AS (SELECT s.act FROM s JOIN p ON s.IFIID=p.ifi),
c AS (SELECT i.IFIID, i.Nombre, s.act, s.pat, s.dep, s.fd, s.dep_cp, s.cbruta, s.improd, s.prov, s.res, s.gop, n.solv, n.ptp, n.ptc, ROW_NUMBER() OVER (ORDER BY ABS(LOG(s.act/NULLIF(ref.act,0)))) cerc FROM Ifi i JOIN p ON i.TipoEntidad=p.tipo JOIN s ON s.IFIID=i.IFIID LEFT JOIN ind n ON n.IFIID=i.IFIID CROSS JOIN ref WHERE s.act>0),
m AS (SELECT MONTH(DATEADD(day,corte,'1950-01-01')) mm, CONVERT(char(7),DATEADD(day,corte,'1950-01-01'),126) mes, ifi, tipo FROM p)
SELECT c.Nombre nombre, CASE WHEN c.IFIID=m.ifi THEN 1 ELSE 0 END es_entidad, m.mes, m.tipo tipo_ent, TRY_CAST(c.act/1e6 AS decimal(18,1)) act_mm, TRY_CAST(c.dep/1e6 AS decimal(18,1)) dep_mm, TRY_CAST(c.cbruta/1e6 AS decimal(18,1)) cartera_mm, TRY_CAST(c.improd/NULLIF(c.cbruta,0)*100 AS decimal(18,2)) moro_pct, TRY_CAST(c.prov/NULLIF(c.improd,0)*100 AS decimal(18,1)) cobert_pct, TRY_CAST(c.solv*100 AS decimal(18,2)) solv_pct, TRY_CAST(c.ptp/NULLIF(c.ptc,0)*100 AS decimal(18,1)) ptp_ptc_pct, TRY_CAST(c.ptc/NULLIF(c.act,0)*100 AS decimal(18,2)) ptc_act_pct, TRY_CAST(c.fd/NULLIF(c.dep_cp,0)*100 AS decimal(18,1)) liq_pct, TRY_CAST(c.cbruta/NULLIF(c.dep,0)*100 AS decimal(18,1)) cart_dep_pct, TRY_CAST(c.res/NULLIF(c.act,0)*1200/m.mm AS decimal(18,2)) roa_pct, TRY_CAST(c.res/NULLIF(c.pat,0)*1200/m.mm AS decimal(18,2)) roe_pct, TRY_CAST(c.gop/NULLIF(c.act,0)*1200/m.mm AS decimal(18,2)) gop_act_pct FROM c CROSS JOIN m WHERE c.cerc<=11 ORDER BY c.act DESC
    OPTION (RECOMPILE);

    -- SQL Solvencia
    WITH /*BENCH:Solvencia_13cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c),
f AS (SELECT d.FechaID FROM IndicadorData d JOIN p ON d.IFIID=p.ifi WHERE d.IndicadorFinID=5 AND d.FechaID BETWEEN p.c12 AND p.corte),
ind AS (SELECT d.FechaID, MAX(CASE WHEN d.IndicadorFinID=1 THEN d.Valor END) apr, MAX(CASE WHEN d.IndicadorFinID=2 THEN d.Valor END) ptp, MAX(CASE WHEN d.IndicadorFinID=4 THEN d.Valor END) ptc, MAX(CASE WHEN d.IndicadorFinID=5 THEN d.Valor END) solv FROM IndicadorData d JOIN p ON d.IFIID=p.ifi WHERE d.FechaID IN (SELECT FechaID FROM f) GROUP BY d.FechaID),
bal AS (SELECT b.FechaID, SUM(CASE WHEN b.CuentaID=1 THEN b.Saldo END) act, SUM(CASE WHEN b.CuentaID=3 THEN b.Saldo END) pat, SUM(CASE WHEN b.CuentaID=5 THEN b.Saldo WHEN b.CuentaID=4 THEN -b.Saldo END) res, SUM(CASE WHEN b.CuentaID BETWEEN 1401 AND 1496 THEN b.Saldo END) cbruta, SUM(CASE WHEN b.CuentaID=1499 THEN -b.Saldo END) prov, SUM(CASE WHEN b.CuentaID BETWEEN 1425 AND 1472 OR b.CuentaID IN (1479,1481,1483,1485,1487,1489) THEN b.Saldo END) improd FROM B11 b JOIN p ON b.IFIID=p.ifi WHERE b.FechaID IN (SELECT FechaID FROM f) AND (b.CuentaID IN (1,3,4,5,1499) OR b.CuentaID BETWEEN 1401 AND 1496) GROUP BY b.FechaID)
SELECT CONVERT(char(7), DATEADD(day, i.FechaID, '1950-01-01'), 126) mes, CAST(i.solv*100 AS decimal(6,2)) solv_pct, CAST(i.ptc/1e6 AS decimal(12,2)) ptc_mm, CAST(i.ptp/NULLIF(i.ptc,0)*100 AS decimal(6,1)) ptp_ptc_pct, CAST(i.apr/1e6 AS decimal(12,2)) apr_mm, CAST(i.apr/NULLIF(b.act,0)*100 AS decimal(6,1)) densidad_pct, CAST(b.act/1e6 AS decimal(12,2)) act_mm, CAST(b.pat/1e6 AS decimal(12,2)) pat_mm, CAST(b.res/1e6 AS decimal(12,2)) res_ytd_mm, CAST(b.improd/NULLIF(b.cbruta,0)*100 AS decimal(6,2)) moro_pct, CAST(b.prov/NULLIF(b.improd,0)*100 AS decimal(7,1)) cobert_pct, CAST((b.improd-b.prov)/NULLIF(i.ptc,0)*100 AS decimal(7,1)) descub_ptc_pct FROM ind i JOIN bal b ON b.FechaID=i.FechaID ORDER BY i.FechaID
    OPTION (RECOMPILE);

    -- SQL Cartera
    WITH /*BENCH:Cartera_13cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c),
m AS (SELECT * FROM (VALUES (1401,'productivo','v','o'),(1409,'productivo','v','f'),(1417,'productivo','v','e'),(1425,'productivo','n','o'),(1433,'productivo','n','f'),(1441,'productivo','n','e'),(1449,'productivo','x','o'),(1457,'productivo','x','f'),(1465,'productivo','x','e'),(149905,'productivo','p','o'),(1402,'consumo','v','o'),(1410,'consumo','v','f'),(1418,'consumo','v','e'),(1426,'consumo','n','o'),(1434,'consumo','n','f'),(1442,'consumo','n','e'),(1450,'consumo','x','o'),(1458,'consumo','x','f'),(1466,'consumo','x','e'),(149910,'consumo','p','o'),(1403,'inmobiliario','v','o'),(1411,'inmobiliario','v','f'),(1419,'inmobiliario','v','e'),(1427,'inmobiliario','n','o'),(1435,'inmobiliario','n','f'),(1443,'inmobiliario','n','e'),(1451,'inmobiliario','x','o'),(1459,'inmobiliario','x','f'),(1467,'inmobiliario','x','e'),(149915,'inmobiliario','p','o'),(1404,'microcredito','v','o'),(1412,'microcredito','v','f'),(1420,'microcredito','v','e'),(1428,'microcredito','n','o'),(1436,'microcredito','n','f'),(1444,'microcredito','n','e'),(1452,'microcredito','x','o'),(1460,'microcredito','x','f'),(1468,'microcredito','x','e'),(149920,'microcredito','p','o'),(1408,'vivienda','v','o'),(1416,'vivienda','v','f'),(1424,'vivienda','v','e'),(1432,'vivienda','n','o'),(1440,'vivienda','n','f'),(1448,'vivienda','n','e'),(1456,'vivienda','x','o'),(1464,'vivienda','x','f'),(1472,'vivienda','x','e'),(149940,'vivienda','p','o'),(1473,'educativo','v','o'),(1475,'educativo','v','f'),(1477,'educativo','v','e'),(1479,'educativo','n','o'),(1481,'educativo','n','f'),(1483,'educativo','n','e'),(1485,'educativo','x','o'),(1487,'educativo','x','f'),(1489,'educativo','x','e'),(149955,'educativo','p','o'),(1499,'total','p','o')) v(cta,seg,est,mod))
SELECT CONVERT(char(7),DATEADD(day,b.FechaID,'1950-01-01'),126) mes, m.seg, CAST(SUM(CASE WHEN m.est='v' THEN b.Saldo END)/1e6 AS decimal(12,2)) vencer_mm, CAST(SUM(CASE WHEN m.est='n' THEN b.Saldo END)/1e6 AS decimal(12,2)) nodev_mm, CAST(SUM(CASE WHEN m.est='x' THEN b.Saldo END)/1e6 AS decimal(12,2)) vencida_mm, CAST(SUM(CASE WHEN m.est='p' THEN -b.Saldo END)/1e6 AS decimal(12,2)) prov_mm, CAST(SUM(CASE WHEN m.mod='f' AND m.est<>'p' THEN b.Saldo END)/1e6 AS decimal(12,2)) refin_mm, CAST(SUM(CASE WHEN m.mod='e' AND m.est<>'p' THEN b.Saldo END)/1e6 AS decimal(12,2)) reestr_mm
FROM B11 b JOIN p ON b.IFIID=p.ifi AND b.FechaID BETWEEN p.c12 AND p.corte JOIN m ON m.cta=b.CuentaID GROUP BY b.FechaID, m.seg ORDER BY b.FechaID, m.seg
    OPTION (RECOMPILE);

    -- SQL Rentabilidad
    WITH /*BENCH:Rentabilidad_2cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c)
SELECT CASE b.FechaID WHEN p.corte THEN 'actual' ELSE 'anterior' END per, CAST(b.CuentaID AS int) cuenta, CAST(b.Saldo/1e6 AS decimal(14,3)) saldo_mm FROM B11 b JOIN p ON b.IFIID=p.ifi AND b.FechaID IN (p.corte,p.c12) WHERE b.CuentaID IN (1,3,4,5,41,42,43,44,45,46,47,48,51,52,53,54,55,56,4501,4101,5104)
    OPTION (RECOMPILE);

    -- SQL Liquidez
    WITH /*BENCH:Liquidez_13cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c)
SELECT CONVERT(char(7),DATEADD(day,b.FechaID,'1950-01-01'),126) mes, CAST(SUM(CASE WHEN b.CuentaID=1 THEN b.Saldo END)/1e6 AS decimal(12,2)) act_mm, CAST(SUM(CASE WHEN b.CuentaID=11 THEN b.Saldo END)/1e6 AS decimal(12,2)) fd_mm, CAST(SUM(CASE WHEN b.CuentaID=13 THEN b.Saldo END)/1e6 AS decimal(12,2)) inv_mm, CAST(SUM(CASE WHEN b.CuentaID=14 THEN b.Saldo END)/1e6 AS decimal(12,2)) cart_neta_mm, CAST(SUM(CASE WHEN b.CuentaID=21 THEN b.Saldo END)/1e6 AS decimal(12,2)) dep_mm, CAST(SUM(CASE WHEN b.CuentaID=2101 THEN b.Saldo END)/1e6 AS decimal(12,2)) vista_mm, CAST(SUM(CASE WHEN b.CuentaID=2103 THEN b.Saldo END)/1e6 AS decimal(12,2)) plazo_mm, CAST(SUM(CASE WHEN b.CuentaID=210305 THEN b.Saldo END)/1e6 AS decimal(12,2)) p30_mm, CAST(SUM(CASE WHEN b.CuentaID=210310 THEN b.Saldo END)/1e6 AS decimal(12,2)) p90_mm, CAST(SUM(CASE WHEN b.CuentaID=210315 THEN b.Saldo END)/1e6 AS decimal(12,2)) p180_mm, CAST(SUM(CASE WHEN b.CuentaID=210320 THEN b.Saldo END)/1e6 AS decimal(12,2)) p360_mm, CAST(SUM(CASE WHEN b.CuentaID=210325 THEN b.Saldo END)/1e6 AS decimal(12,2)) pmas_mm, CAST(SUM(CASE WHEN b.CuentaID=26 THEN b.Saldo END)/1e6 AS decimal(12,2)) oblig_fin_mm
FROM B11 b JOIN p ON b.IFIID=p.ifi AND b.FechaID BETWEEN p.c12 AND p.corte WHERE b.CuentaID IN (1,11,13,14,21,2101,2103,210305,210310,210315,210320,210325,26) GROUP BY b.FechaID ORDER BY b.FechaID
    OPTION (RECOMPILE);

    -- SQL Mercado
    WITH /*BENCH:Mercado_2cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c),
s AS (SELECT b.FechaID, b.IFIID, b.CuentaID, b.Saldo FROM B11 b JOIN p ON b.FechaID IN (p.corte,p.c12) JOIN Ifi i ON i.IFIID=b.IFIID AND i.TipoEntidad=p.tipo WHERE b.CuentaID IN (1,14,21,3) AND b.Saldo>0),
r AS (SELECT s.FechaID, s.IFIID, s.CuentaID, s.Saldo, RANK() OVER (PARTITION BY s.FechaID, s.CuentaID ORDER BY s.Saldo DESC) pos, COUNT(*) OVER (PARTITION BY s.FechaID, s.CuentaID) n, SUM(s.Saldo) OVER (PARTITION BY s.FechaID, s.CuentaID) total FROM s),
e AS (SELECT r.CuentaID, r.FechaID, r.pos FROM r JOIN p ON r.IFIID=p.ifi)
SELECT CASE r.FechaID WHEN p.corte THEN 'actual' ELSE 'anterior' END per, CAST(r.CuentaID AS int) cuenta, i.Nombre nombre, CASE WHEN r.IFIID=p.ifi THEN 1 ELSE 0 END es_entidad, r.pos, r.n, CAST(r.Saldo/1e6 AS decimal(12,1)) saldo_mm, CAST(r.Saldo/r.total*100 AS decimal(6,2)) part_pct, CAST(r.total/1e6 AS decimal(14,1)) total_mm
FROM r CROSS JOIN p JOIN Ifi i ON i.IFIID=r.IFIID JOIN e ON e.CuentaID=r.CuentaID AND e.FechaID=r.FechaID WHERE r.pos<=5 OR ABS(r.pos-e.pos)<=2 ORDER BY per, cuenta, r.pos
    OPTION (RECOMPILE);

    -- SQL Estructura
    WITH /*BENCH:Estructura_2cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c)
SELECT CASE b.FechaID WHEN p.corte THEN 'actual' ELSE 'anterior' END per, CAST(b.CuentaID AS int) cuenta, c.Nombre nombre, CAST(b.Saldo/1e6 AS decimal(14,2)) saldo_mm FROM B11 b JOIN p ON b.IFIID=p.ifi AND b.FechaID IN (p.corte,p.c12) JOIN Cuenta c ON c.CuentaID=b.CuentaID WHERE b.CuentaID IN (1,2,3,4,5) OR b.CuentaID BETWEEN 11 AND 39
    OPTION (RECOMPILE);

    -- SQL Resumen
    WITH /*BENCH:Resumen_13cortes*/ x AS (SELECT @ifi AS ifi), p AS (SELECT x.ifi, c.corte, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-1,DATEADD(day,c.corte,'1950-01-01')))) c1, DATEDIFF(day,'1950-01-01',EOMONTH(DATEADD(month,-12,DATEADD(day,c.corte,'1950-01-01')))) c12, (SELECT TipoEntidad FROM Ifi WHERE IFIID=x.ifi) tipo, (SELECT Nombre FROM Ifi WHERE IFIID=x.ifi) nombre FROM x CROSS APPLY (SELECT MAX(FechaID) corte FROM B11 WHERE IFIID=x.ifi AND CuentaID=1 AND FechaID <= DATEDIFF(day,'1950-01-01',EOMONTH(CAST(@mes+'-01' AS date)))) c),
s AS (SELECT b.FechaID, SUM(CASE WHEN b.CuentaID=1 THEN b.Saldo END) act, SUM(CASE WHEN b.CuentaID=3 THEN b.Saldo END) pat, SUM(CASE WHEN b.CuentaID=21 THEN b.Saldo END) dep, SUM(CASE WHEN b.CuentaID=11 THEN b.Saldo END) fd, SUM(CASE WHEN b.CuentaID IN (2101,210305,210310) THEN b.Saldo END) dep_cp, SUM(CASE WHEN b.CuentaID BETWEEN 1401 AND 1496 THEN b.Saldo END) cbruta, SUM(CASE WHEN b.CuentaID BETWEEN 1425 AND 1472 OR b.CuentaID IN (1479,1481,1483,1485,1487,1489) THEN b.Saldo END) improd, SUM(CASE WHEN b.CuentaID=1499 THEN -b.Saldo END) prov, SUM(CASE WHEN b.CuentaID=5 THEN b.Saldo WHEN b.CuentaID=4 THEN -b.Saldo END) res, SUM(CASE WHEN b.CuentaID=45 THEN b.Saldo END) gop FROM B11 b JOIN p ON b.IFIID=p.ifi AND b.FechaID BETWEEN p.c12 AND p.corte WHERE (b.CuentaID IN (1,3,4,5,11,21,45,1499,2101,210305,210310) OR b.CuentaID BETWEEN 1401 AND 1496) GROUP BY b.FechaID),
ind AS (SELECT d.FechaID, MAX(CASE WHEN d.IndicadorFinID=5 THEN d.Valor END) solv FROM IndicadorData d JOIN p ON d.IFIID=p.ifi AND d.FechaID BETWEEN p.c12 AND p.corte GROUP BY d.FechaID)
SELECT CASE s.FechaID WHEN p.corte THEN 'actual' WHEN p.c1 THEN 'mes_anterior' WHEN p.c12 THEN 'anio_anterior' ELSE 'serie' END per, CONVERT(char(7),DATEADD(day,s.FechaID,'1950-01-01'),126) mes, MONTH(DATEADD(day,s.FechaID,'1950-01-01')) mm, CAST(s.act/1e6 AS decimal(12,2)) act_mm, CAST(s.cbruta/1e6 AS decimal(12,2)) cartera_mm, CAST(s.dep/1e6 AS decimal(12,2)) dep_mm, CAST(s.pat/1e6 AS decimal(12,2)) pat_mm, CAST(s.res/1e6 AS decimal(12,3)) res_mm, CAST(s.gop/1e6 AS decimal(12,3)) gop_mm, CAST(s.improd/NULLIF(s.cbruta,0)*100 AS decimal(6,2)) moro_pct, CAST(s.prov/NULLIF(s.improd,0)*100 AS decimal(7,1)) cobert_pct, CAST(s.fd/NULLIF(s.dep_cp,0)*100 AS decimal(7,1)) liq_pct, CAST(ind.solv*100 AS decimal(6,2)) solv_pct FROM s CROSS JOIN p LEFT JOIN ind ON ind.FechaID=s.FechaID ORDER BY s.FechaID
    OPTION (RECOMPILE);

END
GO

-- Los SPs de api con parámetros representativos.
-- 184 = BP. AMAZONAS (banco mediano), 260 = BP. PICHINCHA (banco grande), 48 = COAC JARDÍN AZUAYO.
IF OBJECT_ID('tempdb..#sps') IS NOT NULL DROP PROCEDURE #sps;
GO
CREATE PROCEDURE #sps
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @todas varchar(max) = (SELECT STRING_AGG(CAST(IFIID AS varchar(max)), ',') FROM dbo.Ifi);

    -- Contexto (cada 10 min mientras hay usuarios; ListarIfi y ListarCuadros al cambiar la firma).
    EXEC api.ObtenerVentana;
    EXEC api.ListarIfi;
    EXEC api.ListarCuentas;
    EXEC api.ListarCuadros;

    -- Una entidad.
    EXEC api.ObtenerSaldosEntidad @IFIID = 184;
    EXEC api.ObtenerSaldosEntidad @IFIID = 260;
    EXEC api.ObtenerSaldosEntidad @IFIID = 184, @Cuentas = '1,2,3,14,21';
    EXEC api.ObtenerIndicadoresEntidad @IFIID = 184;
    EXEC api.ObtenerPlantilla @CuadroID = 'EFI06', @Variante = 'BP';
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'EFI01', @IFIID = 184;
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'EFI04', @IFIID = 184;
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'EFI06', @IFIID = 184;
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'EFI06', @IFIID = 260;
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'EFI06', @IFIID = 48;
    EXEC api.ObtenerCuadroEntidad @CuadroID = 'REP01', @IFIID = 184;

    -- Sector completo.
    EXEC api.ObtenerSaldosAgregado @TiposEntidad = 'BP,COOP,MU';
    EXEC api.ObtenerSaldosAgregado @TiposEntidad = 'COOP', @Segmentos = '1';
    EXEC api.ObtenerCuadroSector @CuadroID = 'SFN01', @TiposEntidad = 'BP,COOP,MU';
    EXEC api.ObtenerCuadroSector @CuadroID = 'SFN06', @TiposEntidad = 'BP,COOP,MU';
    EXEC api.ObtenerCuadroSector @CuadroID = 'SFN06', @TiposEntidad = 'COOP', @Segmentos = '1';
    EXEC api.ObtenerValoresCuadroSector @CuadroID = 'SFN01', @TiposEntidad = 'BP,COOP,MU';

    -- Carga masiva: lo más caro de la API. Corre al arrancar y cuando cambia la firma.
    EXEC api.ObtenerSaldosEntidades @IFIIDs = @todas, @Cuentas = '1,3,14,21';
    EXEC api.ObtenerValoresCuadroEntidades @CuadroID = 'REP01', @IFIIDs = @todas;
END
GO

-- Corre el juego completo (3 veces, para promediar) y guarda las estadísticas de la fase.
IF OBJECT_ID('tempdb..#fase') IS NOT NULL DROP PROCEDURE #fase;
GO
CREATE PROCEDURE #fase @nombre varchar(40)
AS
BEGIN
    SET NOCOUNT ON;
    IF DB_NAME() <> N'idce_bco_coop_bench'
        THROW 50100, N'#fase solo corre en idce_bco_coop_bench.', 1;

    DBCC FREEPROCCACHE WITH NO_INFOMSGS;
    CHECKPOINT;
    DBCC DROPCLEANBUFFERS WITH NO_INFOMSGS;

    DECLARE @i int = 1;
    WHILE @i <= 3
    BEGIN
        EXEC #sps;
        EXEC #n8n @ifi = 184, @mes = '2026-08';
        SET @i += 1;
    END

    INSERT INTO #res (fase, tipo, objeto, ejecuciones, cpu_prom_ms, lect_prom, dur_prom_ms)
    SELECT @nombre, 'SP', OBJECT_SCHEMA_NAME(ps.object_id, ps.database_id) + '.' + OBJECT_NAME(ps.object_id, ps.database_id),
           ps.execution_count,
           ps.total_worker_time  / 1000.0 / ps.execution_count,
           ps.total_logical_reads * 1.0   / ps.execution_count,
           ps.total_elapsed_time / 1000.0 / ps.execution_count
    FROM sys.dm_exec_procedure_stats ps
    WHERE ps.database_id = DB_ID();

    INSERT INTO #res (fase, tipo, objeto, ejecuciones, cpu_prom_ms, lect_prom, dur_prom_ms)
    SELECT @nombre, 'n8n',
           SUBSTRING(t.stmt, CHARINDEX('BENCH:', t.stmt) + 6, CHARINDEX('*/', t.stmt) - CHARINDEX('BENCH:', t.stmt) - 6),
           qs.execution_count,
           qs.total_worker_time  / 1000.0 / qs.execution_count,
           qs.total_logical_reads * 1.0   / qs.execution_count,
           qs.total_elapsed_time / 1000.0 / qs.execution_count
    FROM sys.dm_exec_query_stats qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) st
    CROSS APPLY (SELECT SUBSTRING(st.text, qs.statement_start_offset / 2 + 1,
                 (CASE qs.statement_end_offset WHEN -1 THEN DATALENGTH(st.text) ELSE qs.statement_end_offset END
                  - qs.statement_start_offset) / 2 + 1) AS stmt) t
    WHERE t.stmt LIKE '%BENCH:%' AND t.stmt NOT LIKE '%sys.dm_exec_query_stats%';
END
GO

/* =====================================================================================
   PARTE C — Fases. Tiempo esperado: F1 unos minutos; F2 bastante más (recorre B11 sin el índice).
   Los mensajes de STATISTICS TIME/IO quedan en la pestaña Messages, por si hace falta el detalle.
   ===================================================================================== */
SET STATISTICS TIME, IO ON;
GO

-- F1: índices actuales.
EXEC #fase @nombre = 'F1 indices actuales';
GO

-- F2: sin el índice por entidad (equivale al "casi sin índices" del supuesto original).
-- Cada operación sobre índices lleva su propia guarda, por si se ejecuta solo este tramo.
IF DB_NAME() = N'idce_bco_coop_bench'
    ALTER INDEX IX_B11_IFIID_Cuenta_Fecha ON dbo.B11 DISABLE;
GO
EXEC #fase @nombre = 'F2 sin IX_B11_IFIID_Cuenta_Fecha';
GO
IF DB_NAME() = N'idce_bco_coop_bench'
    ALTER INDEX IX_B11_IFIID_Cuenta_Fecha ON dbo.B11 REBUILD WITH (DATA_COMPRESSION = PAGE);
GO

-- F3: con el índice candidato, pensado para Pares y Mercado de n8n (un corte, pocas cuentas).
IF DB_NAME() = N'idce_bco_coop_bench'
    CREATE NONCLUSTERED INDEX IX_BENCH_B11_Fecha_Cuenta
        ON dbo.B11 (FechaID, CuentaID) INCLUDE (IFIID, Saldo)
        WITH (DATA_COMPRESSION = PAGE, SORT_IN_TEMPDB = ON);
GO
EXEC #fase @nombre = 'F3 con candidato Fecha+Cuenta';
GO
SELECT SUM(used_page_count) * 8 / 1024 AS mb_indice_candidato
FROM sys.dm_db_partition_stats
WHERE object_id = OBJECT_ID('dbo.B11') AND index_id = INDEXPROPERTY(OBJECT_ID('dbo.B11'), 'IX_BENCH_B11_Fecha_Cuenta', 'IndexID');
GO
IF DB_NAME() = N'idce_bco_coop_bench'
    DROP INDEX IX_BENCH_B11_Fecha_Cuenta ON dbo.B11;
GO

SET STATISTICS TIME, IO OFF;
GO

/* =====================================================================================
   PARTE D — Control: tamaño de la copia sobre la que se midió.
   ===================================================================================== */
SELECT COUNT_BIG(*) AS filas_b11, COUNT(DISTINCT FechaID) AS cortes FROM dbo.B11;
GO

/* =====================================================================================
   PARTE E — RESULTADOS: devolver estas dos tablas (ejecutar con el descarte DESACTIVADO).
   ===================================================================================== */
-- E1. Comparación por fase.
SELECT tipo, objeto,
       MAX(CASE WHEN fase LIKE 'F1%' THEN cpu_prom_ms END) AS cpu_ms_F1,
       MAX(CASE WHEN fase LIKE 'F2%' THEN cpu_prom_ms END) AS cpu_ms_F2,
       MAX(CASE WHEN fase LIKE 'F3%' THEN cpu_prom_ms END) AS cpu_ms_F3,
       MAX(CASE WHEN fase LIKE 'F1%' THEN lect_prom END)   AS lect_F1,
       MAX(CASE WHEN fase LIKE 'F2%' THEN lect_prom END)   AS lect_F2,
       MAX(CASE WHEN fase LIKE 'F3%' THEN lect_prom END)   AS lect_F3,
       MAX(CASE WHEN fase LIKE 'F1%' THEN dur_prom_ms END) AS dur_ms_F1,
       MAX(CASE WHEN fase LIKE 'F2%' THEN dur_prom_ms END) AS dur_ms_F2,
       MAX(CASE WHEN fase LIKE 'F3%' THEN dur_prom_ms END) AS dur_ms_F3
FROM #res
GROUP BY tipo, objeto
ORDER BY tipo, cpu_ms_F1 DESC;

-- E2. Estadísticas de la última fase por SP, directas de la DMV (ejecuciones, CPU, lecturas, duración).
SELECT OBJECT_SCHEMA_NAME(ps.object_id, ps.database_id) + '.' + OBJECT_NAME(ps.object_id, ps.database_id) AS sp,
       ps.execution_count AS ejecuciones,
       CAST(ps.total_worker_time   / 1000.0 / ps.execution_count AS decimal(14,2)) AS cpu_prom_ms,
       CAST(ps.total_logical_reads * 1.0    / ps.execution_count AS decimal(18,0)) AS lecturas_prom,
       CAST(ps.total_elapsed_time  / 1000.0 / ps.execution_count AS decimal(14,2)) AS duracion_prom_ms
FROM sys.dm_exec_procedure_stats ps
WHERE ps.database_id = DB_ID()
ORDER BY cpu_prom_ms DESC;
GO

SET NOEXEC OFF;
GO
