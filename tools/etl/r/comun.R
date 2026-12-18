# =====================================================================================
# ETL RStudio -> idce_bco_coop · funciones comunes de los cinco etl_<proceso>.R
#
# Conexión: solo por variables de entorno, de Windows o de tools/etl/r/.Renviron (copia de
# .Renviron.example; está en .gitignore). Sin ETL_SQL_USER se usa la autenticación de Windows.
# Nunca usar `sa`.
#
#   ETL_SQL_SERVER      servidor (obligatoria), p. ej. 192.168.1.5
#   ETL_SQL_DATABASE    base (por defecto idce_bco_coop)
#   ETL_SQL_USER        usuario SQL del rol etl_carga (db/etl/01_seguridad_etl.sql)
#   ETL_SQL_PASSWORD    su contraseña
#   ETL_ODBC_DRIVER     driver ODBC (por defecto el más nuevo entre 18 y 17)
#   ETL_SQL_ENCRYPT     yes/no (por defecto: yes con el driver 18, no con el 17)
#   ETL_SQL_TRUST_CERT  yes/no (por defecto no)
#   ETL_RDS_DIR         carpeta de los .rds
#   ETL_RENVIRON        otro archivo de variables, o `ninguno` (solo se lee de la sesión)
#
# Paquetes: DBI, odbc, data.table, digest.
# =====================================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(odbc)
  library(data.table)
})

PROCESOS    <- c("COLOCACIONES", "CAPTACIONES", "BASESIS", "BASESIS_INDICADORES", "BASESECTOR")
SEVERIDADES <- c("INFO", "AVISO", "ERROR")
FECHA_BASE  <- as.Date("1950-01-01")   # dbo.fn_fechaid: días desde esta fecha al fin de mes

# Lee <carpeta>/.Renviron si existe; sus valores reemplazan a los de la sesión.
# ETL_RENVIRON=<ruta> lee otro archivo; ETL_RENVIRON=ninguno no lee ninguno (pruebas en LocalDB).
cargar_entorno <- function(carpeta) {
  archivo <- Sys.getenv("ETL_RENVIRON", unset = file.path(carpeta, ".Renviron"))
  if (identical(archivo, "ninguno") || !file.exists(archivo)) return(invisible(FALSE))
  readRenviron(archivo)
  invisible(TRUE)
}

env <- function(nombre, defecto = NA_character_) {
  v <- Sys.getenv(nombre, unset = "")
  if (nzchar(v)) v else defecto
}

elegir_driver <- function() {
  pedido <- env("ETL_ODBC_DRIVER")
  if (!is.na(pedido)) return(pedido)
  disponibles <- unique(odbc::odbcListDrivers()$name)
  for (d in c("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server"))
    if (d %in% disponibles) return(d)
  stop("No hay ODBC Driver 17 ni 18 for SQL Server instalado.", call. = FALSE)
}

conectar <- function() {
  servidor <- env("ETL_SQL_SERVER")
  if (is.na(servidor)) stop("Falta la variable de entorno ETL_SQL_SERVER.", call. = FALSE)
  driver  <- elegir_driver()
  usuario <- env("ETL_SQL_USER")
  if (!is.na(usuario) && tolower(usuario) == "sa")
    stop("El ETL no se conecta con 'sa': usar un usuario del rol etl_carga.", call. = FALSE)

  args <- list(
    odbc::odbc(),
    Driver   = driver,
    Server   = servidor,
    Database = env("ETL_SQL_DATABASE", "idce_bco_coop"),
    Encrypt  = env("ETL_SQL_ENCRYPT", if (grepl("18", driver)) "yes" else "no"),
    TrustServerCertificate = env("ETL_SQL_TRUST_CERT", "no"),
    encoding = "UTF-8"
  )
  if (is.na(usuario)) {
    args$Trusted_Connection <- "yes"
  } else {
    clave <- env("ETL_SQL_PASSWORD")
    if (is.na(clave)) stop("Falta ETL_SQL_PASSWORD para el usuario ", usuario, ".", call. = FALSE)
    args$UID <- usuario
    args$PWD <- clave
  }
  do.call(DBI::dbConnect, args)
}

# Identificador de la ejecución (uniqueidentifier). UUID v4 sin depender de la conexión.
nuevo_lote <- function() {
  h <- sprintf("%02x", sample(0:255, 16, replace = TRUE))
  h[7] <- sprintf("%02x", bitwOr(bitwAnd(strtoi(h[7], 16L), 0x0F), 0x40))
  h[9] <- sprintf("%02x", bitwOr(bitwAnd(strtoi(h[9], 16L), 0x3F), 0x80))
  toupper(paste0(paste(h[1:4], collapse = ""), "-", paste(h[5:6], collapse = ""), "-",
                 paste(h[7:8], collapse = ""), "-", paste(h[9:10], collapse = ""), "-",
                 paste(h[11:16], collapse = "")))
}

hash_archivo <- function(ruta) digest::digest(file = ruta, algo = "sha256")

info_archivo <- function(ruta) {
  if (!file.exists(ruta)) stop("No existe el archivo: ", ruta, call. = FALSE)
  list(ruta = normalizePath(ruta, winslash = "\\"),
       fecha = file.mtime(ruta),
       hash = hash_archivo(ruta))
}

ruta_rds <- function(nombre) {
  carpeta <- env("ETL_RDS_DIR")
  if (is.na(carpeta)) stop("Falta la variable de entorno ETL_RDS_DIR.", call. = FALSE)
  file.path(carpeta, nombre)
}

fin_de_mes <- function(fecha) {
  fecha <- as.Date(fecha)
  a <- as.integer(format(fecha, "%Y"))
  m <- as.integer(format(fecha, "%m"))
  as.Date(sprintf("%04d-%02d-01", a + (m == 12L), m %% 12L + 1L)) - 1L
}

# Igual que dbo.fn_fechaid(EOMONTH(fecha)).
fecha_a_fechaid <- function(fecha) as.integer(fin_de_mes(fecha) - FECHA_BASE)

# RUC de 13 dígitos como en Ifi.RUC: quita lo que no es dígito y completa con ceros a la izquierda
# (el .rds a veces lo trae numérico y pierde el 0 inicial). Vacío -> NA; más de 13 se deja igual
# para que la validación lo marque.
normalizar_ruc <- function(x) {
  x <- gsub("[^0-9]", "", as.character(x))
  x[is.na(x) | !nzchar(x)] <- NA_character_
  corto <- !is.na(x) & nchar(x) < 13L
  x[corto] <- paste0(strrep("0", 13L - nchar(x[corto])), x[corto])
  x
}

recortar <- function(x, n) if (is.null(x) || is.na(x)) NA_character_ else substr(as.character(x), 1L, n)

# Una fila en dbo.ObservacionesCargaTmp. Nunca lanza error: si no puede escribir, avisa por
# consola, para no tapar el error original de la carga.
observar <- function(con, lote, proceso, tipo, severidad, detalle = NULL, archivo = NULL,
                     fechaid = NULL, clave = NULL, filas = NULL, valor = NULL, accion = NULL,
                     origen = "R") {
  stopifnot(proceso %in% PROCESOS, severidad %in% SEVERIDADES)
  sql <- "INSERT INTO dbo.ObservacionesCargaTmp
            (LoteCarga, Proceso, ArchivoOrigen, FechaArchivo, HashArchivo, FechaID, Origen,
             Tipo, Severidad, Clave, Detalle, Filas, ValorControl, Accion)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
  params <- list(
    lote, proceso,
    recortar(archivo$ruta, 260L),
    if (is.null(archivo$fecha)) NA_character_ else format(archivo$fecha, "%Y-%m-%d %H:%M:%S"),
    recortar(archivo$hash, 64L),
    if (is.null(fechaid)) NA_integer_ else as.integer(fechaid),
    origen, recortar(tipo, 40L), severidad,
    recortar(clave, 400L), recortar(detalle, 1000L),
    if (is.null(filas)) NA_integer_ else as.integer(filas),
    if (is.null(valor)) NA_real_ else as.numeric(valor),
    recortar(accion, 400L)
  )
  ok <- tryCatch({ DBI::dbExecute(con, sql, params = params); TRUE },
                 error = function(e) {
                   warning("No se pudo registrar la observación ", tipo, ": ", conditionMessage(e),
                           call. = FALSE)
                   FALSE
                 })
  invisible(ok)
}

# Evalúa `expr`; si falla, registra ERROR_EXTRACCION con el paso y vuelve a lanzar el error.
proteger <- function(con, lote, proceso, paso, expr, archivo = NULL) {
  tryCatch(expr, error = function(e) {
    observar(con, lote, proceso, "ERROR_EXTRACCION", "ERROR",
             detalle = paste0(paso, ": ", conditionMessage(e)), archivo = archivo,
             accion = "Carga detenida; corregir y repetir")
    stop(e)
  })
}

# Escribe df en dbo.<tabla> (debe existir y llamarse Tmp...). Si df tiene la columna `por`,
# escribe un mes a la vez, cada uno en su transacción. Devuelve las filas escritas.
escribir_tmp <- function(con, tabla, df, por = "fecha", filas_lote = 50000L) {
  if (!grepl("^Tmp[A-Za-z]+$", tabla)) stop("Tabla no permitida para el ETL: ", tabla, call. = FALSE)
  destino <- DBI::Id(schema = "dbo", table = tabla)
  if (!DBI::dbExistsTable(con, destino)) stop("No existe dbo.", tabla, call. = FALSE)
  df <- as.data.frame(df)
  if (!nrow(df)) return(0L)

  grupos <- if (!is.null(por) && por %in% names(df)) split(df, df[[por]], drop = TRUE) else list(todo = df)
  total <- 0L
  for (i in seq_along(grupos)) {
    parte <- grupos[[i]]
    DBI::dbWithTransaction(con, {
      DBI::dbWriteTable(con, destino, parte, append = TRUE, batch_rows = filas_lote)
    })
    total <- total + nrow(parte)
    message(sprintf("  %s %s: %s filas", tabla, names(grupos)[i], format(nrow(parte), big.mark = ".", decimal.mark = ",")))
  }
  total
}

argumento <- function(nombre, defecto = NA_character_) {
  a <- commandArgs(trailingOnly = TRUE)
  v <- sub(paste0("^--", nombre, "="), "", a[startsWith(a, paste0("--", nombre, "="))])
  if (length(v)) v[1] else defecto
}

mes_a_fecha <- function(x) if (is.na(x)) as.Date(NA) else as.Date(paste0(substr(x, 1, 7), "-01"))

# Etapa A de un .rds: lote -> leer y preparar -> sp 'T' -> escribir mes por mes -> 'V' -> 'R' y cuadre
# -> RESUMEN_CARGA.
# preparar(d, anotar): recibe el .rds ya filtrado al período (con fecha, FechaID y RUC normalizado) y
#   devuelve una lista con nombre de Tmp -> data.table; la primera es la que se cuadra contra 'R'.
#   anotar(tipo, severidad, ...) escribe una observación del lote (mismos argumentos que observar()).
# medidas: columnas de la primera Tmp que se cuadran; total: la que va como ValorControl.
# meses_defecto: sin --desde, carga los últimos N meses del .rds (NA = desde 2024-01).
# Argumentos de línea: --desde=AAAA-MM, --hasta=AAAA-MM, --archivo=RUTA.
# Devuelve el número de observaciones ERROR del lote.
etapa_a <- function(proceso, sp, nombre_rds, preparar, medidas, total, meses_defecto = NA) {
  desde <- mes_a_fecha(argumento("desde", if (is.na(meses_defecto)) "2024-01" else NA_character_))
  hasta <- mes_a_fecha(argumento("hasta"))
  ruta  <- argumento("archivo")
  if (is.na(ruta)) ruta <- ruta_rds(nombre_rds)

  inicio <- Sys.time()
  con  <- conectar()
  lote <- nuevo_lote()
  message("Lote ", lote, " | ", proceso)

  archivo <- proteger(con, lote, proceso, "leer archivo", info_archivo(ruta))
  anotar  <- function(tipo, severidad, ...) observar(con, lote, proceso, tipo, severidad, archivo = archivo, ...)
  d <- proteger(con, lote, proceso, "readRDS", data.table::as.data.table(readRDS(ruta)), archivo)
  filas_rds <- nrow(d)

  if (!"Periodo" %in% names(d)) {
    anotar("COLUMNA_FALTANTE", "ERROR", detalle = "Falta la columna Periodo en el .rds", accion = "Carga detenida")
    stop("Falta la columna Periodo.")
  }
  # fec, mes y year/año no pasan a la Tmp porque repiten Periodo; se comprueba que sigan siéndolo.
  d[, fecha := as.Date(format(Periodo, "%Y-%m-%d", tz = attr(Periodo, "tzone") %||% ""))]
  anio <- intersect(c("year", "a\u00f1o"), names(d))[1]
  if ("mes" %in% names(d) && !is.na(anio)) {
    distintas <- d[mes != as.integer(format(fecha, "%m")) | get(anio) != as.integer(format(fecha, "%Y")), .N]
    if (distintas > 0)
      anotar("COLUMNA_NO_IDENTICA", "AVISO", filas = distintas,
             detalle = paste0("mes/", anio, " no coinciden con Periodo en algunas filas; se usa Periodo"),
             accion = "Revisar el R de origen")
  }

  if (is.na(desde)) {
    ultimo <- max(d$fecha, na.rm = TRUE)
    desde <- seq(ultimo, by = "-1 month", length.out = meses_defecto)[meses_defecto]
  }
  message("Período: desde ", format(desde, "%Y-%m"), if (!is.na(hasta)) paste0(" hasta ", format(hasta, "%Y-%m")))

  d <- d[fecha >= desde & (is.na(hasta) | fecha <= hasta)]
  d[, FechaID := fecha_a_fechaid(fecha)]
  if ("RUC" %in% names(d)) d[, RUC := normalizar_ruc(RUC)]
  tablas <- proteger(con, lote, proceso, "preparar", preparar(d, anotar), archivo)
  rm(d)
  t <- tablas[[1]]
  message("Filas del .rds: ", filas_rds, " | en el período: ",
          paste(sprintf("%s %s", names(tablas), vapply(tablas, nrow, 1L)), collapse = ", "),
          " | meses: ", data.table::uniqueN(t$FechaID))

  if (!nrow(t)) {
    anotar("RESUMEN_CARGA", "ERROR", filas = 0L,
           detalle = "El período pedido no tiene filas en el .rds", accion = "Revisar --desde/--hasta")
    stop("El período pedido no tiene filas.")
  }

  invisible(proteger(con, lote, proceso, "vaciar Tmp", ejecutar_sp(con, sp, "T", lote = lote, archivo = archivo), archivo))
  escritas <- integer()
  for (tabla in names(tablas)) {
    x <- tablas[[tabla]]
    escritas[tabla] <- proteger(con, lote, proceso, paste("escribir", tabla),
                                escribir_tmp(con, tabla, x, por = if ("fecha" %in% names(x)) "fecha" else "FechaID"),
                                archivo)
  }

  message("Validando en SQL...")
  validacion <- proteger(con, lote, proceso, "validar (V)", ejecutar_sp(con, sp, "V", lote = lote, archivo = archivo), archivo)
  if (nrow(validacion)) print(validacion) else message("Sin observaciones de la validación.")

  # Cuadre: filas y sumas por mes de la Tmp contra el .rds. Tolerancia: redondeo a 4 decimales por fila.
  sql <- proteger(con, lote, proceso, "cuadre (R)", ejecutar_sp(con, sp, "R", lote = lote, archivo = archivo), archivo)
  rds <- t[, c(list(Filas = .N), lapply(.SD, sum)), by = FechaID, .SDcols = medidas]
  cuadre <- merge(rds, data.table::as.data.table(sql)[, c("FechaID", "Filas", medidas), with = FALSE],
                  by = "FechaID", all = TRUE, suffixes = c("_rds", "_tmp"))
  cuadre[, ok := !is.na(Filas_rds) & !is.na(Filas_tmp) & Filas_rds == Filas_tmp]
  for (m in medidas) {
    dif <- abs(cuadre[[paste0(m, "_rds")]] - as.numeric(cuadre[[paste0(m, "_tmp")]]))
    cuadre[, ok := ok & !is.na(dif) & dif <= 0.01 + 0.00005 * Filas_rds]
  }
  for (i in which(!cuadre$ok)) {
    r <- cuadre[i]
    anotar("CUADRE_NO_COINCIDE", "ERROR", fechaid = r$FechaID,
           filas = r$Filas_tmp, valor = as.numeric(r[[paste0(total, "_tmp")]]),
           detalle = sprintf("Filas .rds %s / Tmp %s; %s .rds %.4f / Tmp %.4f", r$Filas_rds, r$Filas_tmp, total,
                             r[[paste0(total, "_rds")]], as.numeric(r[[paste0(total, "_tmp")]])),
           accion = "Mes no apto para la etapa B; repetir la carga")
  }
  cuadre_ok <- all(cuadre$ok)

  contar <- function(sev) DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = ? AND Severidad = ?",
                                          params = list(lote, sev))$n
  errores <- contar("ERROR")
  avisos  <- contar("AVISO")
  segundos <- round(as.numeric(difftime(Sys.time(), inicio, units = "secs")))
  destino <- paste(sprintf("%s %d", names(escritas), escritas), collapse = ", ")

  anotar("RESUMEN_CARGA", if (errores > 0) "ERROR" else "INFO",
         filas = escritas[[1]], valor = sum(t[[total]]),
         clave = sprintf("%s a %s", format(min(t$fecha %||% fechaid_a_fecha(t$FechaID)), "%Y-%m"),
                         format(max(t$fecha %||% fechaid_a_fecha(t$FechaID)), "%Y-%m")),
         detalle = sprintf(paste("Filas .rds %d; en el período %d; escritas en %s; meses %d;",
                                 "cuadre %s; errores %d; avisos %d; %d s. ValorControl = suma de %s"),
                           filas_rds, nrow(t), destino, nrow(cuadre),
                           if (cuadre_ok) "OK" else "NO COINCIDE", errores, avisos, segundos, total),
         accion = if (errores > 0) "Corregir los ERROR antes de la etapa B (o cargar sin esos meses)" else "Lista para la etapa B")

  message(sprintf("==> %s: %s, %d meses, cuadre %s, %d errores, %d avisos (%d s). Lote %s",
                  proceso, destino, nrow(cuadre), if (cuadre_ok) "OK" else "NO COINCIDE",
                  errores, avisos, segundos, lote))
  if (errores > 0)
    print(DBI::dbGetQuery(con, "SELECT FechaID, Tipo, Clave, Detalle FROM dbo.ObservacionesCargaTmp
                                WHERE LoteCarga = ? AND Severidad = 'ERROR' AND Tipo <> 'RESUMEN_CARGA' ORDER BY FechaID",
                          params = list(lote)))
  DBI::dbDisconnect(con)
  invisible(errores)
}

fechaid_a_fecha <- function(fechaid) {
  f <- FECHA_BASE + as.integer(fechaid)
  as.Date(format(f, "%Y-%m-01"))
}

# Etapa A de un .rds que ya viene en largo (colocaciones, captaciones): una sola Tmp con las mismas
# columnas. columnas: nombres en el .rds (sin Periodo), en el orden de la Tmp;
# renombrar: c(nombre_rds = "nombre_tmp"); enteras: se redondean (VALOR_NO_ENTERO si traían decimales).
etapa_a_tabular <- function(proceso, sp, tmp, nombre_rds, columnas, medidas, total,
                            renombrar = character(), enteras = character()) {
  preparar <- function(d, anotar) {
    faltan <- setdiff(columnas, names(d))
    if (length(faltan)) {
      anotar("COLUMNA_FALTANTE", "ERROR", detalle = paste("Faltan columnas en el .rds:", paste(faltan, collapse = ", ")),
             accion = "Carga detenida")
      stop("Faltan columnas: ", paste(faltan, collapse = ", "))
    }
    t <- d[, c("fecha", "FechaID", columnas), with = FALSE]
    if (length(renombrar)) data.table::setnames(t, names(renombrar), unname(renombrar))
    for (e in enteras) {
      n <- t[get(e) != round(get(e)), .N]
      if (n > 0)
        anotar("VALOR_NO_ENTERO", "AVISO", clave = e, filas = n,
               detalle = paste0(e, " trae decimales en ", n, " filas"), accion = "Se redondea al entero")
      t[, (e) := round(get(e))]
    }
    stats::setNames(list(t), tmp)
  }
  etapa_a(proceso, sp, nombre_rds, preparar, medidas, total)
}

# EXEC dbo.<sp> @i_opcion, @i_loteCarga, @i_fechaid y los datos del .rds (`archivo`, de info_archivo).
# Devuelve el primer resultado (o un data.frame vacío si el procedimiento no devuelve filas).
ejecutar_sp <- function(con, sp, opcion, lote = NULL, fechaid = NULL, archivo = NULL) {
  if (!grepl("^sp_[A-Za-z]+$", sp)) stop("Procedimiento no permitido: ", sp, call. = FALSE)
  if (!grepl("^[A-Z]{1,5}$", opcion)) stop("Opción no válida: ", opcion, call. = FALSE)
  sql <- sprintf(paste("SET NOCOUNT ON; EXEC dbo.%s @i_opcion = ?, @i_loteCarga = ?, @i_fechaid = ?,",
                       "@i_archivoOrigen = ?, @i_fechaArchivo = ?, @i_hashArchivo = ?;"), sp)
  res <- DBI::dbSendQuery(con, sql)
  on.exit(DBI::dbClearResult(res), add = TRUE)
  DBI::dbBind(res, list(opcion,
                        if (is.null(lote)) NA_character_ else lote,
                        if (is.null(fechaid)) NA_integer_ else as.integer(fechaid),
                        recortar(archivo$ruta, 260L),
                        if (is.null(archivo$fecha)) NA_character_ else format(archivo$fecha, "%Y-%m-%d %H:%M:%S"),
                        recortar(archivo$hash, 64L)))
  DBI::dbFetch(res)
}
