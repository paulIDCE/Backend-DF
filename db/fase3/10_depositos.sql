/* =====================================================================================
   Fase 3 · 10 — Saldos de depósitos y sus tasas de variación anual (GENERADO)
   Origen: tools/catalogo/generar_formulas_depositos.py · validado con los saldos de la BD, meses 2024-01 → 2026-08.
   Detalle: db/fase3/depositos_reporte.md
   Requiere 03_operaciones_tiempo.sql (OperacionN / OperacionD).
   40 filas: 28 de CAR04 (sector; sin código: se identifican por grupo y texto) y 12 de EFI10.
   - Saldo: SUMA de su cuenta (escala 1e-6); DEPÓSITOS A CORTO PLAZO (SB011) es una suma de cuentas.
   - Tasa: RATIO 100 × VARIACION_12 / RETARDO_12 de su saldo.
   Los flujos (MOP, NUM, USD) siguen en JSON. Idempotente: rehace los términos de cada fila tocada; no crea ni
   borra filas. Solo cambia filas que siguen en JSON o que ya tienen esta misma forma de cálculo.
   Al cambiar la fórmula cambia la firma de esos cuadros: la API los vuelve a precalcular (db/fase4).
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF COL_LENGTH('dbo.CuadroFila', 'OperacionN') IS NULL
    THROW 50030, N'Falta ejecutar db/fase3/03_operaciones_tiempo.sql.', 1;
GO

BEGIN TRANSACTION;

DECLARE @f TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), Calculo varchar(8), Escala float,
                  OperacionN varchar(16), OperacionD varchar(16));
INSERT INTO @f VALUES
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A LA VISTA', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A PLAZO', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 1 a 30 días', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 181 A 360 días', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 31 a 90 días', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 91 a 180 días', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De más De 361 días', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos de ahorro', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios de instituciones financieras', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios que generan INTERESES', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios que no generan INTERESES', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos por confirmar', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'OBLIGACIONES CON EL PÚBLICO', 'SUMA', 1e-06, 'NIVEL', NULL),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos de ahorro (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que no generan INTERESES (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'OBLIGACIONES CON EL PÚBLICO (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'SUMA', 1e-06, 'NIVEL', NULL),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12'),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'RATIO', 100.0, 'VARIACION_12', 'RETARDO_12');

DECLARE @t TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), Rol char(1), CuentaID int, Factor float);
INSERT INTO @t VALUES
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2101, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2102, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2103, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A LA VISTA', 'N', 2101, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A PLAZO', 'N', 2103, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 1 a 30 días', 'N', 210305, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 181 A 360 días', 'N', 210320, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 31 a 90 días', 'N', 210310, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De 91 a 180 días', 'N', 210315, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'De más De 361 días', 'N', 210325, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos de ahorro', 'N', 210135, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios de instituciones financieras', 'N', 210115, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios que generan INTERESES', 'N', 210105, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos monetarios que no generan INTERESES', 'N', 210110, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'Depósitos por confirmar', 'N', 210330, 1.0),
('CAR04', N'SALDO DEPÓSITOS (millones USD)', N'OBLIGACIONES CON EL PÚBLICO', 'N', 21, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2101, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2102, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2103, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2101, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2102, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2103, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'N', 2101, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'D', 2101, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'N', 2103, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'D', 2103, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'N', 210305, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'D', 210305, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'N', 210320, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'D', 210320, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'N', 210310, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'D', 210310, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'N', 210315, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'D', 210315, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'N', 210325, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'D', 210325, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos de ahorro (%)', 'N', 210135, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos de ahorro (%)', 'D', 210135, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'N', 210115, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'D', 210115, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'N', 210105, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'D', 210105, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que no generan INTERESES (%)', 'N', 210110, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que no generan INTERESES (%)', 'D', 210110, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'N', 210330, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'D', 210330, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'OBLIGACIONES CON EL PÚBLICO (%)', 'N', 21, 1.0),
('CAR04', N'TASA DE VARIACIÓN ANUAL (%)', N'OBLIGACIONES CON EL PÚBLICO (%)', 'D', 21, 1.0),
('EFI10', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2101, 1.0),
('EFI10', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2102, 1.0),
('EFI10', N'SALDO DEPÓSITOS (millones USD)', N'DEPÓSITOS A CORTO PLAZO (Saldo)', 'N', 2103, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2101, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2102, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'N', 2103, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2101, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2102, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A CORTO PLAZO (Saldo %)', 'D', 2103, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'N', 2101, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A LA VISTA (%)', 'D', 2101, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'N', 2103, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'DEPÓSITOS A PLAZO (%)', 'D', 2103, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'N', 210305, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 1 a 30 días (%)', 'D', 210305, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'N', 210320, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 181 A 360 días (%)', 'D', 210320, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'N', 210310, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 31 a 90 días (%)', 'D', 210310, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'N', 210315, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De 91 a 180 días (%)', 'D', 210315, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'N', 210325, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'De más De 361 días (%)', 'D', 210325, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'N', 210115, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios de instituciones financieras (%)', 'D', 210115, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'N', 210105, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos monetarios que generan INTERESES (%)', 'D', 210105, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'N', 210330, 1.0),
('EFI10', N'TASA DE VARIACIÓN ANUAL (%)', N'Depósitos por confirmar (%)', 'D', 210330, 1.0);

DECLARE @filas TABLE (CuadroFilaID int PRIMARY KEY, CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400));
INSERT INTO @filas
SELECT cf.CuadroFilaID, cf.CuadroID, f.Grupo, f.Etiqueta
FROM dbo.CuadroFila AS cf
INNER JOIN @f AS f ON f.CuadroID = cf.CuadroID AND f.Grupo = cf.Grupo AND f.Etiqueta = cf.Etiqueta
WHERE cf.Calculo = 'JSON' OR cf.Calculo = f.Calculo;

DELETE t FROM dbo.CuadroFilaTermino AS t INNER JOIN @filas AS x ON x.CuadroFilaID = t.CuadroFilaID;
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, CuentaID, Factor)
SELECT x.CuadroFilaID, t.Rol, 'CUENTA', t.CuentaID, t.Factor
FROM @filas AS x
INNER JOIN @t AS t ON t.CuadroID = x.CuadroID AND t.Grupo = x.Grupo AND t.Etiqueta = x.Etiqueta;
UPDATE cf SET Calculo = f.Calculo, Escala = f.Escala, OperacionN = f.OperacionN, OperacionD = f.OperacionD
FROM dbo.CuadroFila AS cf
INNER JOIN @filas AS x ON x.CuadroFilaID = cf.CuadroFilaID
INNER JOIN @f AS f ON f.CuadroID = x.CuadroID AND f.Grupo = x.Grupo AND f.Etiqueta = x.Etiqueta;

DECLARE @n int = (SELECT COUNT(*) FROM @filas);
PRINT CONCAT(N'Depósitos (CAR04 y EFI10): ', @n, N' filas actualizadas');

COMMIT TRANSACTION;
PRINT N'10_depositos: OK';
GO
