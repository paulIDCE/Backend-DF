# =====================================================================================
# ETL RStudio · Fase 0 — Comprueba la conexión y los permisos del usuario del ETL (solo lectura)
#
#   Rscript tools/etl/r/probar_conexion.R
#
# Termina con código 1 si falta algo.
# =====================================================================================
local({
  args <- commandArgs(trailingOnly = FALSE)
  archivo <- sub("^--file=", "", args[grep("^--file=", args)])
  source(file.path(dirname(archivo), "comun.R"), encoding = "UTF-8")
  cargar_entorno(dirname(archivo))
})

con <- conectar()
on.exit(DBI::dbDisconnect(con))

quien <- DBI::dbGetQuery(con, "SELECT @@SERVERNAME AS servidor, DB_NAME() AS base, SUSER_SNAME() AS usuario,
                                       IS_SRVROLEMEMBER('sysadmin') AS es_sysadmin")
print(quien)

permisos <- DBI::dbGetQuery(con, "
  SELECT p.objeto, p.permiso,
         HAS_PERMS_BY_NAME(p.objeto, 'OBJECT', p.permiso) AS tiene,
         CASE WHEN OBJECT_ID(p.objeto) IS NULL THEN 0 ELSE 1 END AS existe
  FROM (VALUES ('dbo.ObservacionesCargaTmp', 'INSERT'),
               ('dbo.ObservacionesCargaTmp', 'SELECT'),
               ('dbo.BitacoraCargaData',     'SELECT')) AS p (objeto, permiso)")
print(permisos)

fallas <- character()
if (isTRUE(quien$es_sysadmin == 1))
  fallas <- c(fallas, "el usuario es sysadmin: usar uno del rol etl_carga")
if (any(permisos$existe == 0))
  fallas <- c(fallas, "faltan tablas de registro: ejecutar db/etl/00_registro_carga.sql")
if (any(is.na(permisos$tiene) | permisos$tiene != 1))
  fallas <- c(fallas, "faltan permisos: ejecutar db/etl/01_seguridad_etl.sql y agregar el usuario a etl_carga")
if (is.na(env("ETL_RDS_DIR")) || !dir.exists(env("ETL_RDS_DIR")))
  fallas <- c(fallas, "ETL_RDS_DIR no apunta a una carpeta existente")

if (length(fallas)) {
  message("FALTA: ", paste(fallas, collapse = "; "))
  quit(status = 1)
}
message("Conexión y permisos del ETL: OK")
