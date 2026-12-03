/* =====================================================================================
   Fase 5 · LocalDB · 01 — Pruebas del segmento por mes (nunca en el servidor)

   Requiere: fase3/localdb/00_base_minima, fase5/localdb/00_preparar_etl, fase 0 00‑03, fase 2 00‑02,
   fase 3 01, 03 y 04, fase 4 01 y 02, y fase 5 01, 02 y 03 (dos veces cada uno).
   Entidades: 1001 BP seg. 1, 1002 COOP seg. 1 (activo 2 × (100 + k) M), 1003 MU,
   1004 JEP (1 000 M; S1 en el .sav), 1005 San José SJ (10 M; S4, falta 2025‑07, arrastre en 2026).
   Corre sp_etl_bce_v2 tres veces con B11Temp sintético (2026‑03 a 2026‑05) y después el sp_etl_bce
   original (2026‑06), para ver que v2 repara el mes que este deja sin segmento.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;
SET NOCOUNT ON;

DECLARE @fallas int = 0, @n int, @m int, @x float, @y float, @z float, @s varchar(200),
        @firma1 varchar(100), @firma2 varchar(100), @vieja1 int, @vieja2 int;
DECLARE @ene24 int = DATEDIFF(day, '19500101', '20240131'),
        @jul25 int = DATEDIFF(day, '19500101', '20250731'),
        @ene26 int = DATEDIFF(day, '19500101', '20260131'),
        @feb26 int = DATEDIFF(day, '19500101', '20260228'),
        @mar26 int = DATEDIFF(day, '19500101', '20260331'),
        @abr26 int = DATEDIFF(day, '19500101', '20260430'),
        @may26 int = DATEDIFF(day, '19500101', '20260531');

/* Segmento y origen de una entidad en un mes, como texto 'S1/SAV' */
DECLARE @p TABLE (IFIID int, FechaID int, Txt varchar(20));
-- (se llena antes de cada bloque de comprobaciones)

/* ---------- 1. Después de 01 y 02 ---------- */
SELECT @n = COUNT(*) FROM (SELECT DISTINCT FechaID, IFIID FROM dbo.B11) AS x
WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID);
SELECT @m = COUNT(*) FROM dbo.IfiPeriodo;
IF @n = 0 AND @m = 129 PRINT N'OK    1 IfiPeriodo: 129 filas, una por entidad y mes de B11';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 1 IfiPeriodo: ', @m, N' filas; sin fila: ', @n); END

SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Segmento, '/', Origen, 'x', n), ' ') WITHIN GROUP (ORDER BY IFIID, Origen)
FROM (SELECT IFIID, Segmento, Origen, COUNT(*) AS n FROM dbo.IfiPeriodo GROUP BY IFIID, Segmento, Origen) AS g;
IF @s = '1001:1/IFIx26 1002:1/IFIx26 1003:0/IFIx25 1004:1/SAVx26 1005:4/ARRASTREx2 1005:5/IFIx1 1005:4/SAVx23'
    PRINT N'OK    2 Sintéticas con el segmento de Ifi; JEP S1 del .sav; San José S4, arrastre en 2026 y Ifi en 2025-07';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 2 ', @s); END

SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Segmento), ' ') WITHIN GROUP (ORDER BY IFIID) FROM dbo.Ifi;
IF @s = '1001:1 1002:1 1003: 1004:1 1005:4'
    PRINT N'OK    3 Ifi.Segmento de las cooperativas del .sav = su último mes (JEP 0 → 1, San José 5 → 4)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 3 Ifi.Segmento: ', @s); END

SELECT @x = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 1 AND CuentaID = 1 AND FechaID = @ene24;
SELECT @y = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 5 AND CuentaID = 1 AND FechaID = @jul25;
SELECT @z = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 4 AND CuentaID = 1 AND FechaID = @feb26;
IF @x = 1200 AND @y = 10 AND @z = 10
    PRINT N'OK    4 Vista: Coop S1 2024-01 = 200 + 1 000; San José en S5 en 2025-07 y en S4 en 2026-02';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 4 Vista: ', @x, N' / ', @y, N' / ', @z); END

SELECT @x = SUM(CAST(Filas AS float)) FROM api.vSaldoAgregado WITH (NOEXPAND);
SELECT @y = COUNT(*) FROM dbo.B11;
IF @x = @y PRINT N'OK    5 La vista suma todas las filas de B11';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 5 Filas en la vista: ', @x, N'; en B11: ', @y); END

/* ---------- 2. La firma ve un cambio de segmento que la firma vieja no veía ---------- */
SELECT @firma1 = Firma FROM api.vVentana;
SELECT @vieja1 = CHECKSUM_AGG(CHECKSUM(FechaID, CuentaID, Saldo)) FROM api.vSaldoAgregado WITH (NOEXPAND);
BEGIN TRANSACTION;
    -- San José es la única cooperativa de su segmento en 2025-07: pasarla de S5 a S4 deja iguales
    -- fecha, cuenta y saldo de cada fila de la vista; solo cambia el segmento.
    UPDATE dbo.IfiPeriodo SET Segmento = 4 WHERE IFIID = 1005 AND FechaID = @jul25;
    SELECT @firma2 = Firma FROM api.vVentana;
    SELECT @vieja2 = CHECKSUM_AGG(CHECKSUM(FechaID, CuentaID, Saldo)) FROM api.vSaldoAgregado WITH (NOEXPAND);
ROLLBACK;
IF @firma1 <> @firma2 AND @vieja1 = @vieja2
    PRINT N'OK    6 Firma: cambia si una entidad cambia de segmento (la suma de control anterior no cambiaba)';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 6 Firma ', @firma1, N' → ', @firma2, N'; anterior ', @vieja1, N' → ', @vieja2); END

/* ---------- 3. ETL: meses nuevos con segmentos válidos, inválidos y una entidad nueva ---------- */
DECLARE @carga TABLE (Ruc varchar(15), Tipo varchar(10), Tamano varchar(60), Nombre varchar(60), Mes date, Segmento varchar(10), Activo float);
INSERT INTO @carga VALUES
    ('1001', 'BP',   'Banco Privado Grande', 'BANCO PRUEBA',      '20260301', 'BP', 110e6),
    ('1001', 'BP',   'Banco Privado Grande', 'BANCO PRUEBA',      '20260401', 'BP', 111e6),
    ('1001', 'BP',   'Banco Privado Grande', 'BANCO PRUEBA',      '20260501', 'BP', 112e6),
    ('1002', 'Coop', 'Segmento 1',           'COAC PRUEBA',       '20260301', 'S2', 300e6),
    ('1002', 'Coop', 'Segmento 1',           'COAC PRUEBA',       '20260401', 'CA', 301e6),   -- inválido → arrastra S2
    ('1002', 'Coop', 'Segmento 1',           'COAC PRUEBA',       '20260501', 'S2', 302e6),
    ('1003', 'MU',   'Mutualista',           'MUTUALISTA PRUEBA', '20260301', 'MU', 100e6),
    ('1003', 'MU',   'Mutualista',           'MUTUALISTA PRUEBA', '20260401', 'MU', 101e6),
    ('1003', 'MU',   'Mutualista',           'MUTUALISTA PRUEBA', '20260501', 'MU', 102e6),
    ('9001', 'Coop', 'Segmento 5',           'COAC NUEVA',        '20260301', 'XX', 7e6),     -- sin segmento previo
    ('9001', 'Coop', 'Segmento 5',           'COAC NUEVA',        '20260401', 'S3', 7e6),
    ('9001', 'Coop', 'Segmento 5',           'COAC NUEVA',        '20260501', 'S3', 7e6);

INSERT INTO dbo.B11Temp (fecha, Tipoentidad, segmento, Nom_Efi, Tamano, RUC, cuenta, valor)
SELECT c.Mes, c.Tipo, c.Segmento, c.Nombre, c.Tamano, c.Ruc, k.Cuenta, CASE k.Cuenta WHEN '1' THEN c.Activo WHEN '6101' THEN 5 ELSE 0.2 END
FROM @carga AS c
CROSS JOIN (VALUES ('1'), ('6101'), ('SOLVENCIA')) AS k (Cuenta)
WHERE k.Cuenta = '1' OR c.Ruc = '1001';

EXEC dbo.sp_etl_bce_v2;

INSERT INTO @p SELECT IFIID, FechaID, CONCAT('S', Segmento, '/', Origen) FROM dbo.IfiPeriodo WHERE FechaID >= @mar26;
SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Txt), ' ') WITHIN GROUP (ORDER BY IFIID, FechaID) FROM @p;
IF @s = '1001:S1/SAV 1001:S1/SAV 1001:S1/SAV 1002:S2/SAV 1002:S2/ARRASTRE 1002:S2/SAV 1003:S0/SAV 1003:S0/SAV 1003:S0/SAV 1006:S3/IFI 1006:S3/SAV 1006:S3/SAV'
    PRINT N'OK    7 ETL: banco por Tamaño, cooperativa con su S del .sav y arrastre del inválido, entidad nueva';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 7 IfiPeriodo tras el ETL: ', @s); END

SELECT @s = CONCAT(Ruc, ' ', TipoEntidad, ' ', Segmento) FROM dbo.Ifi WHERE IFIID = 1006;
SELECT @n = Segmento FROM dbo.Ifi WHERE IFIID = 1002;
IF @s = '9001 COOP 3' AND @n = 2
    PRINT N'OK    8 Entidad nueva entra con su último segmento válido; Ifi.Segmento de 1002 pasa a S2';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 8 Ifi nueva: ', @s, N'; Ifi.Segmento 1002: ', @n); END

SELECT @x = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 2 AND CuentaID = 1 AND FechaID = @abr26;
SELECT @y = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 3 AND CuentaID = 1 AND FechaID = @abr26;
SELECT @z = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'BP' AND Segmento = 1 AND CuentaID = 1 AND FechaID = @may26;
IF @x = 301 AND @y = 7 AND @z = 112
    PRINT N'OK    9 Sectores de los meses cargados: Coop S2 2026-04 = 301 (arrastre), S3 = 7, Bancos Grandes 2026-05 = 112';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 9 Sectores: ', @x, N' / ', @y, N' / ', @z); END

SELECT @n = COUNT(*) FROM dbo.B11 WHERE FechaID >= @mar26;
SELECT @m = COUNT(*) FROM dbo.IndicadorData WHERE FechaID >= @mar26 AND IFIID = 1001;
IF @n = 12 AND @m = 3 PRINT N'OK   10 Saldos (sin cuentas 6 y 7) e indicadores cargados como antes';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 10 B11: ', @n, N' filas; IndicadorData: ', @m); END

SELECT @firma2 = Firma FROM api.vVentana;
IF @firma2 <> @firma1 PRINT N'OK   11 La firma cambió con la carga';
ELSE BEGIN SET @fallas += 1; PRINT N'FALLA 11 La firma no cambió con la carga'; END

/* ---------- 4. Repetir con filas viejas de B11Temp (segmento ya reemplazado por Tamaño) ---------- */
DELETE FROM dbo.B11Temp;
INSERT INTO dbo.B11Temp (fecha, Tipoentidad, segmento, Nom_Efi, Tamano, RUC, cuenta, valor)
SELECT c.Mes, c.Tipo, CASE c.Tipo WHEN 'Coop' THEN RIGHT(c.Tamano, 1) WHEN 'BP' THEN '1' ELSE '0' END,
       c.Nombre, c.Tamano, c.Ruc, '1', c.Activo
FROM @carga AS c WHERE c.Mes >= '20260401';
EXEC dbo.sp_etl_bce_v2;

DELETE FROM @p;
INSERT INTO @p SELECT IFIID, FechaID, CONCAT('S', Segmento, '/', Origen) FROM dbo.IfiPeriodo WHERE FechaID >= @mar26;
SELECT @m = COUNT(*) FROM @p;
SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Txt), ' ') WITHIN GROUP (ORDER BY IFIID, FechaID) FROM @p;
IF @s = '1001:S1/SAV 1001:S1/SAV 1001:S1/SAV 1002:S2/SAV 1002:S2/ARRASTRE 1002:S2/SAV 1003:S0/SAV 1003:S0/SAV 1003:S0/SAV 1006:S3/IFI 1006:S3/SAV 1006:S3/SAV'
    PRINT N'OK   12 Repetir el ETL con dígitos de Tamaño (S1 y S5) no cambia ningún segmento';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 12 IfiPeriodo tras repetir: ', @s); END

/* ---------- 5. Un valor válido corrige el arrastre y el de Ifi ---------- */
DELETE FROM dbo.B11Temp;
INSERT INTO dbo.B11Temp (fecha, Tipoentidad, segmento, Nom_Efi, Tamano, RUC, cuenta, valor)
SELECT c.Mes, c.Tipo,
       CASE WHEN c.Ruc = '1002' AND c.Mes = '20260401' THEN 'S1' WHEN c.Ruc = '9001' AND c.Mes = '20260301' THEN 'S4' ELSE c.Segmento END,
       c.Nombre, c.Tamano, c.Ruc, '1', c.Activo
FROM @carga AS c WHERE c.Mes <= '20260401';
EXEC dbo.sp_etl_bce_v2;

DELETE FROM @p;
INSERT INTO @p SELECT IFIID, FechaID, CONCAT('S', Segmento, '/', Origen) FROM dbo.IfiPeriodo WHERE FechaID >= @mar26 AND IFIID IN (1002, 1006);
SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Txt), ' ') WITHIN GROUP (ORDER BY IFIID, FechaID) FROM @p;
SELECT @n = Segmento FROM dbo.Ifi WHERE IFIID = 1002;
IF @s = '1002:S2/SAV 1002:S1/SAV 1002:S2/SAV 1006:S4/SAV 1006:S3/SAV 1006:S3/SAV' AND @n = 2
    PRINT N'OK   13 Un S del .sav reemplaza el arrastre y el de Ifi; Ifi.Segmento sigue siendo el del último mes';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 13 ', @s, N'; Ifi.Segmento 1002: ', @n); END

/* ---------- 6. Carga con el sp_etl_bce original: v2 la repara ---------- */
DECLARE @jun26 int = DATEDIFF(day, '19500101', '20260630');
DELETE FROM dbo.B11Temp;
INSERT INTO dbo.B11Temp (fecha, Tipoentidad, segmento, Nom_Efi, Tamano, RUC, cuenta, valor)
VALUES ('20260601', 'Coop', 'S2', 'COAC PRUEBA',  'Segmento 1',           '1002', '1', 303e6),
       ('20260601', 'BP',   'BP', 'BANCO PRUEBA', 'Banco Privado Grande', '1001', '1', 113e6);
EXEC dbo.sp_etl_bce;            -- el original: carga B11, no IfiPeriodo
SELECT @n = COUNT(*) FROM dbo.B11 WHERE FechaID = @jun26;
SELECT @x = ISNULL(SUM(Saldo), 0) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE CuentaID = 1 AND FechaID = @jun26;
DELETE FROM dbo.B11Temp;
EXEC dbo.sp_etl_bce_v2;         -- con B11Temp vacío: solo repara
DELETE FROM @p;
INSERT INTO @p SELECT IFIID, FechaID, CONCAT('S', Segmento, '/', Origen) FROM dbo.IfiPeriodo WHERE FechaID = @jun26;
SELECT @s = STRING_AGG(CONCAT(IFIID, ':', Txt), ' ') WITHIN GROUP (ORDER BY IFIID) FROM @p;
SELECT @y = SUM(Saldo) / 1e6 FROM api.vSaldoAgregado WITH (NOEXPAND) WHERE TipoEntidad = 'COOP' AND Segmento = 2 AND CuentaID = 1 AND FechaID = @jun26;
IF @n = 2 AND @x = 0 AND @s = '1001:S1/ARRASTRE 1002:S2/ARRASTRE' AND @y = 303
    PRINT N'OK   14 El sp_etl_bce original deja 2026-06 fuera de todo sector; sp_etl_bce_v2 lo repara con el segmento del mes anterior';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 14 B11 2026-06: ', @n, N' filas; en la vista antes de reparar: ', @x, N'; IfiPeriodo: ', @s, N'; Coop S2: ', @y); END

SELECT @n = COUNT(*) FROM (SELECT DISTINCT FechaID, IFIID FROM dbo.B11) AS x
WHERE NOT EXISTS (SELECT 1 FROM dbo.IfiPeriodo AS p WHERE p.IFIID = x.IFIID AND p.FechaID = x.FechaID);
SELECT @x = SUM(CAST(Filas AS float)) FROM api.vSaldoAgregado WITH (NOEXPAND);
SELECT @y = COUNT(*) FROM dbo.B11;
IF @n = 0 AND @x = @y PRINT N'OK   15 Tras las cuatro cargas, todo saldo de B11 tiene segmento y entra en la vista';
ELSE BEGIN SET @fallas += 1; PRINT CONCAT(N'FALLA 15 Sin segmento: ', @n, N'; vista ', @x, N' / B11 ', @y); END

IF @fallas = 0 PRINT N'==> fase5 LocalDB 01_pruebas_segmento: 15 de 15 OK';
ELSE THROW 50099, N'fase5 LocalDB 01_pruebas_segmento: hay fallas', 1;
GO
