# ETL de los archivos de RStudio (`.rds`) a `idce_bco_coop`

Cinco ETL llevan los `.rds` del pipeline en R a la base. Cada uno tiene dos piezas: un script R (`tools/etl/r/etl_<proceso>.R`) que lee el `.rds` y lo escribe en su `dbo.Tmp<Proceso>`, y un procedimiento `dbo.sp_<proceso>` con todas las opciones (`T`, `V`, `BD`, `R`, y en la etapa B `C` y `M`).

| ETL | Archivo | Tmp | Procedimiento | Destino |
|---|---|---|---|---|
| 1 | `colocaciones.rds` | `TmpColocaciones` | `sp_colocaciones` | `colocaciones`, `TipoCredito`, `Provincia`, `Canton` |
| 2 | `captaciones.rds` | `TmpCaptaciones` | `sp_captaciones` | `captaciones`, `TipoDeposito`, `Provincia`, `Canton` |
| 3 | `base_sis.rds` (cuentas `@`) | `TmpBaseSis` | `sp_baseSis` | `Ifi`, `IfiPeriodo`, `B11` |
| 4 | `base_sis.rds` (calculadas) | `TmpBaseSisIndicadores` | `sp_baseSisIndicadores` | `IndicadorFin`, `IndicadorData` |
| 5 | `base_sector.rds` | `TmpBaseSector` | `sp_baseSector` | solo informe de paridad |

- **Etapa A** (del `.rds` a la `Tmp`): sus novedades y errores van a `dbo.ObservacionesCargaTmp`.
- **Etapa B** (de la `Tmp` a las definitivas, `MERGE`): su resultado va a `dbo.BitacoraCargaData`.

## Archivos

| Archivo | Qué hace |
|---|---|
| `00_registro_carga.sql` | Crea `ObservacionesCargaTmp` y `BitacoraCargaData` con sus restricciones e índices |
| `01_seguridad_etl.sql` | Crea el rol `etl_carga`: escribe y lee observaciones (no las borra ni cambia), lee la bitácora. Incluye, comentado, cómo crear el usuario `etl_df` |
| `10_colocaciones_tmp.sql` | Fase 1: crea `TmpColocaciones` y `sp_colocaciones` (opciones `T`, `V`, `BD`, `R`) y da los permisos al rol |
| `20_captaciones_tmp.sql` | Fase 2: crea `TmpCaptaciones` y `sp_captaciones` (opciones `T`, `V`, `BD`, `R`) y da los permisos al rol |
| `30_basesis_tmp.sql` | Fase 2: crea `TmpBaseSis`, `TmpBaseSisEntidad` y `sp_baseSis` (opciones `T`, `V`, `BD`, `R`; `V` compara contra `B11`) y da los permisos al rol |
| `35_basesis_indicadores_tmp.sql` | Fase 2: crea `TmpBaseSisInventario` y `sp_baseSisIndicadores` (opciones `T` e `I`: inventario de las columnas calculadas de `base_sis` contra el catálogo) y da los permisos al rol |
| `40_catalogos_definitivas.sql` | Fase 3: crea `Provincia`, `Canton`, `TipoCredito`, `TipoDeposito`, `CorreccionGeografica` (con sus reglas), `fnGeoCorregido`, las definitivas `colocaciones` y `captaciones`, y `sp_catalogosEtl`, que usa la opción `C`. Va después de `10` y `20` |
| `99_rollback.sql` | Borra los objetos de los ETL (fase 3: definitivas, catálogos, correcciones y `sp_catalogosEtl`; fase 2: `sp_baseSis`, `TmpBaseSis`, `TmpBaseSisEntidad`, `sp_captaciones` y `TmpCaptaciones`; fase 1: `sp_colocaciones` y `TmpColocaciones`; fase 0: rol y tablas de registro) |
| `localdb/` | Pruebas con una base vacía de LocalDB (nunca en el servidor) |

En R (`tools/etl/r/`):

| Archivo | Qué hace |
|---|---|
| `comun.R` | `conectar()`, `nuevo_lote()`, `info_archivo()`, `hash_archivo()`, `fecha_a_fechaid()`, `normalizar_ruc()`, `observar()`, `proteger()`, `escribir_tmp()`, `ejecutar_sp()` y `etapa_a_tabular()` (la etapa A completa de un `.rds` tabular) |
| `etl_colocaciones.R` | Fase 1: `colocaciones.rds` → `TmpColocaciones`, valida (`V`), cuadra contra el `.rds` (`R`) y deja el `RESUMEN_CARGA` |
| `etl_captaciones.R` | Fase 2: lo mismo con `captaciones.rds` → `TmpCaptaciones` (`Tamaño` llega como `Tamano`) |
| `etl_baseSis.R` | Fase 2: `base_sis.rds` (ancho) → cuentas `@<código>` en largo a `TmpBaseSis` y datos de la entidad a `TmpBaseSisEntidad`; sin `--desde`, los últimos 3 meses |
| `inventario_baseSisIndicadores.R` | Fase 2: perfila las columnas calculadas de `base_sis.rds` (las que no son cuentas `@<código>` ni datos de la entidad), las clasifica con `sp_baseSisIndicadores 'I'` y deja el resultado en `db/etl/inventario/basesis_indicadores.csv`. Solo lectura |
| `probar_conexion.R` | Comprueba la conexión, que el usuario no sea `sysadmin`, los permisos y `ETL_RDS_DIR` (solo lectura) |
| `pruebas_comun.R` | Pruebas de `comun.R` contra LocalDB |
| `.Renviron.example` | Variables de entorno de la conexión; copiar como `tools/etl/r/.Renviron` (está en `.gitignore`) |

## Fase 0 en el servidor

1. Tablas y rol, con un usuario administrador:

   ```bash
   sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <admin> -P <clave> -b -I -f 65001 -i db/etl/00_registro_carga.sql -i db/etl/01_seguridad_etl.sql
   ```

2. Usuario del ETL, **una vez y a mano**, con una contraseña generada por ustedes (bloque comentado al final de `01_seguridad_etl.sql`): `CREATE LOGIN etl_df`, `CREATE USER etl_df` y `ALTER ROLE etl_carga ADD MEMBER etl_df`.
3. En la máquina que corre R: copiar `tools/etl/r/.Renviron.example` como `tools/etl/r/.Renviron` (los scripts lo leen solos, desde cualquier carpeta), completar `ETL_SQL_PASSWORD` y `ETL_RDS_DIR` con los valores de esa máquina, y comprobar:

   ```bash
   Rscript tools/etl/r/probar_conexion.R
   ```

   Debe terminar con `Conexión y permisos del ETL: OK`.

**Requisitos de la máquina con R:** R 4.5 con `DBI`, `odbc`, `data.table` y `digest`; ODBC Driver 17 u 18 for SQL Server (`comun.R` elige el más nuevo). Con el driver 18 el cifrado viene activado: si el servidor usa un certificado propio, poner `ETL_SQL_TRUST_CERT=yes`.

## Fase 1 en el servidor: colocaciones a Tmp

1. Con un usuario administrador (en SSMS o con `sqlcmd`), una vez y cada vez que cambie el script:

   ```bash
   sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <admin> -P <clave> -b -I -f 65001 -i db/etl/10_colocaciones_tmp.sql
   ```

   Crea `dbo.TmpColocaciones`, `dbo.sp_colocaciones` (en *Programmability → Stored Procedures*) y los permisos de `etl_carga`.
2. Cada carga, con el usuario del ETL (lee `tools/etl/r/.Renviron`):

   ```bash
   Rscript tools/etl/r/etl_colocaciones.R                 # desde 2024-01 (convención C1)
   Rscript tools/etl/r/etl_colocaciones.R --desde=2016-01 # toda la historia del .rds
   ```

   Termina con `==> COLOCACIONES: ... cuadre OK, 0 errores ...` y el lote. Código de salida 1 si hay algún `ERROR`.
3. Revisar las observaciones del lote:

   ```sql
   SELECT Severidad, Tipo, FechaID, Clave, Detalle, Filas, ValorControl, Accion
   FROM dbo.ObservacionesCargaTmp WHERE LoteCarga = '<lote>'
   ORDER BY CASE Severidad WHEN 'ERROR' THEN 1 WHEN 'AVISO' THEN 2 ELSE 3 END, Tipo, FechaID;
   EXEC dbo.sp_colocaciones @i_opcion = 'BD';   -- filas con la clave repetida
   EXEC dbo.sp_colocaciones @i_opcion = 'R';    -- filas y sumas por mes
   ```

**Validaciones de `sp_colocaciones 'V'`:** `CAMPO_VACIO` (ERROR), `CLAVE_DUPLICADA`, `TOTAL_NO_CUADRA` (diferencia mayor a 0,01), `PROVINCIA_INVALIDA` (fuera de 01-24), `CANTON_INVALIDO` (no es de 4 dígitos o no empieza por su provincia), `CANTON_VARIOS_NOMBRES`, `MAPA_REPETIDO` y `RUC_SIN_IFI`, todas AVISO; `MES_INCOMPLETO`: ERROR si un sector que estaba el mes anterior no tiene entidades (el `MERGE` borraría ese sector del mes), AVISO si sus entidades caen más del 20 % (sectores con 10 o más). Desde R: `CUADRE_NO_COINCIDE` (ERROR), `COLUMNA_FALTANTE`, `COLUMNA_NO_IDENTICA` y `ERROR_EXTRACCION`.

**Resultado en LocalDB (2026‑12‑17), desde 2024‑01:** 535 067 filas, 32 meses, 73 s, cuadre OK, 0 errores y 279 avisos: 240 RUC sin `Ifi` (en LocalDB solo hay 2), 31 meses con `TOTAL` que no cuadra (614 filas), 3 cantones inválidos (`NA`, `1402` en la provincia 13, `2302` en la 08), el `1402` también llamado "1302 - BOLÍVAR", 3 códigos de mapa repetidos y la provincia 99 (64 filas).

**Resultado en el servidor (2026‑12‑17, lote `A5DF2355-9EF7-4118-8F88-53D0F3577A59`):** 535 067 filas, 32 meses, cuadre OK, 0 errores, 41 avisos, 258 s. Solo 2 RUC sin `Ifi`: CONAFIPS (`1768168480001`) y Caja Central Financoop (`1791708040001`). **2026‑08 viene incompleto en el `.rds`:** 2 278 filas, solo bancos privados y banca pública; faltan las cooperativas.

> Los `.R` se ejecutan en una terminal con `Rscript`, no en SSMS: SQL Server no entiende R.

## Fase 2 en el servidor: captaciones a Tmp

Igual que la fase 1, con `db/etl/20_captaciones_tmp.sql` (crea `dbo.TmpCaptaciones` y `dbo.sp_captaciones`) y `Rscript tools/etl/r/etl_captaciones.R`. Clave: `FechaID`, `cod_cant`, `RUC`, `tipo_deposito`; medidas `Saldo`, `Cuentas` y `Clientes` (las dos últimas enteras); el cuadre es sobre `Saldo`. Mismas validaciones, sin `TOTAL_NO_CUADRA`.

**Resultado en LocalDB (2026‑12‑17), desde 2024‑01:** 273 866 filas, 32 meses, 37 s, cuadre OK, 1 error (`MES_INCOMPLETO` 2026‑08: 0 cooperativas frente a 199 en 2026‑07) y 241 avisos: 238 RUC sin `Ifi` (en LocalDB solo hay 2), 223 filas con el cantón fuera de su provincia y 2 códigos `shp_pro` repetidos. Con la misma validación, colocaciones también marca 2026‑08 como `ERROR` (0 cooperativas frente a 207).

## Fase 2 en el servidor: base_sis (cuentas) a Tmp

Igual que la fase 1, con `db/etl/30_basesis_tmp.sql` (crea `dbo.TmpBaseSis`, `dbo.TmpBaseSisEntidad` y `dbo.sp_baseSis`) y:

```bash
Rscript tools/etl/r/etl_baseSis.R                  # últimos 3 meses del .rds
Rscript tools/etl/r/etl_baseSis.R --desde=2026-01  # desde un mes
```

`base_sis.rds` trae una fila por entidad y mes con unas 2.350 columnas `@`. Las 1.989 con código numérico son cuentas contables y pasan a largo a `TmpBaseSis` (`FechaID`, `RUC`, `cuenta`, `Saldo`; los ceros se guardan, los NA no). Las 364 con código no numérico (`149905_nuevo`, `1499_acum`...) no son cuentas de `B11`: se anotan como `CUENTA_NO_CONTABLE` y quedan para el ETL 4. Los 3 meses por defecto son el nuevo y dos que ya están en `B11`, para compararlos. El cuadre es sobre `Saldo`.

**Validaciones de `sp_baseSis 'V'`:** ERROR: `CAMPO_VACIO`, `CLAVE_DUPLICADA`, `ENTIDAD_SIN_DATOS` (entidad con cuentas y sin fila de entidad, o al revés) y `MES_INCOMPLETO` cuando un tipo de entidad que estaba el mes anterior no tiene entidades. AVISO: `RUC_SIN_IFI`, `SEGMENTO_INVALIDO` (válidos: S1-S5 en cooperativas, el mismo tipo en el resto), `CUENTA_NUEVA` con saldos (no está en `dbo.Cuenta`; INFO si todo es cero), `MES_INCOMPLETO` si las entidades caen más del 20 %. Contra `B11`, en los meses que ya tiene: `COMPARACION_B11` (INFO, resumen por mes), `DIFERENCIA_B11` (AVISO, por entidad: saldos distintos, entidad solo en el `.rds` o solo en `B11`) y `CUENTA_SIN_B11` (cuenta de `dbo.Cuenta` que `B11` no guarda ese mes). Los meses que `B11` no tiene salen como `MES_NUEVO` (INFO).

**Resultado en LocalDB (2026‑12‑21), últimos 3 meses (2026‑07 a 2026‑09):** 1 933 308 filas en `TmpBaseSis` (324 entidades × 1.989 cuentas × 3 meses) y 972 en `TmpBaseSisEntidad`, 382 s, cuadre OK, 0 errores y 1 659 avisos: 1 262 cuentas nuevas con saldos y 727 en cero (`Cuenta` vacía en LocalDB), 340 RUC sin `Ifi` (en LocalDB solo hay 2) y 57 combinaciones de segmento y tipo no válidas (`EM` en cooperativas, entre otras). Con `B11` vacía, los 3 meses son `MES_NUEVO`.

**Resultado en el servidor (2026‑12‑21, lote `81778F8E-DDE4-4C0A-A825-00F360B2B91F`):** las mismas filas, 112 s, cuadre OK, 0 errores y 316 avisos. Contra `B11` en 2026‑07 y 2026‑08: 476 452 cuentas comparadas y **0 distintas**; 13 entidades están solo en el `.rds` (por ejemplo COAC. 26 de Julio, 239 cuentas con saldo) y 16 solo en `B11`. 2026‑09 es `MES_NUEVO` con 324 entidades. Además: 37 cuentas con saldo que no están en `dbo.Cuenta`, 188 cuentas de `dbo.Cuenta` con saldo que `B11` no guarda, 2 RUC sin `Ifi` (por ejemplo COAC. Prodvision) y 57 combinaciones de segmento inválidas.

## Fase 2 en el servidor: inventario de los indicadores de base_sis

Antes de cargar indicadores, se decide cuáles. El inventario no toca ninguna tabla de la API.

1. Con un usuario administrador: `sqlcmd ... -i db/etl/35_basesis_indicadores_tmp.sql`.
2. Con el usuario del ETL:

   ```bash
   Rscript tools/etl/r/inventario_baseSisIndicadores.R                 # desde 2024-01
   ```

   Perfila cada columna en el período y `sp_baseSisIndicadores 'I'` la clasifica contra el catálogo (`Cuadro` activo, `CuadroFila`, `CuadroFilaTermino`, `IndicadorFin`), cruzando por nombre:

   | Categoría | Qué es | Qué se hace |
   |---|---|---|
   | `A_DESCARTAR` | texto, vacía o constante (salvo que la use una fila JSON) | nada |
   | `B_EN_BD` | ya está en `IndicadorFin`, o sus cuadros la calculan con `SUMA`/`RATIO` o como término | nada; si está en `IndicadorFin` y una fila la toma del JSON, esa fila puede pasar a `INDICADOR` |
   | `C_CARGAR` | la usa una fila de un cuadro activo con `Calculo = 'JSON'` | cargarla en `IndicadorFin`/`IndicadorData` |
   | `D_PENDIENTE` | numérica con datos que ningún cuadro activo usa | decisión de negocio |

   El detalle queda en `db/etl/inventario/basesis_indicadores.csv` (una fila por columna, con su perfil y los cuadros que la usan) y el resumen por categoría en `ObservacionesCargaTmp` (`INVENTARIO_INDICADORES`).

**Resultado en LocalDB (2026‑12‑23), desde 2024‑01, con el catálogo vacío:** 4 756 columnas en el `.rds`, 2 749 inventariadas (10 658 filas, 33 meses, 28 s): 27 de texto, 295 constantes y 2 427 numéricas con datos (306 de ellas `@` no contables). 7 de 7 pruebas en `localdb/07_pruebas_fase2_inventario.sql`.

## Fase 3 en el servidor: catálogos y tablas definitivas

1. Con un usuario administrador, en este orden (`10` y `20` traen la opción `C`; `40` crea lo que esta usa):

   ```bash
   sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <admin> -P <clave> -b -I -f 65001 -i db/etl/10_colocaciones_tmp.sql -i db/etl/20_captaciones_tmp.sql -i db/etl/40_catalogos_definitivas.sql
   ```

2. Con las `Tmp` cargadas (colocaciones con `--hasta=2026-07`, para no arrastrar el 2026‑08 incompleto):

   ```sql
   EXEC dbo.sp_colocaciones @i_opcion = 'C';
   EXEC dbo.sp_captaciones  @i_opcion = 'C';
   ```

   Cada una devuelve una fila por catálogo (`Provincia`, `Canton`, `TipoCredito` o `TipoDeposito`) con filas leídas, insertadas, actualizadas y rechazadas, y deja esas mismas filas en `BitacoraCargaData`. Se puede repetir: la segunda vez no inserta nada.

**Qué hace `C`:** agrupa la `Tmp` por provincia, cantón, nombres y mapas; corrige los códigos con `dbo.CorreccionGeografica` (`1402` "1302 - BOLÍVAR" → `1302`, La Concordia `08` → `23`, provincia `99` sin cantón → `9901`); quita el prefijo "NN - " y los espacios no separables de los nombres; elige el nombre y el mapa mayoritarios; e inserta solo lo que falta (o completa un `CodigoMapa` vacío de una fila `Origen = 'RDS'`). Las filas con códigos que no se pueden validar se rechazan y el estado queda `COMPLETADO_CON_OBSERVACIONES`. Para añadir una corrección basta una fila en `CorreccionGeografica`.

**Resultado en LocalDB (2026‑12‑21):** colocaciones deja 25 provincias, 222 cantones y 7 tipos de crédito, sin rechazos; captaciones añade 5 tipos de depósito y ningún cantón nuevo. Las definitivas `colocaciones` y `captaciones` quedan vacías hasta la fase 4 (opción `M`).

## Fase 4 en el servidor: MERGE a las definitivas

Después de la fase 3 (con `10` y `20` ya aplicados de nuevo, que traen la opción `M`) y de `C`:

```sql
EXEC dbo.sp_colocaciones @i_opcion = 'M';                       -- todos los meses de la Tmp
EXEC dbo.sp_captaciones  @i_opcion = 'M';
EXEC dbo.sp_colocaciones @i_opcion = 'M', @i_fechaid = <mes>;   -- un solo mes
```

Cada una devuelve su fila de `BitacoraCargaData`: meses, filas leídas, insertadas, actualizadas, eliminadas y rechazadas, y `TotalOrigen` (la `Tmp`, con las rechazadas) frente a `TotalDestino` (la definitiva). Se puede repetir: la segunda vez no cambia nada.

**Qué hace `M`:** toma el último lote del proceso y no corre si ese lote no terminó o tiene observaciones `ERROR` en los meses a cargar (error 50118; con `@i_fechaid` se cargan los meses sanos). Cruza con `Ifi` por RUC, con `Canton` tras `fnGeoCorregido` y con el tipo por nombre; las filas sin alguno de ellos se rechazan (por ejemplo Financoop y CONAFIPS, que no están en `Ifi`). Suma las claves repetidas y hace el `MERGE` solo dentro de los meses de la carga: los meses que no vienen nunca se borran.

**Resultado en el servidor (2026‑12‑23), hasta 2026‑07:** `C` dejó 25 provincias, 222 cantones, 7 tipos de crédito y 5 de depósito. `M`: `colocaciones` 529 949 filas (532 789 leídas, 2 840 rechazadas de Financoop y CONAFIPS) y `captaciones` 271 457 (271 525 leídas, 68 rechazadas), ambas `COMPLETADO_CON_OBSERVACIONES` por los avisos del lote.

**Resultado en LocalDB (2026‑12‑23), hasta 2026‑07:** 12 de 12 pruebas: cuadre por mes y tipo en todas las medidas, correcciones de cantón, repetición sin cambios, actualizaciones y borrados acotados al mes, bloqueo por `ERROR`, lote equivocado o cortado, y permisos del rol.

## Volver atrás

```bash
sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <admin> -P <clave> -b -I -f 65001 -i db/etl/99_rollback.sql
```

Borra el historial de observaciones y de la bitácora. El rol `etl_carga` se conserva si todavía tiene miembros: quitar antes a `etl_df` (`ALTER ROLE etl_carga DROP MEMBER etl_df`).

## Pruebas en LocalDB

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/etl/localdb/00_base_vacia.sql -i db/etl/00_registro_carga.sql -i db/etl/01_seguridad_etl.sql -i db/etl/10_colocaciones_tmp.sql -i db/etl/20_captaciones_tmp.sql -i db/etl/30_basesis_tmp.sql -i db/etl/35_basesis_indicadores_tmp.sql -i db/etl/40_catalogos_definitivas.sql -i db/etl/00_registro_carga.sql -i db/etl/01_seguridad_etl.sql -i db/etl/10_colocaciones_tmp.sql -i db/etl/20_captaciones_tmp.sql -i db/etl/30_basesis_tmp.sql -i db/etl/35_basesis_indicadores_tmp.sql -i db/etl/40_catalogos_definitivas.sql -i db/etl/localdb/01_pruebas_fase0.sql
$env:ETL_RENVIRON='ninguno'; $env:ETL_SQL_SERVER='(localdb)\MSSQLLocalDB'; $env:ETL_RDS_DIR='<carpeta de los .rds>'
Rscript tools/etl/r/etl_colocaciones.R --hasta=2026-07   # sin el 2026-08 incompleto (ERROR), que detendría la 06
Rscript tools/etl/r/etl_captaciones.R  --hasta=2026-07
Rscript tools/etl/r/etl_baseSis.R         # unos 6 minutos (1,9 millones de filas)
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/etl/localdb/05_pruebas_fase3_catalogos.sql -i db/etl/localdb/06_pruebas_fase4_merge.sql -i db/etl/localdb/07_pruebas_fase2_inventario.sql -i db/etl/localdb/02_pruebas_fase1.sql -i db/etl/localdb/03_pruebas_fase2_captaciones.sql -i db/etl/localdb/04_pruebas_fase2_basesis.sql
Rscript tools/etl/r/pruebas_comun.R
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/etl/99_rollback.sql -i db/etl/99_rollback.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -i db/fase3/localdb/99_borrar.sql
```

**Resultado al 2026‑12‑17:** fase 0, 11 de 11 pruebas SQL (con los scripts aplicados dos veces); fase 1, 12 de 12 tras la carga real del `.rds`; fase 2 (captaciones), 7 de 7; 20 de 20 de `comun.R`. Al 2026‑12‑21: fase 2 (base_sis cuentas), 7 de 7 tras la carga real de los últimos 3 meses; fase 3 (catálogos), 10 de 10, ejecutada antes que las demás en la misma conexión (cada prueba borra al empezar las `#` de la anterior y la 05 deja los catálogos como los encontró). La vuelta atrás, ejecutada dos veces, deja la base sin los objetos.

**Qué cubre:** valores por defecto y restricciones de las dos tablas; el rol escribe observaciones pero no las borra ni escribe la bitácora; `fecha_a_fechaid` igual a `dbo.fn_fechaid`; RUC con el 0 inicial; tildes; ceros guardados y NA como NULL; escritura por mes; `observar()` no tapa el error original; `ejecutar_sp()` y `escribir_tmp()` rechazan nombres fuera de `sp_*` y `Tmp*`; `conectar()` rechaza `sa`.
