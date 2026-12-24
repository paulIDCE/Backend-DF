# =====================================================================================
# ETL RStudio · Fase 2 — inventario de las columnas calculadas de base_sis.rds (ETL 4, solo lectura)
#
#   Rscript tools/etl/r/inventario_baseSisIndicadores.R [--desde=2024-01] [--hasta=AAAA-MM]
#                                                       [--archivo=RUTA] [--salida=RUTA.csv]
#
# Perfila cada columna de base_sis.rds que no es una cuenta @<código numérico> ni un dato de la
# entidad (ETL 3): valores no nulos, no finitos, distintos, ceros, rango, meses y entidades con
# dato y tipos de entidad que la traen. Escribe el perfil en dbo.TmpBaseSisInventario y
# sp_baseSisIndicadores 'I' lo clasifica contra el catálogo (A_DESCARTAR, B_EN_BD, C_CARGAR,
# D_PENDIENTE). El resultado queda en un CSV (por defecto db/etl/inventario/basesis_indicadores.csv)
# y el resumen en ObservacionesCargaTmp. No toca ninguna tabla de la API.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
  cargar_entorno(dirname(archivo))
  RAIZ <<- normalizePath(file.path(dirname(archivo), "..", "..", ".."), winslash = "/")
})

PROCESO <- "BASESIS_INDICADORES"
SP      <- "sp_baseSisIndicadores"
NO_INDICADOR <- c("Periodo", "fec", "fecha", "FechaID", "mes", "year", "a\u00f1o",
                  "RUC", "Tipo_entidad", "Tipoentidad", "cod_tipo_entidad", "segmento", "cod_entidad", "cod_ifi",
                  "Estado", "Nom_Efi", "DPA_PR", "Tama\u00f1o", "cod_tama\u00f1o", "IFI", "MatchP")

perfilar <- function(d, columnas) {
  ultimo <- d$FechaID == max(d$FechaID)
  tipos <- d$Tipoentidad
  rbindlist(lapply(seq_along(columnas), function(k) {
    nombre <- columnas[k]
    x <- d[[nombre]]
    numerica <- is.numeric(x)
    presente <- !is.na(x)
    finito <- if (numerica) is.finite(x) else presente
    v <- if (numerica) x[finito] else x[presente]
    data.table(
      Columna            = nombre,
      Posicion           = match(nombre, names(d)),
      TipoR              = if (is.integer(x)) "integer" else if (numerica) "numeric" else class(x)[1],
      EsArroba           = startsWith(nombre, "@"),
      Filas              = length(x),
      NoNulos            = sum(presente),
      NoFinitos          = if (numerica) sum(presente & !finito) else 0L,
      Distintos          = uniqueN(v),
      Ceros              = if (numerica) sum(v == 0) else 0L,
      Minimo             = if (numerica && length(v)) as.numeric(min(v)) else NA_real_,
      Maximo             = if (numerica && length(v)) as.numeric(max(v)) else NA_real_,
      Promedio           = if (numerica && length(v)) mean(as.numeric(v)) else NA_real_,
      MesesConDato       = uniqueN(d$FechaID[presente]),
      EntidadesUltimoMes = sum(presente & ultimo),
      TiposEntidad       = substr(paste(sort(unique(as.character(tipos[presente]))), collapse = ", "), 1, 200),
      DesdeFechaID       = min(d$FechaID),
      HastaFechaID       = max(d$FechaID)
    )
  }))
}

desde  <- mes_a_fecha(argumento("desde", "2024-01"))
hasta  <- mes_a_fecha(argumento("hasta"))
ruta   <- argumento("archivo", ruta_rds("base_sis.rds"))
salida <- argumento("salida", file.path(RAIZ, "db", "etl", "inventario", "basesis_indicadores.csv"))

inicio <- Sys.time()
con  <- conectar()
lote <- nuevo_lote()
message("Lote ", lote, " | ", PROCESO)
archivo <- proteger(con, lote, PROCESO, "leer archivo", info_archivo(ruta))
anotar  <- function(tipo, severidad, ...) observar(con, lote, PROCESO, tipo, severidad, archivo = archivo, ...)

d <- proteger(con, lote, PROCESO, "readRDS", as.data.table(readRDS(ruta)), archivo)
columnas_rds <- ncol(d)
if (!all(c("Periodo", "Tipoentidad") %in% names(d))) {
  anotar("COLUMNA_FALTANTE", "ERROR", detalle = "Faltan Periodo o Tipoentidad en el .rds", accion = "Inventario detenido")
  stop("Faltan Periodo o Tipoentidad.")
}
d[, fecha := as.Date(format(Periodo, "%Y-%m-%d", tz = attr(Periodo, "tzone") %||% ""))]
d <- d[fecha >= desde & (is.na(hasta) | fecha <= hasta)]
if (!nrow(d)) {
  anotar("RESUMEN_CARGA", "ERROR", filas = 0L, detalle = "El período pedido no tiene filas en el .rds", accion = "Revisar --desde/--hasta")
  stop("El período pedido no tiene filas.")
}
d[, FechaID := fecha_a_fechaid(fecha)]

columnas <- setdiff(names(d), NO_INDICADOR)
columnas <- columnas[!grepl("^@[0-9]{1,9}$", columnas)]
message(sprintf("Columnas del .rds: %d | a inventariar: %d | filas en el período: %d | meses: %d",
                columnas_rds, length(columnas), nrow(d), uniqueN(d$FechaID)))

perfil <- proteger(con, lote, PROCESO, "perfilar", perfilar(d, columnas), archivo)
rm(d); invisible(gc())

invisible(proteger(con, lote, PROCESO, "vaciar Tmp", ejecutar_sp(con, SP, "T", lote = lote, archivo = archivo), archivo))
escritas <- proteger(con, lote, PROCESO, "escribir TmpBaseSisInventario",
                     escribir_tmp(con, "TmpBaseSisInventario", perfil, por = NULL), archivo)
r <- as.data.table(proteger(con, lote, PROCESO, "clasificar (I)", ejecutar_sp(con, SP, "I", lote = lote, archivo = archivo), archivo))

dir.create(dirname(salida), recursive = TRUE, showWarnings = FALSE)
fwrite(r, salida, bom = TRUE)

resumen <- r[, .(Columnas = .N, Arroba = sum(EsArroba)), keyby = .(Categoria, Motivo)]
print(resumen)
segundos <- round(as.numeric(difftime(Sys.time(), inicio, units = "secs")))
conteo <- r[, .N, keyby = Categoria]
anotar("RESUMEN_CARGA", "INFO", filas = escritas,
       clave = sprintf("%s a %s", format(desde, "%Y-%m"), format(fechaid_a_fecha(max(perfil$HastaFechaID)), "%Y-%m")),
       detalle = sprintf("Columnas del .rds %d; inventariadas %d; %s; %d s. Detalle en %s", columnas_rds, escritas,
                         paste(sprintf("%s %d", conteo$Categoria, conteo$N), collapse = ", "), segundos, basename(salida)),
       accion = "Revisar C_CARGAR y D_PENDIENTE con negocio")
message(sprintf("==> %s: %d columnas inventariadas (%s) en %d s. CSV: %s. Lote %s", PROCESO, escritas,
                paste(sprintf("%s %d", conteo$Categoria, conteo$N), collapse = ", "), segundos, salida, lote))
DBI::dbDisconnect(con)
