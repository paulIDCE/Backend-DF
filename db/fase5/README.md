# Fase 5 — Segmento de cada entidad por mes

Los sectores *Coop. Segmento 1/2/3* pasan a sumar las cooperativas según su segmento de la SEPS **en cada mes** (columna `segmento` del `.sav`, S1…S5). Hasta ahora usaban `Ifi.Segmento`: un valor fijo, sacado de la columna `Tamaño` la primera vez que el ETL veía la entidad (convención C3 del informe).

**Decisión:** opción 2 por mes, pedida por el usuario el 2026‑12‑02.

## Lo que hay que saber antes de ejecutar

**Los JSON publicados que hay hoy en el repositorio no siguen ninguna de las dos columnas que usaba la BD.** Los recibidos el 2026‑10‑13 (`base_estru_sistema` y `base_balances`) agrupan por **`cod_tamaño` del mes**: lo reproducen exacto en los 32 meses de S1, S2 y S3. Los JSON analizados el 2026‑10‑02 sí seguían `segmento`. Detalle en `segmentos_historicos_reporte.md` y en el informe §0.2.

| Regla | Meses iguales al JSON actual (S1 / S2 / S3) | Ajuste a los umbrales de activo de la SEPS |
|---|---|---|
| **`segmento` del mes (esta fase)** | 0 / 0 / 0 de 32 | 80 % exacto, 12 % a un segmento, 8 % sin valor |
| `cod_tamaño` del mes | 32 / 32 / 32 | 61 % exacto, 35 % a un segmento, 3 % a dos o más |
| `Tamaño` (BD hasta hoy) | 2 / 2 / 2 | — |

**Activo (cuenta 1), millones USD:**

| Sector | Mes | Esta fase | JSON actual | BD hasta hoy (`Tamaño`) |
|---|---|---:|---:|---:|
| Coop. Segmento 1 | 2024‑01 | 21 391,61 | 18 535,38 | 2 036,8 |
| Coop. Segmento 1 | 2026‑06 | 24 736,07 | 21 316,69 | 2 130,0 |
| Coop. Segmento 2 | 2026‑06 | 3 910,27 | 4 243,84 | — |
| Coop. Segmento 3 | 2026‑06 | 1 532,29 | 4 436,68 | — |

El Sistema, los sectores de bancos, el SFPS (todas las cooperativas) y la mutualista no cambian: los bancos siguen por `Tamaño` del mes, que en 2024‑2026 es el mismo que tienen en `Ifi`.

## Archivos

| Archivo | Qué hace |
|---|---|
| `01_segmento_mensual.sql` | Crea `dbo.IfiPeriodo (IFIID, FechaID, Segmento, Origen)` y una copia de `Ifi.Segmento` para volver atrás. Llena una fila por entidad y mes de `B11` con el segmento de `Ifi`. Rehace `api.vSaldoAgregado` con el segmento del mes, en una transacción, y cambia la firma de `api.vVentana` para que incluya tipo y segmento |
| `02_segmentos_historicos.sql` | **Generado** por `tools/etl/generar_segmentos_mensuales.py` desde el `.sav`. Carga el segmento de 2024‑01 a 2026‑08 (10 349 filas, una por cada entidad y mes de `B11`) y deja en `Ifi.Segmento` de cada cooperativa el de su último mes |
| `03_etl_segmento_mensual.sql` | Crea `dbo.sp_etl_bce_v2`, la carga mensual desde esta fase: guarda en `IfiPeriodo` el segmento de cada mes que carga, antes de los saldos. **`dbo.sp_etl_bce` no se modifica** |
| `04_pruebas_segmento.sql` | 13 pruebas de solo lectura en el servidor |
| `99_rollback.sql` | Vuelve al segmento fijo por `Tamaño` |
| `segmentos_historicos_reporte.md` | Arrastres, cambios de segmento y activo por mes frente al JSON |
| `localdb/` | Pruebas con datos sintéticos (nunca en el servidor) |

**Origen de cada fila de `IfiPeriodo`:**
- `SAV`: el `.sav` trae un segmento válido ese mes (cooperativas S1…S5; bancos por `Tamaño`; mutualistas y banca pública 0).
- `ARRASTRE`: el `.sav` trae un valor inválido y se usa el último segmento válido de la cooperativa. En 2026 unas 95 cooperativas por mes traen las dos primeras letras del nombre (`CA`, `EM`, `IN`…): 759 filas, casi todas S4 y una S3.
- `IFI`: no hay valor válido en ningún mes anterior; se copia `Ifi.Segmento`. Tras `02` no queda ninguna en la ventana.

**`sp_etl_bce_v2` frente a `sp_etl_bce`:** hace lo mismo, con estos cambios.
- No reemplaza el `segmento` de las cooperativas por su `Tamaño`.
- Una fila `SAV` solo la cambia otro valor válido. Volver a correr la carga con las filas que hoy tiene `B11Temp` (2026‑01 a 2026‑08, con el segmento ya reemplazado por `Tamaño`) no deshace la carga histórica.
- Las entidades nuevas entran a `Ifi` con su último segmento válido.
- **Repara** los meses de `B11` que no tengan segmento: les pone el del mes anterior o el de `Ifi`. Se puede correr con `B11Temp` vacío solo para reparar.
- `SET XACT_ABORT ON`: un error detiene la carga en vez de seguir a medias.
- `DBCC SHRINKFILE` solo si existe el archivo de log con ese nombre.
- No trae el script R en la cabecera: es el mismo de `sp_etl_bce`, sin cambios.

> ⚠️ **Desde esta fase la carga se hace con `EXEC dbo.sp_etl_bce_v2`.** Si alguien corre `dbo.sp_etl_bce`, los meses que cargue quedan sin segmento. Sus saldos no entran en **ningún** sector, ni en el Sistema, hasta correr `sp_etl_bce_v2`, que los repara. La prueba 1 de `04` detecta ese caso.

## Ejecución en el servidor

Los cuatro seguidos, en una sola llamada. `01` rehace el índice de la vista sobre los 15,8 M de filas de `B11`. Mientras tanto las lecturas de la API esperan, no fallan:

```bash
sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <usuario> -P <clave> -b -I -f 65001 -i db/fase5/01_segmento_mensual.sql -i db/fase5/02_segmentos_historicos.sql -i db/fase5/03_etl_segmento_mensual.sql -i db/fase5/04_pruebas_segmento.sql
```

**Resultado esperado:**
- `01`: 10 349 filas nuevas en `IfiPeriodo` y la vista rehecha.
- `02`: 10 349 filas cambiadas, porque todas pasan de origen `IFI` a `SAV` o `ARRASTRE`. De ellas, 3 633 cambian de segmento. Además, 134 cooperativas reciben un `Ifi.Segmento` nuevo: por ejemplo, JEP pasa de 0 (*Sin Segmento*) a 1.
- `04`: 13 OK.

**Si `01` o `02` se detiene con el error 50051:** la API estaba precalculando. Esperar a que termine (`SELECT TOP 1 Estado FROM dbo.CargaCalculo ORDER BY CargaID DESC`) y repetir la llamada. Los scripts son idempotentes.

**Después:**
- La firma de los datos cambia, así que la API recalcula todos los cuadros al verla: unos 12 minutos, con el cálculo en vivo mientras tanto. También se puede lanzar a mano: `EXEC api.CalcularCuadros` (ver fase 4).
- El texto de la advertencia C3 de `/api/meta` cambia al desplegar el backend de esta rama.

**Cargas siguientes:** el mismo script R → `B11Temp` → **`EXEC dbo.sp_etl_bce_v2`**. Si se vuelve a generar el `.sav` con otra historia, `02` se puede regenerar y volver a ejecutar:

```bash
python -P tools/etl/generar_segmentos_mensuales.py   # --sav RUTA --desde 2024-01
```

## Volver atrás

```bash
sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <usuario> -P <clave> -b -I -f 65001 -i db/fase5/99_rollback.sql
```

**Qué hace:**
- La vista vuelve a `Ifi.Segmento`.
- `Ifi.Segmento` vuelve a sus valores de antes de `01`.
- Se borran `sp_etl_bce_v2`, `IfiPeriodo` y la copia. Las cargas vuelven a `sp_etl_bce`, que quedó como estaba.

La firma conserva tipo y segmento, así que la API recalcula de nuevo. Para volver a la fase 5: `01`, `02` y `03`.

## Pruebas en LocalDB

Nunca contra el servidor:

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase3/localdb/00_base_minima.sql -i db/fase5/localdb/00_preparar_etl.sql
```

Después, en orden:
1. fase 0: `00`–`03`;
2. fase 2: `00`–`02`;
3. fase 3: `01`, `03` y `04`;
4. fase 4: `01` y `02`;
5. fase 5: `01`, `02` y `03`, dos veces cada uno.

`00_preparar_etl.sql` crea también una copia de `sp_etl_bce` como está en el servidor, sin el script R. Luego:

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase5/localdb/01_pruebas_segmento.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase5/99_rollback.sql -i db/fase5/99_rollback.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -v Paso=ROLLBACK -i db/fase5/localdb/02_pruebas_rollback.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase5/01_segmento_mensual.sql -i db/fase5/02_segmentos_historicos.sql -i db/fase5/03_etl_segmento_mensual.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -v Paso=REAPLICADO -i db/fase5/localdb/02_pruebas_rollback.sql
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -i db/fase3/localdb/99_borrar.sql
```

**Resultado al 2026‑12‑03:** 15 de 15 pruebas en `01_pruebas_segmento.sql`, 4 de 4 tras volver atrás y 1 de 1 al aplicar de nuevo. La prueba del precálculo (`db/fase4/localdb/01_pruebas_precalculo.sql`) sigue en verde sobre la vista nueva.

**Qué cubre:**
- `02` encuentra las cooperativas por RUC: JEP pasa a S1 y San José SJ a S4 con arrastre en 2026. Un mes que falta en el `.sav` conserva el segmento de `Ifi`.
- La firma nueva detecta que una entidad cambió de segmento. La suma de control anterior no lo detectaba cuando la entidad era la única de su segmento.
- **Carga con `sp_etl_bce_v2`:**
  - banco por `Tamaño`;
  - cooperativa con su `S` y el arrastre de un valor inválido;
  - entidad nueva, que entra con su último segmento válido;
  - cuentas 6/7 e indicadores, como antes.
- Repetir la carga con dígitos viejos no cambia nada. Un valor válido posterior corrige un arrastre o un `IFI`.
- Un mes cargado con el `sp_etl_bce` original queda fuera de todo sector; `sp_etl_bce_v2` con `B11Temp` vacío lo repara.
- Vuelta atrás y nueva aplicación.
