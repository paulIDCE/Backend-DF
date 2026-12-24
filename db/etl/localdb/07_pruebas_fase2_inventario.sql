/* =====================================================================================
   ETL RStudio · LocalDB · 07 — Pruebas del inventario de indicadores de base_sis (nunca en el servidor)

   Después de 35_basesis_indicadores_tmp.sql. Llena un catálogo sintético (Cuadro, CuadroFila,
   CuadroFilaTermino, IndicadorFin) y un inventario con un caso por regla, ejecuta la opción 'I' y
   comprueba la categoría de cada columna. Al final deja el catálogo y el inventario vacíos.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
DROP TABLE IF EXISTS #v, #r, #bd, #c, #b, #i;
GO
SET NOCOUNT ON;

DECLARE @ok int = 0, @total int = 0, @falla int, @lote uniqueidentifier = NEWID(), @obsDesde int;
SELECT @obsDesde = ISNULL(MAX(ObservacionID), 0) FROM dbo.ObservacionesCargaTmp;

INSERT INTO dbo.Cuadro (CuadroID, Titulo, Activo) VALUES ('EFI05', N'Activo', 1), ('REP01', N'Activo', 1), ('VIEJO', N'Inactivo', 0);
INSERT INTO dbo.CuadroFila (CuadroFilaID, CuadroID, Codigo, Calculo) VALUES
    (1, 'REP01', 'pasipat', 'JSON'), (2, 'EFI05', 'roa_bd', 'SUMA'), (3, 'REP01', 'roa_bd', 'RATIO'),
    (4, 'REP01', 'const_json', 'JSON'), (5, 'EFI05', 'PTR_9', 'SUMA'), (6, 'VIEJO', 'inactivo', 'JSON'),
    (7, 'REP01', 'SOLVENCIA', 'JSON'), (8, 'EFI05', 'mixta', 'SUMA'), (9, 'REP01', 'mixta', 'JSON');
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, IndicadorCodigo, Factor) VALUES (5, 'N', 'INDICADOR', 'termino_ind', 0.09);
INSERT INTO dbo.IndicadorFin (IndicadorFinID, Codigo, Nombre) VALUES (1, 'SOLVENCIA', 'Solvencia');

EXEC dbo.sp_baseSisIndicadores @i_opcion = 'T';
INSERT INTO dbo.TmpBaseSisInventario (Columna, Posicion, TipoR, EsArroba, Filas, NoNulos, NoFinitos, Distintos, Ceros,
                                      Minimo, Maximo, Promedio, MesesConDato, EntidadesUltimoMes, TiposEntidad, DesdeFechaID, HastaFechaID)
VALUES (N'SOLVENCIA',   1, 'numeric',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP, COOP', 1, 3),
       (N'pasipat',     2, 'numeric',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP, COOP', 1, 3),
       (N'roa_bd',      3, 'numeric',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP, COOP', 1, 3),
       (N'ind_libre',   4, 'numeric',   0, 100, 90, 2, 80, 5, 1, 50, 12, 3, 30, N'COOP',     1, 3),
       (N'texto',       5, 'character', 0, 100, 90, 0,  5, 0, NULL, NULL, NULL, 3, 30, N'BP', 1, 3),
       (N'vacia',       6, 'numeric',   0, 100,  0, 0,  0, 0, NULL, NULL, NULL, 0,  0, NULL,  1, 3),
       (N'constante',   7, 'numeric',   0, 100, 90, 0,  1, 90, 0, 0, 0, 3, 30, N'BP', 1, 3),
       (N'const_json',  8, 'numeric',   0, 100, 90, 0,  1, 90, 0, 0, 0, 3, 30, N'BP', 1, 3),
       (N'termino_ind', 9, 'numeric',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP', 1, 3),
       (N'inactivo',   10, 'numeric',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP', 1, 3),
       (N'@1499_acum', 11, 'numeric',   1, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP', 1, 3),
       (N'mixta',      12, 'integer',   0, 100, 90, 0, 80, 0, 1, 50, 12, 3, 30, N'BP', 1, 3);

CREATE TABLE #i (Categoria varchar(20), Motivo nvarchar(200), Columna nvarchar(128), Posicion int, TipoR varchar(20), EsArroba bit,
                 Filas int, NoNulos int, NoFinitos int, Distintos int, Ceros int, Minimo float, Maximo float, Promedio float,
                 MesesConDato int, EntidadesUltimoMes int, TiposEntidad nvarchar(200), EnIndicadorFin int, CuadrosJson int,
                 CuadrosBd int, Cuadros nvarchar(1000), DesdeFechaID int, HastaFechaID int);
INSERT INTO #i EXEC dbo.sp_baseSisIndicadores @i_opcion = 'I', @i_loteCarga = @lote;

/* 1. Descartes: texto, vacía y constante sin uso */
SET @total += 1;
IF (SELECT COUNT(*) FROM #i WHERE Categoria = 'A_DESCARTAR') = 3
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'texto'     AND Categoria = 'A_DESCARTAR' AND Motivo LIKE N'No es num%')
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'vacia'     AND Categoria = 'A_DESCARTAR' AND Motivo LIKE N'Sin valores%')
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'constante' AND Categoria = 'A_DESCARTAR' AND Motivo LIKE N'Un solo valor%')
    BEGIN SET @ok += 1; PRINT N'OK 1 A_DESCARTAR: texto, vacía y constante sin uso'; END
ELSE PRINT N'FALLA 1';

/* 2. En la BD: IndicadorFin (aunque un cuadro la tome del JSON), cuadros SUMA/RATIO y término INDICADOR */
SET @total += 1;
IF EXISTS (SELECT 1 FROM #i WHERE Columna = 'SOLVENCIA'   AND Categoria = 'B_EN_BD' AND EnIndicadorFin = 1 AND Motivo LIKE N'%pueden pasar a INDICADOR')
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'roa_bd'      AND Categoria = 'B_EN_BD' AND CuadrosBd = 2 AND CuadrosJson = 0)
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'termino_ind' AND Categoria = 'B_EN_BD' AND Cuadros = N'EFI05:TERMINO')
    BEGIN SET @ok += 1; PRINT N'OK 2 B_EN_BD: en IndicadorFin, calculada por SUMA/RATIO y usada como término INDICADOR'; END
ELSE PRINT N'FALLA 2';

/* 3. Cargar: la usa una fila JSON de un cuadro activo (también si es constante o si otra fila ya la calcula) */
SET @total += 1;
IF EXISTS (SELECT 1 FROM #i WHERE Columna = 'pasipat'    AND Categoria = 'C_CARGAR' AND Cuadros = N'REP01:JSON')
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'const_json' AND Categoria = 'C_CARGAR' AND Motivo LIKE N'%constante%')
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'mixta'      AND Categoria = 'C_CARGAR' AND CuadrosJson = 1 AND CuadrosBd = 1)
    BEGIN SET @ok += 1; PRINT N'OK 3 C_CARGAR: fila JSON en un cuadro activo, aun constante o con otra fila SUMA'; END
ELSE PRINT N'FALLA 3';

/* 4. Pendientes: sin uso, columna @ no contable y uso solo en un cuadro inactivo */
SET @total += 1;
IF (SELECT COUNT(*) FROM #i WHERE Categoria = 'D_PENDIENTE') = 3
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'ind_libre'  AND Categoria = 'D_PENDIENTE' AND NoFinitos = 2)
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = '@1499_acum' AND Categoria = 'D_PENDIENTE' AND EsArroba = 1)
   AND EXISTS (SELECT 1 FROM #i WHERE Columna = 'inactivo'   AND Categoria = 'D_PENDIENTE' AND Cuadros IS NULL)
    BEGIN SET @ok += 1; PRINT N'OK 4 D_PENDIENTE: sin uso, @ no contable y cuadro inactivo'; END
ELSE PRINT N'FALLA 4';

/* 5. Una observación INFO por categoría, con el número de columnas */
SET @total += 1;
IF (SELECT COUNT(*) FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Tipo = 'INVENTARIO_INDICADORES' AND Severidad = 'INFO'
       AND Proceso = 'BASESIS_INDICADORES') = 4
   AND EXISTS (SELECT 1 FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = @lote AND Clave = N'Categoria=C_CARGAR' AND Filas = 3)
   AND (SELECT COUNT(*) FROM #i) = 12
    BEGIN SET @ok += 1; PRINT N'OK 5 4 observaciones INVENTARIO_INDICADORES (una por categoría) y las 12 columnas devueltas'; END
ELSE PRINT N'FALLA 5';

/* 6. Errores: 'I' sin lote y opción no válida */
SET @total += 1; SET @falla = 0;
BEGIN TRY EXEC dbo.sp_baseSisIndicadores @i_opcion = 'I'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50110 SET @falla += 1; END CATCH
BEGIN TRY EXEC dbo.sp_baseSisIndicadores @i_opcion = 'X'; END TRY
BEGIN CATCH IF ERROR_NUMBER() = 50111 SET @falla += 1; END CATCH
IF @falla = 2 BEGIN SET @ok += 1; PRINT N'OK 6 I sin lote: 50110; opción no válida: 50111'; END ELSE PRINT N'FALLA 6';

/* 7. El rol ejecuta I aunque no puede leer el catálogo */
IF DATABASE_PRINCIPAL_ID(N'etl_prueba') IS NULL CREATE USER etl_prueba WITHOUT LOGIN;
IF IS_ROLEMEMBER(N'etl_carga', N'etl_prueba') = 0 ALTER ROLE etl_carga ADD MEMBER etl_prueba;
DELETE FROM #i;
SET @falla = 0;
EXECUTE AS USER = N'etl_prueba';
    INSERT INTO #i EXEC dbo.sp_baseSisIndicadores @i_opcion = 'I', @i_loteCarga = @lote;
    BEGIN TRY DECLARE @n int = (SELECT COUNT(*) FROM dbo.CuadroFila); END TRY
    BEGIN CATCH SET @falla = 1; END CATCH
REVERT;
SET @total += 1;
IF (SELECT COUNT(*) FROM #i) = 12 AND @falla = 1
    BEGIN SET @ok += 1; PRINT N'OK 7 el rol ejecuta I (EXECUTE AS OWNER) y no lee CuadroFila directamente'; END
ELSE PRINT N'FALLA 7';
ALTER ROLE etl_carga DROP MEMBER etl_prueba;
DROP USER etl_prueba;

EXEC dbo.sp_baseSisIndicadores @i_opcion = 'T';
DELETE FROM dbo.CuadroFilaTermino;
DELETE FROM dbo.CuadroFila;
DELETE FROM dbo.Cuadro;
DELETE FROM dbo.IndicadorFin;
DELETE FROM dbo.ObservacionesCargaTmp WHERE ObservacionID > @obsDesde;

PRINT CONCAT(N'==> Fase 2 (inventario de indicadores): ', @ok, N' de ', @total, N' pruebas OK');
IF @ok < @total THROW 50091, N'Fallaron pruebas del inventario.', 1;
GO
