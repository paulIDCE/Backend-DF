# =====================================================================================
# ETL RStudio · Fase 2 — base_sis.rds (cuentas @) -> dbo.TmpBaseSis y dbo.TmpBaseSisEntidad (etapa A)
#
#   Rscript tools/etl/r/etl_baseSis.R [--desde=AAAA-MM] [--hasta=AAAA-MM] [--archivo=RUTA]
#
# Sin --desde carga los últimos 3 meses del .rds: el mes nuevo y dos que ya están en B11 para
# compararlos (DIFERENCIA_B11). base_sis viene ancho (una fila por entidad y mes); las cuentas
# @<código numérico> pasan a largo en TmpBaseSis (FechaID, RUC, cuenta, Saldo; los ceros se
# guardan, los NA no) y los datos de la entidad a TmpBaseSisEntidad. Las columnas @ con código no
# numérico (149905_nuevo, 1499_acum, provisiones...) no son cuentas de B11: van con los indicadores.
# Termina con código 1 si queda alguna observación ERROR en el lote.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
  cargar_entorno(dirname(archivo))
})

ENTIDAD <- c("RUC", "Tipo_entidad", "Tipoentidad", "cod_tipo_entidad", "segmento", "cod_entidad", "cod_ifi",
             "Estado", "Nom_Efi", "DPA_PR", "Tama\u00f1o", "cod_tama\u00f1o", "IFI", "MatchP")

preparar_base_sis <- function(d, anotar) {
  faltan <- setdiff(ENTIDAD, names(d))
  cuentas <- grep("^@", names(d), value = TRUE)
  if (length(faltan) || !length(cuentas)) {
    detalle <- paste("Faltan columnas en el .rds:", paste(c(faltan, if (!length(cuentas)) "@..."), collapse = ", "))
    anotar("COLUMNA_FALTANTE", "ERROR", detalle = detalle, accion = "Carga detenida")
    stop(detalle)
  }
  contables <- cuentas[grepl("^@[0-9]{1,9}$", cuentas)]
  otras <- setdiff(cuentas, contables)
  if (length(otras))
    anotar("CUENTA_NO_CONTABLE", "INFO", filas = length(otras),
           detalle = substr(paste0(length(otras), " columnas @ con código no numérico no pasan a TmpBaseSis: ",
                                   paste(head(sub("^@", "", otras), 40), collapse = ", ")), 1, 1000),
           accion = "Se tratan con los indicadores (ETL 4)")
  no_numericas <- contables[!vapply(d[, ..contables], is.numeric, TRUE)]
  if (length(no_numericas)) {
    detalle <- paste("Cuentas que no son numéricas:", paste(head(no_numericas, 20), collapse = ", "))
    anotar("COLUMNA_NO_NUMERICA", "ERROR", detalle = detalle, accion = "Carga detenida")
    stop(detalle)
  }

  entidad <- d[, c("fecha", "FechaID", ENTIDAD), with = FALSE]
  data.table::setnames(entidad, c("Tama\u00f1o", "cod_tama\u00f1o"), c("Tamano", "cod_tamano"))
  entidad[, `:=`(cod_entidad = as.character(cod_entidad), cod_ifi = as.character(cod_ifi))]

  largo <- data.table::melt(d[, c("FechaID", "RUC", contables), with = FALSE], id.vars = c("FechaID", "RUC"),
                            variable.name = "cuenta", value.name = "Saldo", na.rm = TRUE, variable.factor = FALSE)
  largo[, cuenta := sub("^@", "", cuenta)]
  data.table::setorder(largo, FechaID, RUC, cuenta)
  list(TmpBaseSis = largo, TmpBaseSisEntidad = entidad)
}

errores <- etapa_a(
  proceso       = "BASESIS",
  sp            = "sp_baseSis",
  nombre_rds    = "base_sis.rds",
  preparar      = preparar_base_sis,
  medidas       = "Saldo",
  total         = "Saldo",
  meses_defecto = 3
)
if (errores > 0) quit(status = 1)
