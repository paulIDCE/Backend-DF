---
name: ETL RStudio a idce_bco_coop
overview: "Cargar los 4 archivos .rds de RStudio a idce_bco_coop con 5 ETL (opción A: un script R extrae del .rds a la Tmp y un solo procedimiento sp_<proceso> por ETL). Etapa A: del .rds a las Tmp*; sus novedades y errores van a ObservacionesCargaTmp. Etapa B: MERGE de Tmp* a las tablas definitivas (@i_opcion = 'M'), cuyo resultado queda en BitacoraCargaData."
todos:
  - id: f0-prep
    content: "Fase 0: usuario SQL del ETL, ODBC Driver 18, paquetes R, dbo.ObservacionesCargaTmp, dbo.BitacoraCargaData, comun.R"
    status: completed
  - id: f1-coloc-tmp
    content: "Fase 1: colocaciones a Tmp (piloto): etl_colocaciones.R + TmpColocaciones + sp_colocaciones opciones T, V, BD, R + cuadre contra .rds"
    status: completed
  - id: f2-resto-tmp
    content: "Fase 2: captaciones, baseSis, baseSisIndicadores y baseSector a Tmp con el mismo patrón y cuadre contra cada .rds"
    status: in_progress
  - id: f3-catalogos
    content: "Fase 3: tablas definitivas y catálogos (Provincia, Canton, TipoCredito, TipoDeposito, colocaciones, captaciones) + opción C"
    status: in_progress
  - id: f4-merge-geo
    content: "Fase 4: opción M de sp_colocaciones y sp_captaciones (MERGE Tmp a definitivas por mes) con registro en BitacoraCargaData"
    status: in_progress
  - id: f5-merge-sis
    content: "Fase 5: decidir IfiPeriodo/segmento; opción M de sp_baseSis (Ifi, IfiPeriodo, B11) y sp_baseSisIndicadores (IndicadorFin, IndicadorData)"
    status: pending
  - id: f6-sector
    content: "Fase 6: informe de paridad de TmpBaseSector contra la BD + base_sector solo si hay indicadores que la BD no reproduce"
    status: pending
  - id: f7-orq
    content: "Fase 7: ejecutar_etl.R, README y rollback de db/etl, actualizar informe e issues"
    status: pending
isProject: false
---

# ETL de los archivos de RStudio a `idce_bco_coop`, por fases

## Estrategia

En dos etapas:

1. **Etapa A, a las tablas `Tmp` (fases 0 a 2).** Los datos de los cinco ETL llegan a sus `Tmp`, validados y cuadrados contra cada `.rds`. Todo lo que ocurre en esta etapa (novedades, errores, resumen de la carga) se registra en **`ObservacionesCargaTmp`**. No toca ninguna tabla que use hoy la API.
2. **Etapa B, de `Tmp` a las tablas definitivas (fases 3 a 6).** Cada `sp_<proceso>` recibe la opción `@i_opcion = 'M'`, que hace el `MERGE` cruzando con los catálogos y las tablas existentes. El resultado de cada `MERGE` (estado, conteos, error) se registra en **`BitacoraCargaData`**.

Orden dentro de cada etapa: **colocaciones (piloto) → captaciones → base_sis (cuentas) → base_sis (indicadores) → base_sector**.

**Período por defecto:** desde 2024‑01 (convención C1), como parámetro del script. Historia disponible en los `.rds`, sin meses faltantes:
- `base_sis` y `base_sector`: 2007‑01 a 2026‑09 (unas 80 entidades hasta 2015, unas 180 desde 2016, 345 a 390 desde 2023).
- `colocaciones`: 2016‑01 a 2026‑08.
- `captaciones`: 2017‑01 a 2026‑08.

## Nombres

**Opción A (elegida):** un script R por ETL para la extracción y un solo procedimiento por ETL con todas las opciones, como `sp_man_colocacion`, que tiene `T` y `M` en el mismo procedimiento.

- **ETL 1:** `colocaciones.rds` → `etl_colocaciones.R` → `dbo.TmpColocaciones` → `dbo.sp_colocaciones` → `colocaciones`, `TipoCredito`, `Provincia` y `Canton`.
- **ETL 2:** `captaciones.rds` → `etl_captaciones.R` → `dbo.TmpCaptaciones` → `dbo.sp_captaciones` → `captaciones`, `TipoDeposito`, `Provincia` y `Canton`.
- **ETL 3:** `base_sis.rds` (columnas `@`) → `etl_baseSis.R` → `dbo.TmpBaseSis` → `dbo.sp_baseSis` → `Ifi`, `IfiPeriodo` y `B11` (ya existen).
- **ETL 4:** `base_sis.rds` (columnas calculadas) → `etl_baseSisIndicadores.R` → `dbo.TmpBaseSisIndicadores` → `dbo.sp_baseSisIndicadores` → `IndicadorFin` e `IndicadorData` (ya existen).
- **ETL 5:** `base_sector.rds` → `etl_baseSector.R` → `dbo.TmpBaseSector` → `dbo.sp_baseSector` → solo informe de paridad (no tiene tabla definitiva).

**Por qué no hay tablas base_sis ni base_sector:**

- **`base_sis`:** sus cuentas son las mismas de `B11`, y sus indicadores caben en `IndicadorFin`/`IndicadorData`. La API, `api.vSaldoAgregado`, `api.vVentana` y el precálculo leen esas tablas. Una tabla `base_sis` duplicaría los datos y la API no la usaría sin reescribir el backend.
- **`base_sector`:** todo el archivo es calculado (sumas e indicadores por sector). La BD ya los obtiene desde `B11` con `api.ObtenerSaldosAgregado` y el precálculo de cuadros por sector. Guardarlos daría dos versiones del mismo número, que pueden no coincidir. `TmpBaseSector` se usa para comprobar que la BD reproduce las cifras del pipeline en R.
- **Única excepción (fase 6):** si la paridad muestra indicadores de sector que la BD no puede calcular, se crea entonces `dbo.base_sector` (largo: `FechaID`, `Sector`, `IndicadorFinID`, `Valor`) solo con esos indicadores.

**Nombres de las tablas definitivas nuevas:** las de datos van en minúscula y en plural (`colocaciones`, `captaciones`). No se crean `base_sis` ni `base_sector` (ver "Por qué no hay tablas base_sis ni base_sector"). Los catálogos van en singular: `Provincia`, `Canton`, `TipoCredito` y `TipoDeposito`. Las tablas que ya existen (`B11`, `Ifi`, `IfiPeriodo`, `IndicadorFin`, `IndicadorData`) conservan su nombre. Ni `B11Temp` ni `sp_etl_bce` se modifican.

## Cómo funciona cada ETL

SQL Server no puede leer archivos `.rds`, y la ejecución de R dentro del servidor está desactivada (`external scripts enabled = 0`). Por eso cada ETL tiene dos piezas:

1. **Script R `etl_<proceso>.R` (Extraer):**
   - genera un `LoteCarga`, un identificador único de esa ejecución;
   - llama a `@i_opcion = 'T'` para vaciar la `Tmp`;
   - lee el `.rds`, lo pasa a formato largo si viene ancho, elimina las columnas que son copias exactas y filtra el período;
   - escribe en la `Tmp`, por lotes de meses;
   - llama a `'V'` (validar) y a `'R'` (cuadre).

   Si algo falla en R (no encuentra el archivo, falla la conexión, faltan columnas), lo registra en `ObservacionesCargaTmp` con severidad `ERROR`.
2. **Procedimiento `sp_<proceso>`:** hace el trabajo dentro de SQL según `@i_opcion`. En la etapa B, el script R lo llama además con `'C'` y `'M'`.

```mermaid
flowchart LR
    Rds[".rds"] --> RScript
    subgraph etapaA [Etapa A: del rds a la Tmp]
        RScript["Script R etl_X.R"] -->|"opcion T y escritura"| Tmp["dbo.TmpX"]
        Tmp --> SpV["sp_X opciones V y R: validar y cuadrar"]
    end
    RScript --> Obs["dbo.ObservacionesCargaTmp"]
    SpV --> Obs
    subgraph etapaB [Etapa B: de la Tmp a la definitiva]
        SpM["sp_X opcion M: MERGE con catalogos"] --> Def["Tablas definitivas"]
    end
    Tmp --> SpM
    SpM --> Bit["dbo.BitacoraCargaData"]
```

### Opciones de cada `sp_<proceso>`

Parámetros comunes: `@i_opcion varchar(5)`, `@i_loteCarga uniqueidentifier = NULL` y `@i_fechaid int = NULL` (NULL = todos los meses de la `Tmp`).

- **Etapa A:**
  - `'T'`: vacía la `Tmp` (`TRUNCATE`).
  - `'V'`: valida la `Tmp` y escribe en `ObservacionesCargaTmp`: duplicados, RUC que no están en `Ifi`, códigos inválidos, totales que no cuadran. Devuelve el número de errores y avisos.
  - `'BD'`: consulta las filas duplicadas de la `Tmp`, para revisarlas a mano.
  - `'R'`: resumen de cuadre (filas y totales por mes en la `Tmp`), que R compara con el `.rds` y registra como resumen en `ObservacionesCargaTmp`.
- **Etapa B:**
  - `'C'`: `MERGE` de los catálogos (provincias, cantones, tipos) a partir de la `Tmp`.
  - `'M'`: `MERGE` de la `Tmp` a la tabla definitiva. Escribe una fila en `BitacoraCargaData` con el estado, `Leidos`, `Insertados`, `Actualizados`, `Eliminados` y `Rechazados`.

Cada opción usa `TRY...CATCH`. Un error en la etapa A va a `ObservacionesCargaTmp`; un error en la etapa B va a `BitacoraCargaData` con estado `ERROR`.

### Cómo será el MERGE (etapa B)

Se toma como base el ejemplo `sp_man_colocacion`, con estos ajustes para datos mensuales:

- **Origen:** la `Tmp` cruzada con `LEFT JOIN` a los catálogos (`Ifi` por RUC, `Canton` por código, `TipoCredito` por nombre…). Las filas que no encuentran su ID no se insertan con NULL: se cuentan como `Rechazados` en la bitácora. La validación `'V'` de la etapa A ya las había anotado en `ObservacionesCargaTmp`.
- **Duplicados:** se **suman** con `GROUP BY`. No se descartan con `ROW_NUMBER() ... RN = 1`, porque eso perdería datos sin avisar.
- **Clave del `ON`:** la clave natural del mes. Por ejemplo, `(FechaID, IFIID, CantonID, TipoCreditoID)` en `colocaciones` y `(FechaID, IFIID, CuentaID)` en `B11`.
- **Acciones:**
  - `WHEN MATCHED AND` (algún valor cambió) `THEN UPDATE`;
  - `WHEN NOT MATCHED BY TARGET THEN INSERT`;
  - `WHEN NOT MATCHED BY SOURCE THEN DELETE`, solo dentro de los meses que trae la carga. El destino se filtra con una CTE, para que los meses que no vienen en la carga nunca se borren.
- **Conteos:** `OUTPUT $action INTO @AccionesMerge`, igual que el ejemplo, y luego `INSERT` en `BitacoraCargaData`.
- **Volumen:** en `B11` el `MERGE` va mes por mes (unas 500 mil filas por mes), cada mes en su propia transacción.

### Formato de las tablas: largo, con medidas fijas como columnas

- Lo que **crece** (cuentas, indicadores, entidades, meses, cantones) va en **filas**. Lo que es **fijo y pequeño** (las medidas de un mismo hecho) va en **columnas**.
- `base_sis` y `base_sector` vienen anchos (unas 4.700 columnas) y se guardan **en largo**: SQL Server admite como máximo 1.024 columnas por tabla, cada cuenta nueva obligaría a un `ALTER TABLE`, y todo lo existente ya está en largo.
- Los **vacíos (NA)** no se insertan. Los **ceros sí**, porque el backend interpreta "no hay fila" como "sin dato" (regla R2/R3). Solo se omiten las cuentas que valen 0 en todas las entidades y todos los meses.
- `colocaciones` y `captaciones` ya vienen en largo. Sus medidas (`VENCER`, `DEVENGA`, `VENCIDA`, `TOTAL` / `Saldo`, `Cuentas`, `Clientes`) se quedan como columnas.
- **En las tablas `Tmp*`** solo se elimina una columna si es idéntica a otra en el 100 % de las filas:
  - Se eliminan `fec`, `mes` y `year`, porque son siempre iguales a `Periodo`.
  - Se **conservan**:
    - los nombres y los códigos de mapa de cantón y provincia, porque no son 1 a 1 con el código;
    - `Tamaño`, porque cambia en el tiempo para una misma entidad;
    - el nombre de la entidad y `Sector`, que sirven para validar y no pasan a las tablas definitivas.
- **En las tablas definitivas** se guardan IDs enteros en vez de texto, con la clave primaria agrupada (*clustered*) en `(FechaID, …)` y compresión `PAGE`.

**Ubicación en el repo:** SQL en `db/etl/` (un script por paso, `README.md` y `99_rollback.sql`). R en `tools/etl/r/`.

---

# Etapa A: los datos a las tablas Tmp

## Fase 0: preparación

- **Conexión segura:** un usuario SQL dedicado al ETL (no `sa`) con permisos sobre las `Tmp*`, `ObservacionesCargaTmp` y `BitacoraCargaData`, y `EXEC` de los cinco `sp_<proceso>`. La cadena de conexión se lee de variables de entorno (riesgo E7 de [docs/informe-sav-a-sql.md](../../docs/informe-sav-a-sql.md)).
- **Driver:** esta máquina tiene "ODBC Driver 17 for SQL Server" (64 bits), que sirve; `comun.R` usa el 18 si está instalado.
- **Paquetes R:** `DBI`, `odbc`, `data.table` y `digest` (los dos últimos instalados el 2026‑12‑16).
- **Hecho (2026‑12‑16):** `db/etl/00_registro_carga.sql`, `01_seguridad_etl.sql` (rol `etl_carga`), `99_rollback.sql`, `README.md`, y en `tools/etl/r/` `comun.R`, `probar_conexion.R`, `pruebas_comun.R` y `.Renviron.example`. Probado en LocalDB: 11/11 SQL y 20/20 R. **Ejecutado en el servidor el 2026‑12‑17**: tablas, rol, usuario `etl_df` y `probar_conexion.R` OK.

**Tabla `dbo.ObservacionesCargaTmp`: registro de la etapa A** (del `.rds` a la `Tmp`), única para los 5 ETL. No se vacía en cada carga. Cada ejecución deja:
- **una fila de resumen** (`Tipo = 'RESUMEN_CARGA'`): filas leídas del `.rds`, filas escritas en la `Tmp`, totales de control y si el cuadre salió bien;
- **una fila por cada novedad o error** encontrado.

Campos:
- `ObservacionID int IDENTITY`: clave primaria.
- `LoteCarga uniqueidentifier`: identifica la ejecución; lo genera R al empezar y agrupa todas sus filas.
- `Proceso varchar(30)`: `COLOCACIONES`, `CAPTACIONES`, `BASESIS`, `BASESIS_INDICADORES` o `BASESECTOR`.
- `ArchivoOrigen nvarchar(260)`, `FechaArchivo datetime2` y `HashArchivo varchar(64)`: qué archivo se leyó. La huella SHA‑256 permite saber si se vuelve a cargar el mismo archivo.
- `FechaID int NULL`: mes afectado; NULL si afecta a todo el archivo.
- `Origen varchar(10)`: `R` (lo detectó el script) o `SQL` (lo detectó la validación `'V'`).
- `Tipo varchar(40)`: código de la observación.
- `Severidad varchar(10)`:
  - `INFO`: el resumen de la carga;
  - `AVISO`: se cargó y queda anotado;
  - `ERROR`: ese mes, o la carga completa, no debe pasar a la etapa B.
- `Clave nvarchar(400)`: qué registro es; por ejemplo `cod_can=1302`.
- `Detalle nvarchar(1000)`: descripción legible.
- `Filas int`: filas afectadas.
- `ValorControl decimal(38,4) NULL`: total de control (en el resumen) o monto afectado.
- `Accion nvarchar(400)`: qué hizo el ETL o qué hay que hacer.
- `Usuario sysname` y `FechaRegistro datetime2`.

Tipos iniciales:
- Comunes, desde R: `RESUMEN_CARGA`, `ERROR_EXTRACCION` (no se pudo leer el archivo o falló la escritura), `COLUMNA_FALTANTE`, `CUADRE_NO_COINCIDE` (la `Tmp` no suma lo mismo que el `.rds`).
- Colocaciones y captaciones: `CLAVE_DUPLICADA`, `CANTON_VARIOS_NOMBRES`, `PROVINCIA_INVALIDA`, `MAPA_REPETIDO`, `RUC_SIN_IFI`, `TOTAL_NO_CUADRA`, `MES_INCOMPLETO` (ERROR si un sector desaparece del mes; AVISO si pierde más del 20 % de entidades).
- Captaciones (fase 2, 2026‑12‑17): `20_captaciones_tmp.sql` y `etl_captaciones.R` probados en LocalDB (273 866 filas, cuadre OK, 7 de 7 pruebas); pendiente aplicarlos en el servidor.
- Cuentas de `base_sis`: `SEGMENTO_INVALIDO`, `RUC_SIN_IFI`, `DIFERENCIA_B11`, `CUENTA_NUEVA`.
- Indicadores de `base_sis`: `INDICADOR_NO_APROBADO`, `INDICADOR_CONSTANTE`.
- `base_sector`: `SECTOR_NO_CUADRA`.

**Tabla `dbo.BitacoraCargaData`: registro de la etapa B.** Solo se llena cuando se ejecuta el `MERGE` (`'M'`) hacia las tablas definitivas, con una fila por proceso y ejecución.
- `BitacoraID int IDENTITY`: clave primaria.
- `LoteCarga uniqueidentifier`: el lote de la etapa A del que salieron los datos. Enlaza con `ObservacionesCargaTmp` para ver sus novedades.
- `Proceso varchar(30)` y `TablaDestino sysname`: por ejemplo `COLOCACIONES` → `colocaciones`.
- `DesdeFechaID int` y `HastaFechaID int`: meses que se aplicaron.
- `FilasLeidas`, `FilasInsertadas`, `FilasActualizadas`, `FilasEliminadas` y `FilasRechazadas int`.
- `TotalOrigen decimal(38,4)` y `TotalDestino decimal(38,4)`: suma de control en la `Tmp` y en la tabla definitiva después del `MERGE`.
- `Estado varchar(30)`:
  - `EN_PROCESO`: se escribe al empezar, para detectar ejecuciones cortadas;
  - `COMPLETADO`;
  - `COMPLETADO_CON_OBSERVACIONES`: terminó, pero hubo filas rechazadas o el lote tenía avisos;
  - `ERROR`.
- `MensajeError nvarchar(max)`, `NumeroError int`, `LineaError int` y `ProcedimientoError sysname`: tomados de `ERROR_MESSAGE()`, `ERROR_NUMBER()`, `ERROR_LINE()` y `ERROR_PROCEDURE()`.
- `Usuario sysname`, `Equipo nvarchar(128)`, `FechaInicio datetime2`, `FechaFin datetime2` y `DuracionSeg` (columna calculada).

**Regla entre etapas:** `'M'` no se ejecuta si el último lote de ese proceso en `ObservacionesCargaTmp` tiene observaciones con severidad `ERROR` en los meses a cargar. En ese caso se registra en `BitacoraCargaData` con estado `ERROR` y el motivo.

**Funciones comunes en R** (`tools/etl/r/comun.R`):
- `conectar()`;
- `nuevo_lote()`;
- `observar(lote, tipo, severidad, ...)`;
- `escribir_tmp(tabla, df, lote)`;
- `ejecutar_sp(sp, opcion, ...)`;
- `hash_archivo()` y `normalizar_ruc()`.

## Fase 1: colocaciones a Tmp (piloto)

- **`dbo.TmpColocaciones`**, con la forma del `.rds` sin `fec`, `mes` ni `year`:
  - `fecha`, `cod_pro`, `cod_can`, `name_pro`, `name_cant`, `hc_prov`, `hc_cant`;
  - `RUC`, `name_efi`, `Tamanio`, `Sector`, `name_credito`;
  - `VENCER`, `DEVENGA`, `VENCIDA`, `TOTAL`.
- **`etl_colocaciones.R`:** generar el lote, ejecutar `'T'`, escribir los datos, ejecutar `'V'` y `'R'`, comparar con el `.rds` y registrar el `RESUMEN_CARGA`.
- **`dbo.sp_colocaciones`, opciones `'T'`, `'V'`, `'BD'` y `'R'`.** La validación revisa:
  - las 44 claves duplicadas;
  - el 0,05 % de filas donde `TOTAL` no es igual a la suma de `VENCER`, `DEVENGA` y `VENCIDA`;
  - la provincia `99` o `NA`;
  - el cantón con varios nombres;
  - los RUC que no están en `Ifi`.
- **Criterio de salida:** las filas y los totales por mes de `TmpColocaciones` son iguales a los del `.rds`, y las observaciones quedan registradas.
- **Hecho (2026‑12‑17):** `db/etl/10_colocaciones_tmp.sql` y `tools/etl/r/etl_colocaciones.R`. Tipos nuevos: `CAMPO_VACIO` (ERROR), `CANTON_INVALIDO`, `ERROR_VALIDACION`, `COLUMNA_NO_IDENTICA`. En LocalDB desde 2024‑01: 535 067 filas, 32 meses, cuadre OK, 0 errores, 73 s; 12/12 pruebas. Desde 2024 no hay claves duplicadas (las 44 son de antes); el cantón con dos nombres es el `1402`. **Servidor (2026‑12‑17, lote `A5DF2355-…`):** 535 067 filas, cuadre OK, 0 errores, 41 avisos, 258 s. Solo 2 RUC sin `Ifi` (CONAFIPS y Financoop, segundo piso). **2026‑08 viene incompleto en el `.rds`:** solo bancos privados y públicos, sin las 207 cooperativas; conviene una validación `MES_INCOMPLETO` y pedir el archivo completo.

## Fase 2: los demás archivos a Tmp

Con el mismo patrón de la fase 1:

- **Captaciones:** `dbo.TmpCaptaciones` con `fecha`, `cod_prov`, `cod_cant`, `name_final_prov`, `name_final_canton`, `shp_pro`, `shp_can`, `RUC`, `IFI`, `Tamano`, `Sector`, `tipo_deposito`, `Saldo`, `Cuentas` y `Clientes`. Se validan las 49 claves duplicadas y los códigos de mapa repetidos.
- **Cuentas de base_sis:** `dbo.TmpBaseSis` en formato largo, con `fecha`, `RUC`, `Tipoentidad`, `segmento`, `Tamano`, `cod_tamano`, `Estado`, `DPA_PR`, `Nom_Efi`, `cuenta` y `valor`.
  - Solo las columnas `@` numéricas puras; sin los grupos 6 y 7 (convención C2).
  - Las columnas `@` calculadas (las que terminan en `A`, `_acum`, `_prome`, `_nuevo` o `ES`) van al ETL de indicadores.
  - Se escribe por lotes de meses.
- **Indicadores de base_sis:** primero un inventario de solo lectura que clasifica las ~2.400 columnas:
  - (a) constantes o vacías, que se descartan;
  - (b) ya calculables por el catálogo, que se descartan;
  - (c) las que usa algún cuadro con `Calculo = 'JSON'`, que se cargan;
  - (d) el resto, pendiente de decisión.

  Después se llena `dbo.TmpBaseSisIndicadores` (`fecha`, `RUC`, `Codigo`, `Valor`) con los grupos (c) y (d).
- **base_sector:** `dbo.TmpBaseSector` en formato largo, con `fecha`, `Sector`, `Codigo` y `Valor`.
- **Criterio de salida:** cada `Tmp` cuadra con su `.rds` en filas y totales por mes.

**Estado al 2026‑12‑21:**

| ETL | Archivos | LocalDB | Servidor |
|---|---|---|---|
| Captaciones | `db/etl/20_captaciones_tmp.sql`, `tools/etl/r/etl_captaciones.R` | 273 866 filas, cuadre OK, 7 de 7 pruebas | 2026‑12‑21, lote `ED93EEA5-…`, `--hasta=2026-07`: 271 525 filas, 31 meses, cuadre OK, 0 errores, 4 avisos, 80 s |
| Cuentas de base_sis | `db/etl/30_basesis_tmp.sql`, `tools/etl/r/etl_baseSis.R` | Últimos 3 meses (2026‑07 a 2026‑09): 1 933 308 filas en `TmpBaseSis` y 972 en `TmpBaseSisEntidad`, cuadre OK, 0 errores, 7 de 7 pruebas | 2026‑12‑21, lote `81778F8E-…`: mismas filas, cuadre OK, 0 errores, 316 avisos, 112 s. Contra `B11` en 2026‑07 y 2026‑08: 476 452 cuentas comparadas, **0 distintas**; 13 entidades solo en el `.rds` y 16 solo en `B11`. 2026‑09 es `MES_NUEVO` (324 entidades) |
| Indicadores de base_sis | Inventario: `db/etl/35_basesis_indicadores_tmp.sql`, `tools/etl/r/inventario_baseSisIndicadores.R` | 2026‑12‑23, catálogo vacío: 2 749 columnas inventariadas desde 2024‑01 (27 de texto, 295 constantes, 2 427 numéricas con datos, 306 de ellas `@` no contables), 28 s; 7 de 7 pruebas | Pendiente: aplicar `35` y correr el inventario contra el catálogo real; luego la decisión de negocio sobre `C_CARGAR` y `D_PENDIENTE` |
| base_sector | — | — | Pendiente |

Cambio frente al plan: `TmpBaseSis` guarda solo `FechaID`, `RUC`, `cuenta` y `Saldo`; los datos de la entidad (`Tipoentidad`, `segmento`, `Tamano`, `Nom_Efi`…) van una vez por entidad y mes a `TmpBaseSisEntidad`, para no repetirlos en las 1.989 filas de cuentas. Las 364 columnas `@` con código no numérico se anotan como `CUENTA_NO_CONTABLE` y quedan para los indicadores.

---

# Etapa B: de Tmp a las tablas definitivas (MERGE)

## Fase 3: tablas definitivas y catálogos

- `dbo.Provincia (ProvinciaID char(2), Nombre, CodigoMapa)` y `dbo.Canton (CantonID char(4), ProvinciaID, Nombre, CodigoMapa)`. Primero se revisa si alguna base del servidor ya tiene un catálogo geográfico oficial que se pueda reutilizar, como `idce_sso_multitenant..Provincia` y `Canton` en el ejemplo.
- `dbo.TipoCredito` (7 valores) y `dbo.TipoDeposito` (5 valores).
- `dbo.colocaciones (FechaID, IFIID, CantonID, TipoCreditoID, PorVencer, Devenga, Vencida, Total)` y `dbo.captaciones (FechaID, IFIID, CantonID, TipoDepositoID, Saldo, Cuentas, Clientes)`.
- Opción `'C'` en `sp_colocaciones` y `sp_captaciones`: `MERGE` de los catálogos a partir de la `Tmp`.
- Decisión: cómo se resuelven los cantones con varios nombres y los códigos de mapa repetidos (tabla de corrección o arreglo en el R de origen).

**Estado al 2026‑12‑21:** construida en `db/etl/40_catalogos_definitivas.sql` y probada en LocalDB (10 de 10 en `localdb/05_pruebas_fase3_catalogos.sql`); falta aplicarla en el servidor.

Decisiones tomadas:

- **Catálogo geográfico propio.** No se reutiliza `idce_sso_multitenant`: está desactualizado (La Concordia como `0808`), usa claves sustitutas, mezcla países y crearía una dependencia entre bases. Las claves son los códigos DPA (`char(2)` y `char(4)`).
- **Las Golondrinas** (provincia 99 y cantón `NA` en el `.rds`) va a la provincia `99` "Zonas no delimitadas" y al cantón `9901`, sembrados con `Origen = 'PROPIO'`.
- **Correcciones en `dbo.CorreccionGeografica`**, aplicadas con `dbo.fnGeoCorregido` (una regla con nombre gana a una sin nombre; una del proceso gana a una general): `1402` llamado "1302 - BOLÍVAR" → `1302`; La Concordia `2302` con provincia `08` → `23`; provincia `99` sin cantón → `9901`. El nombre y el mapa de cada código son los mayoritarios, prefiriendo las filas sin corregir.
- Los nombres del `.rds` traen espacios no separables (`NCHAR(160)`) en 6 provincias (El Oro, Los Ríos, Morona Santiago…) y el prefijo "NN - " en algunos cantones: `C` los limpia.
- `C` solo inserta lo que falta (y completa `CodigoMapa` vacío en filas `Origen = 'RDS'`); nunca cambia ni borra. Las filas con códigos que no se pueden validar (por ejemplo cantón `#N/D`) se rechazan y el estado queda `COMPLETADO_CON_OBSERVACIONES`.
- **Para la fase 4:** los RUC que no están en `Ifi` (Caja Central Financoop `1791708040001` y CONAFIPS `1768168480001`) se rechazan y se cuentan en la bitácora.

## Fase 4: MERGE de colocaciones y captaciones

- Opción `'M'` según el patrón descrito arriba: cruce con `Ifi`, `Canton` y el tipo; suma de duplicados; `MERGE` por la clave del mes; `DELETE` limitado a los meses de la carga; resultado en `BitacoraCargaData`.
- Los RUC que no están en `Ifi` se rechazan y se cuentan en `FilasRechazadas` (decidido en la fase 3).
- **Criterio de salida:** los totales por mes y por tipo cuadran con el `.rds` y con la `Tmp`; la comparación con los cuadros GEO01 y GEO03 de los JSON queda documentada.

**Estado al 2026‑12‑23:** opción `'M'` en `10_colocaciones_tmp.sql` y `20_captaciones_tmp.sql`, probada en LocalDB con las `Tmp` cargadas hasta 2026‑07 (532 789 filas de colocaciones, 271 525 de captaciones): 12 de 12 en `localdb/06_pruebas_fase4_merge.sql`. **Servidor (2026‑12‑23):** colocaciones recargada con `--hasta=2026-07` (lote `911057A3-…`, 532 789 filas, cuadre OK, 0 errores, 41 avisos, 192 s); `C` dejó 25 provincias, 222 cantones, 7 tipos de crédito y 5 de depósito; `M` dejó 529 949 filas en `colocaciones` (2 840 rechazadas, las de Financoop y CONAFIPS, 19 561 millones) y 271 457 en `captaciones` (68 rechazadas, lote `ED93EEA5-…`), las dos `COMPLETADO_CON_OBSERVACIONES`. Las filas de `colocaciones` son exactamente las claves distintas de la `Tmp` sin las rechazadas. Falta la comparación con GEO01 y GEO03.

- `'M'` toma el último lote del proceso (el que llenó la `Tmp`); si recibe `@i_loteCarga`, debe ser ese. Se detiene si el lote no tiene `RESUMEN_CARGA` (carga cortada) o tiene observaciones `ERROR` en los meses a cargar; `RESUMEN_CARGA` no cuenta por sí mismo, para poder cargar los meses sanos con `@i_fechaid`.
- `TotalOrigen` es la suma de la `Tmp` (con las rechazadas) y `TotalDestino` la de la definitiva: la diferencia es lo rechazado.
- Los errores de `'C'` y `'M'` quedan solo en `BitacoraCargaData`; ya no escriben `ERROR_VALIDACION` en `ObservacionesCargaTmp`, que bloquearía el lote.
- En el servidor, colocaciones se vuelve a cargar con `--hasta=2026-07` antes de `'C'` y `'M'`: la carga del 2026‑12‑17 tiene el 2026‑08 incompleto y es anterior a la validación `MES_INCOMPLETO`.

## Fase 5: MERGE de base_sis (cuentas e indicadores)

- **Decisión previa, bloqueante:** si se ejecuta antes la fase 5 del repo (`dbo.IfiPeriodo`, segmento SEPS por mes; [db/fase5/README.md](../../db/fase5/README.md)), y qué regla de segmento se usa. Hay que considerar que `base_sector.rds` agrupa las cooperativas por `Tamaño`.
- **Opción `'M'` de `sp_baseSis`:**
  - `MERGE` de `Ifi` y de `IfiPeriodo`, arrastrando el último segmento válido cuando llega uno inválido;
  - `MERGE` de `B11` mes por mes.
- **Antes de aplicar:** la validación `'V'` de la etapa A ya dejó las diferencias contra `B11` como `DIFERENCIA_B11` en los meses 2024‑01 a 2026‑08; se revisan. Después entra el mes nuevo 2026‑09. El cambio de firma de `api.vVentana` hace que la API lance sola `api.CalcularCuadros`.
- **Opción `'M'` de `sp_baseSisIndicadores`:** `MERGE` de `IndicadorFin` (solo los códigos aprobados) y de `IndicadorData` por mes. El paso siguiente, fuera del ETL, es pasar filas del catálogo de `JSON` a `Fuente = 'INDICADOR'` ([docs/guia-agregar-formula.md](../../docs/guia-agregar-formula.md)).
- **Criterio de salida:** las pruebas de [db/fase0/04_pruebas.sql](../../db/fase0/04_pruebas.sql) y de la fase 4 del repo pasan, y la ventana termina en 2026‑09.

## Fase 6: base_sector (validación)

- Opción `'P'` (paridad) de `sp_baseSector`: compara `TmpBaseSector` con `api.ObtenerSaldosAgregado` y `api.ObtenerValoresCuadroSector`, y registra las diferencias como `SECTOR_NO_CUADRA` en `ObservacionesCargaTmp`. Hallazgos ya conocidos: BP cuadra exacto; CO1 usa `Tamaño` (2.157 MUSD en 2026‑08, frente a 24.922 MUSD con el segmento SEPS); Sis excluye unos 670 MUSD.
- Por defecto no se crea tabla definitiva. Solo si quedan indicadores de sector que la BD no reproduce, se crea `dbo.base_sector` con esos indicadores, con opción `'M'` y registro en `BitacoraCargaData`.

## Fase 7: orquestación y cierre

- `tools/etl/r/ejecutar_etl.R --proceso <colocaciones|captaciones|baseSis|baseSisIndicadores|baseSector> --etapa <tmp|definitiva> --desde 2024-01`.
- `db/etl/README.md`: orden de ejecución, permisos, *rollback* y consultas útiles a `ObservacionesCargaTmp` y `BitacoraCargaData`.
- Actualizar [docs/informe-sav-a-sql.md](../../docs/informe-sav-a-sql.md) y los issues del frontend (skill `actualizar-issues`) para los cuadros GEO y GEE.
- Fuera de alcance: exponer `colocaciones` y `captaciones` en la API ([docs/propuesta-cuadros-geograficos.md](../../docs/propuesta-cuadros-geograficos.md)).

## Decisiones pendientes

- **Fase 1:** confirmar que los duplicados se suman (no se descartan).
- **Fase 5:** si va antes `IfiPeriodo` y qué regla de segmento se usa; si se cargan las 10 cuentas resumen de los grupos 6 y 7; qué indicadores se aprueban.
- **Fase 6:** qué hacer con las diferencias de definición (CO1 por `Tamaño` frente al segmento SEPS; Sis sin unos 670 MUSD). Crear `base_sector` solo si hay indicadores que la BD no reproduce.
