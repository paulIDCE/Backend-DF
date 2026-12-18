# =====================================================================================
# ETL RStudio · Fase 1 — colocaciones.rds -> dbo.TmpColocaciones (etapa A)
#
#   Rscript tools/etl/r/etl_colocaciones.R [--desde=2024-01] [--hasta=AAAA-MM] [--archivo=RUTA]
#
# Pasos (comun.R, etapa_a_tabular): lote nuevo -> sp_colocaciones 'T' -> leer y preparar el .rds ->
# escribir mes por mes -> 'V' (observaciones en SQL) -> 'R' (cuadre contra el .rds) -> RESUMEN_CARGA.
# Termina con código 1 si queda alguna observación ERROR en el lote.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
  cargar_entorno(dirname(archivo))
})

errores <- etapa_a_tabular(
  proceso    = "COLOCACIONES",
  sp         = "sp_colocaciones",
  tmp        = "TmpColocaciones",
  nombre_rds = "colocaciones.rds",
  columnas   = c("cod_pro", "cod_can", "name_pro", "name_cant", "hc_prov", "hc_cant", "RUC", "name_efi",
                 "Tamanio", "Sector", "name_credito", "VENCER", "DEVENGA", "VENCIDA", "TOTAL"),
  medidas    = c("VENCER", "DEVENGA", "VENCIDA", "TOTAL"),
  total      = "TOTAL"
)
if (errores > 0) quit(status = 1)
