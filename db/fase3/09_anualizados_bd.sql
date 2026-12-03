/* =====================================================================================
   Fase 3 · 09 — Anualizados @<cuenta>A validados con los saldos de la BD (GENERADO)
   Origen: tools/catalogo/generar_formulas_fase3_paso2a.py · validado con meses reales 2024-01 → 2026-08.
   Detalle: db/fase3/anualizados_bd_reporte.md
   Requiere 03_operaciones_tiempo.sql (OperacionN). La misma fórmula que los anualizados del paso 2:
   SUMA de la cuenta con OperacionN = 'ANUALIZADO' (saldo × 12 / mes) y escala 1e-6 (millones).
   51 filas de EFI03, SFN03 y REP01. Idempotente: rehace los términos de cada fila tocada; no crea ni borra
   filas. Solo cambia filas que siguen en JSON o que ya tienen esta misma fórmula.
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

DECLARE @f TABLE (CuadroID varchar(16), IdSub nvarchar(80), Codigo varchar(64), CuentaID int);
INSERT INTO @f VALUES
('EFI03', N'', '@4204A', 4204),
('EFI03', N'', '@4301A', 4301),
('EFI03', N'', '@4407A', 4407),
('EFI03', N'', '@4602A', 4602),
('EFI03', N'', '@520105A', 520105),
('EFI03', N'', '@520110A', 520110),
('EFI03', N'', '@520115A', 520115),
('EFI03', N'', '@520120A', 520120),
('EFI03', N'', '@520125A', 520125),
('EFI03', N'', '@5201A', 5201),
('EFI03', N'', '@5202A', 5202),
('EFI03', N'', '@5301A', 5301),
('EFI03', N'', '@5305A', 5305),
('EFI03', N'', '@5404A', 5404),
('EFI03', N'', '@5406A', 5406),
('EFI03', N'', '@5407A', 5407),
('EFI03', N'', '@5502A', 5502),
('REP01', N'', '@4204A', 4204),
('REP01', N'', '@4301A', 4301),
('REP01', N'', '@4407A', 4407),
('REP01', N'', '@4602A', 4602),
('REP01', N'', '@520105A', 520105),
('REP01', N'', '@520110A', 520110),
('REP01', N'', '@520115A', 520115),
('REP01', N'', '@520120A', 520120),
('REP01', N'', '@520125A', 520125),
('REP01', N'', '@5201A', 5201),
('REP01', N'', '@5202A', 5202),
('REP01', N'', '@5301A', 5301),
('REP01', N'', '@5305A', 5305),
('REP01', N'', '@5404A', 5404),
('REP01', N'', '@5406A', 5406),
('REP01', N'', '@5407A', 5407),
('REP01', N'', '@5502A', 5502),
('SFN03', N'', '@4204A', 4204),
('SFN03', N'', '@4301A', 4301),
('SFN03', N'', '@4407A', 4407),
('SFN03', N'', '@4602A', 4602),
('SFN03', N'', '@520105A', 520105),
('SFN03', N'', '@520110A', 520110),
('SFN03', N'', '@520115A', 520115),
('SFN03', N'', '@520120A', 520120),
('SFN03', N'', '@520125A', 520125),
('SFN03', N'', '@5201A', 5201),
('SFN03', N'', '@5202A', 5202),
('SFN03', N'', '@5301A', 5301),
('SFN03', N'', '@5305A', 5305),
('SFN03', N'', '@5404A', 5404),
('SFN03', N'', '@5406A', 5406),
('SFN03', N'', '@5407A', 5407),
('SFN03', N'', '@5502A', 5502);

DECLARE @filas TABLE (CuadroFilaID int PRIMARY KEY, CuentaID int NOT NULL);
INSERT INTO @filas (CuadroFilaID, CuentaID)
SELECT cf.CuadroFilaID, f.CuentaID
FROM dbo.CuadroFila AS cf
INNER JOIN @f AS f ON f.CuadroID = cf.CuadroID AND f.IdSub = cf.IdSub AND f.Codigo = cf.Codigo
WHERE cf.Calculo = 'JSON' OR (cf.Calculo = 'SUMA' AND cf.OperacionN = 'ANUALIZADO');

DELETE t FROM dbo.CuadroFilaTermino AS t INNER JOIN @filas AS x ON x.CuadroFilaID = t.CuadroFilaID;
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, CuentaID, Factor)
SELECT CuadroFilaID, 'N', 'CUENTA', CuentaID, 1 FROM @filas;
UPDATE cf SET Calculo = 'SUMA', Escala = 1e-6, OperacionN = 'ANUALIZADO', OperacionD = NULL
FROM dbo.CuadroFila AS cf
INNER JOIN @filas AS x ON x.CuadroFilaID = cf.CuadroFilaID;

DECLARE @n int = (SELECT COUNT(*) FROM @filas);
PRINT CONCAT(N'Anualizados con saldos de la BD: ', @n, N' filas → SUMA ANUALIZADO');

COMMIT TRANSACTION;
PRINT N'09_anualizados_bd: OK';
GO
