# =====================================================================================
# ETL RStudio · Fase 2 — captaciones.rds -> dbo.TmpCaptaciones (etapa A)
#
#   Rscript tools/etl/r/etl_captaciones.R [--desde=2024-01] [--hasta=AAAA-MM] [--archivo=RUTA]
#
# Mismos pasos que etl_colocaciones.R (comun.R, etapa_a_tabular). La columna Tamaño del .rds se
# guarda como Tamano. Termina con código 1 si queda alguna observación ERROR en el lote.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
  cargar_entorno(dirname(archivo))
})

errores <- etapa_a_tabular(
  proceso    = "CAPTACIONES",
  sp         = "sp_captaciones",
  tmp        = "TmpCaptaciones",
  nombre_rds = "captaciones.rds",
  columnas   = c("cod_prov", "cod_cant", "name_final_prov", "name_final_canton", "shp_pro", "shp_can", "RUC",
                 "IFI", "Tama\u00f1o", "Sector", "tipo_deposito", "Saldo", "Cuentas", "Clientes"),
  renombrar  = c("Tama\u00f1o" = "Tamano"),
  medidas    = c("Saldo", "Cuentas", "Clientes"),
  total      = "Saldo",
  enteras    = c("Cuentas", "Clientes")
)
if (errores > 0) quit(status = 1)
