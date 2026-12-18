# =====================================================================================
# ETL RStudio · Fase 0 — Pruebas de comun.R contra LocalDB (nunca contra el servidor)
#
#   $env:ETL_SQL_SERVER='(localdb)\MSSQLLocalDB'; Rscript tools/etl/r/pruebas_comun.R
#
# Requiere db/etl/localdb/00_base_vacia.sql, 00_registro_carga.sql y 01_seguridad_etl.sql.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
})

ok <- 0L; total <- 0L
probar <- function(nombre, cond) {
  total <<- total + 1L
  if (isTRUE(cond)) { ok <<- ok + 1L; message("OK    ", nombre) } else message("FALLA ", nombre)
}
falla <- function(expr) inherits(tryCatch(expr, error = function(e) e), "error")

# --- Sin conexión ---
probar("fecha_a_fechaid igual a dbo.fn_fechaid (2024-01 = 27058, 2026-08 = 28001)",
       identical(fecha_a_fechaid(c("2024-01-15", "2026-08-01")), c(27058L, 28001L)))
probar("fin_de_mes en diciembre y febrero bisiesto",
       identical(fin_de_mes(c("2025-12-03", "2024-02-10")), as.Date(c("2025-12-31", "2024-02-29"))))
probar("normalizar_ruc completa ceros, limpia y deja NA",
       identical(normalizar_ruc(c(190021769001, " 1792205239001 ", "", NA, "0190-021769-001")),
                 c("0190021769001", "1792205239001", NA, NA, "0190021769001")))
probar("nuevo_lote tiene forma de uniqueidentifier v4",
       grepl("^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}$", nuevo_lote()))
tmp <- tempfile(); writeLines("abc", tmp)
probar("hash_archivo devuelve SHA-256 de 64 caracteres", nchar(hash_archivo(tmp)) == 64L)
probar("info_archivo falla si no existe el archivo", falla(info_archivo(file.path(tempdir(), "no_existe.rds"))))
probar("escribir_tmp rechaza tablas que no son Tmp", falla(escribir_tmp(NULL, "B11", data.frame(a = 1))))
probar("ejecutar_sp rechaza nombres con inyección", falla(ejecutar_sp(NULL, "sp_x; DROP TABLE B11", "T")))
probar("ejecutar_sp rechaza opciones inválidas", falla(ejecutar_sp(NULL, "sp_prueba", "T'--")))
withr_env <- function(vars, expr) {
  viejo <- Sys.getenv(names(vars), unset = NA)
  do.call(Sys.setenv, as.list(vars)); on.exit({
    for (n in names(viejo)) if (is.na(viejo[[n]])) Sys.unsetenv(n) else do.call(Sys.setenv, setNames(list(viejo[[n]]), n))
  })
  expr
}
probar("conectar rechaza el usuario sa",
       withr_env(c(ETL_SQL_USER = "sa", ETL_SQL_PASSWORD = "x"), falla(conectar())))

# --- Con LocalDB ---
con <- conectar()
on.exit(DBI::dbDisconnect(con))
if (!identical(DBI::dbGetQuery(con, "SELECT CAST(SERVERPROPERTY('IsLocalDB') AS int) AS l")$l, 1L))
  stop("Estas pruebas solo corren en LocalDB.")

invisible(DBI::dbExecute(con, "DROP TABLE IF EXISTS dbo.TmpPrueba"))
invisible(DBI::dbExecute(con, "CREATE TABLE dbo.TmpPrueba (fecha date NOT NULL, RUC varchar(13) NOT NULL, nombre nvarchar(100) NULL, valor decimal(38,4) NULL)"))
invisible(DBI::dbExecute(con, "CREATE OR ALTER PROCEDURE dbo.sp_prueba @i_opcion varchar(5), @i_loteCarga uniqueidentifier = NULL, @i_fechaid int = NULL,
  @i_archivoOrigen nvarchar(260) = NULL, @i_fechaArchivo datetime2(0) = NULL, @i_hashArchivo varchar(64) = NULL AS
  BEGIN SET NOCOUNT ON;
    IF @i_opcion = 'R' SELECT fecha, COUNT(*) AS filas, SUM(valor) AS total, @i_loteCarga AS lote, @i_fechaid AS fechaid, @i_archivoOrigen AS archivo, @i_hashArchivo AS hash
                       FROM dbo.TmpPrueba GROUP BY fecha ORDER BY fecha;
    IF @i_opcion = 'T' TRUNCATE TABLE dbo.TmpPrueba;
  END"))

lote <- nuevo_lote()
archivo <- info_archivo(tmp)

probar("observar escribe una observación completa",
       observar(con, lote, "COLOCACIONES", "RESUMEN_CARGA", "INFO", detalle = "Prueba con tildes: Tamaño, Cañar",
                archivo = archivo, fechaid = 27058, clave = "cod_can=1302", filas = 3, valor = 1234.5678,
                accion = "ninguna"))
probar("observar escribe con los campos opcionales vacíos",
       observar(con, lote, "BASESECTOR", "SECTOR_NO_CUADRA", "AVISO"))
fila <- DBI::dbGetQuery(con, "SELECT TOP 1 * FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = ? AND Tipo = 'RESUMEN_CARGA'",
                        params = list(lote))
probar("observar guarda tildes, hash, fecha del archivo y valor de control",
       nrow(fila) == 1L && fila$Detalle == "Prueba con tildes: Tamaño, Cañar" && fila$HashArchivo == archivo$hash &&
         !is.na(fila$FechaArchivo) && abs(as.numeric(fila$ValorControl) - 1234.5678) < 1e-6 && fila$FechaID == 27058L)
probar("observar no lanza error si no puede escribir (devuelve FALSE)",
       identical(suppressWarnings(observar(con, "no-es-guid", "COLOCACIONES", "X", "INFO")), FALSE))

r <- tryCatch(proteger(con, lote, "CAPTACIONES", "leer rds", stop("archivo dañado"), archivo), error = function(e) e)
err <- DBI::dbGetQuery(con, "SELECT Detalle FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = ? AND Tipo = 'ERROR_EXTRACCION' AND Severidad = 'ERROR'",
                       params = list(lote))
probar("proteger registra ERROR_EXTRACCION y vuelve a lanzar el error",
       inherits(r, "error") && nrow(err) == 1L && err$Detalle == "leer rds: archivo dañado")

df <- data.frame(fecha = as.Date(rep(c("2024-01-31", "2024-02-29"), c(3, 2))),
                 RUC = normalizar_ruc(c(190021769001, 1792205239001, 1690012606001, 190021769001, 1792205239001)),
                 nombre = c("Coop. Cañar", "Banco A", "Banco B", "Coop. Cañar", "Banco A"),
                 valor = c(1.5, 0, 2.25, 10, NA))
n <- suppressMessages(escribir_tmp(con, "TmpPrueba", df))
res <- ejecutar_sp(con, "sp_prueba", "R", lote = lote, fechaid = 27058,
                  archivo = list(ruta = "C:\\datos\\prueba.rds", fecha = Sys.time(), hash = strrep("a", 64)))
probar("escribir_tmp escribe por mes y devuelve las filas", n == 5L)
probar("ejecutar_sp devuelve el resultado con los parámetros",
       nrow(res) == 2L && identical(as.integer(res$filas), c(3L, 2L)) &&
         abs(sum(as.numeric(res$total)) - 13.75) < 1e-9 && toupper(res$lote[1]) == lote && res$fechaid[1] == 27058L &&
         res$archivo[1] == "C:\\datos\\prueba.rds" && res$hash[1] == strrep("a", 64))
probar("los ceros se guardan y los NA quedan NULL",
       DBI::dbGetQuery(con, "SELECT SUM(CASE WHEN valor = 0 THEN 1 ELSE 0 END) AS ceros, SUM(CASE WHEN valor IS NULL THEN 1 ELSE 0 END) AS nulos FROM dbo.TmpPrueba")
       |> (\(x) x$ceros == 1L && x$nulos == 1L)())
probar("los RUC conservan el 0 inicial y el texto sus tildes",
       DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM dbo.TmpPrueba WHERE RUC = '0190021769001' AND nombre = N'Coop. Cañar'")$n == 2L)
vacio <- ejecutar_sp(con, "sp_prueba", "T")
probar("ejecutar_sp sin resultado devuelve un data.frame vacío",
       is.data.frame(vacio) && nrow(vacio) == 0L &&
         DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM dbo.TmpPrueba")$n == 0L)

invisible(DBI::dbExecute(con, "DROP PROCEDURE dbo.sp_prueba"))
invisible(DBI::dbExecute(con, "DROP TABLE dbo.TmpPrueba"))
invisible(DBI::dbExecute(con, "DELETE FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = ?", params = list(lote)))

message(sprintf("==> comun.R: %d de %d pruebas OK", ok, total))
if (ok < total) quit(status = 1)
