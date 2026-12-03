# Rendimiento: BD frente a JSON

Requisito: todo cuadro servido desde la BD debe responder **igual o más rápido** que cuando se servía desde el JSON. Aquí se guardan las mediciones que lo comprueban, una por etapa del plan de migración.

## Cómo se mide

Con `tools/rendimiento/medir_api.py`, sobre dos instancias locales de la API con el mismo binario (Release) y en el mismo equipo:

| Instancia | Puerto | Configuración |
|---|---|---|
| Solo JSON (referencia) | 5101 | `--Datos:Sql:Habilitado=false` |
| Con BD | 5102 | La de `appsettings.json` |

Se miden de a una, en `Development` y sin token. Si el equipo está cargado se miden a la vez, de forma pareada (ver abajo).

**Peticiones:** todos los cuadros no macro, con:
- **Entidades:** las mismas 30 en los cuadros por entidad. Son fijas y repartidas entre bancos, cooperativas y mutualistas.
- **Sectores:** los 10 en los de sistema.
- **Vistas:** las tres en los balances.
- **Crédito:** `total` en cartera.

Además, `/entidades/{id}/reporte`, `/rankings` y `/sistema/series`: 904 peticiones por vuelta.

**Dos vueltas:**

| Vuelta | Qué mide | Estadístico |
|---|---|---|
| **Frío** | Primera petición de cada combinación de cuadro y entidad o sector, con la caché de la API vacía | p95 |
| **Caliente** | La misma lista, ya en caché | p50 |

**Detalles que evitan medir otra cosa:**
- Antes de medir se espera a que `/api/health` diga `Healthy`. En la ruta con BD se descarta además el primer reporte, que espera la precarga de REP01. Se mide el estado estable que ve un usuario, no el arranque.
- No se envía `If-None-Match`, así que no entra la caché HTTP (304). Sí se envía `Accept-Encoding: gzip`, como un navegador.
- El tiempo incluye la descarga completa de la respuesta.
- La BD está en otro equipo de la red (`192.168.1.5`), como en producción.

**Criterio "pasa":** la ruta con BD es igual o más rápida en p95 en frío **y** en p50 en caliente, con un margen de ruido de +10 % o +2 ms.

## Cómo repetirla

```bash
dotnet build BackendDF/src/BackendDF/BackendDF.csproj -c Release --artifacts-path <carpeta>
```

Levantar cada instancia (en `.claude/launch.json` están `api-solo-json` y `api-hibrida`), medirla y apagarla:

```bash
python -P tools/rendimiento/medir_api.py medir --base http://localhost:5101 --ruta json --salida docs/rendimiento/<etapa>-json.csv
```

```bash
python -P tools/rendimiento/medir_api.py medir --base http://localhost:5102 --ruta hibrida --salida docs/rendimiento/<etapa>-hibrida.csv
```

```bash
python -P tools/rendimiento/medir_api.py comparar docs/rendimiento/<etapa>-json.csv docs/rendimiento/<etapa>-hibrida.csv --salida docs/rendimiento/<etapa>.md
```

### Con el equipo cargado: medición pareada

Si otros programas usan la CPU, dos corridas secuenciales caen en momentos distintos y la diferencia es del equipo, no de la ruta. Señal: la corrida de solo JSON tarda mucho más que en la etapa anterior.

En ese caso se levantan las dos instancias a la vez y se mide con `tools/rendimiento/medir_pareado.py`:
- Cada petición va a una instancia y a la otra seguidas, alternando cuál va primero.
- La lista de peticiones es la misma.
- Escribe los mismos dos CSV.

```bash
python -P tools/rendimiento/medir_pareado.py --json http://localhost:5101 --salida-json docs/rendimiento/<etapa>-json-pareado.csv --bd http://localhost:5102 --salida-bd docs/rendimiento/<etapa>-precalculo-pareado.csv
```

Se comparan con `medir_api.py comparar`, igual que arriba. Ahí la diferencia pareada por petición también es útil: la mediana y cuántas veces gana cada ruta. Las colas de una y otra no coinciden en el tiempo.

## Mediciones

| Archivo | Qué compara |
|---|---|
| [`linea-base.md`](linea-base.md) | Solo JSON frente a la ruta con BD actual, antes de cualquier cambio (etapa 0) |
| [`etapa-1a.md`](etapa-1a.md) | Solo JSON frente a la ruta con BD con los atajos de la etapa 1a |
| [`etapa-1b.md`](etapa-1b.md) | Solo JSON frente a la ruta con BD que lee el precálculo (etapa 1b). CSV: `etapa-1b-json-a/b/c/d` (cuatro corridas de solo JSON), `etapa-1b-precalculo` (primera versión), `etapa-1b-vistas-precalculo`, `etapa-1b-gzip-precalculo` y `etapa-1b-entidad-precalculo` (estado final) |
| [`etapa-2a.md`](etapa-2a.md) | Etapa 2a: EFI03 y SFN03 completos en la BD (anualizados de `db/fase3/09`). CSV: `etapa-2a-json`, `etapa-2a-precalculo` |
| [`etapa-2b.md`](etapa-2b.md) | Etapa 2b: saldos de depósitos de CAR04 y EFI10 en la BD (`db/fase3/10`). CSV: `etapa-2b-json`, `etapa-2b-precalculo` |
| [`etapa-2c.md`](etapa-2c.md) | Etapa 2c: fuentes y usos, EFI04 y SFN04 completos en la BD (`db/fase3/11`, operación por término). Medición pareada. CSV: `etapa-2c-json-pareado`, `etapa-2c-precalculo-pareado`; las secuenciales `etapa-2c-json` y `etapa-2c-precalculo`, descartadas por la carga del equipo |
