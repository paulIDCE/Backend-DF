# Fase 4 — Precálculo de cuadros: calcular al cargar, leer al servir

**Objetivo:** que los cuadros servidos desde la BD respondan igual o más rápido que desde el JSON.

**Problema:**
- Sin caché, el SP recalcula las fórmulas sobre toda la historia de `B11` en cada petición: EFI06 de una entidad tarda 0,5–0,8 s y SFN06 de un sector 0,4–1,4 s.
- El JSON, en cambio, ya está calculado.
- Mediciones en [`docs/rendimiento/`](../../docs/rendimiento/README.md).

**Solución:** después de cada carga de datos, todos los cuadros del catálogo se calculan una vez y se guardan. Las peticiones solo leen.

## Ruta de una petición

1. **Memoria de la API.** Los sectores quedan precargados.
2. **`dbo.CuadroValor`.**
   - **Entidades:** la primera petición de una entidad trae todos sus cuadros (salvo REP01) en un solo viaje: un `api.ObtenerValoresPrecalculados` por cuadro en el mismo lote. Los siguientes cuadros de esa entidad salen de memoria.
   - **Sectores:** precargados al adoptar la carga.
3. **Cálculo en vivo.** Los SP de siempre, si la carga aún no está precalculada o el cuadro no es vigente.
4. **JSON.** Si SQL falla, igual que antes.

**Los valores son los mismos que en vivo:** `api.CalcularCuadros` llama a `api.ObtenerValoresCuadroEntidades` / `api.ObtenerValoresCuadroSector` sin cambios y guarda cada número con `CONVERT(…, 3)`, una conversión sin pérdida.

**Se guardan comprimidos** (desde el 2026‑11‑16): cada serie es `COMPRESS` (gzip) del arreglo `[v1,v2,…]`, con el cero escrito `0`.
- **Por qué:** en una lectura en frío lo que más tarda es el envío desde la BD a la API, no la consulta. La mitad de los valores son ceros, y cada uno ocupaba 23 caracteres (`0.0000000000000000e+000`).
- **Cuánto:** una entidad completa baja de 2,4 MB a 0,4 MB. EFI06 de una entidad tardaba 0,23–0,29 s solo en llegar.
- **Sin cambio de valores:** `0` es el mismo cero, y el cero negativo queda `-0`. La API descomprime cada serie (unos 7 µs).

**Salvo el último dígito binario,** que tampoco es fijo en vivo.
- **Por qué:** SQL Server suma en paralelo y el orden de la suma cambia ese dígito.
- **Cuánto:** medido en el servidor el 2026‑11‑16, dos ejecuciones seguidas de SFN06 nacional difieren en 21 392 de 100 548 valores, como mucho 3 × 10⁻¹¹ sobre valores de hasta 114 090.
- **Cómo se prueba:** las pruebas aceptan esa diferencia de redondeo, |a − b| ≤ 10⁻⁹·(|a| + |b|) + 10⁻⁹, millones de veces menor que los decimales publicados. Cualquier otra diferencia, o un valor que falte en un lado, es una falla.

## Scripts

| # | Script | Qué hace |
|---|---|---|
| 1 | `01_precalculo_tablas.sql` | `dbo.SectorCalculo` (los 10 sectores, igual que `FiltrosSistema.cs`), `dbo.CargaCalculo`, `dbo.CargaCalculoCuadro` y `dbo.CuadroValor`. Si la tabla es de la primera versión (series en texto), la convierte al formato comprimido sin recalcular. Idempotente |
| 2 | `02_precalculo_procedimientos.sql` | `api.CalcularCuadros`, `api.ObtenerEstadoCalculo`, `api.ObtenerValoresPrecalculados`, `api.fnFirmaCuadro`, `api.fnDesempacarSerie` y `dbo.EmpaquetarSeries`. Idempotente |
| 3 | `03_pruebas_precalculo.sql` | **Solo lectura.** Compara el precalculado con el cálculo en vivo en todos los cuadros vigentes, para 3 entidades y 3 sectores, y mide la lectura |
| — | `localdb/01_pruebas_precalculo.sql` | Pruebas con datos sintéticos (nunca contra el servidor) |

**Requiere:** fase 0, fase 2, fase 3 · 03 (operaciones en el tiempo) y, para que la API sepa qué cuadros tienen fórmula, fase 3 · 08.

## Cómo instalarlo en el servidor

**1. Tablas y procedimientos.** No calculan nada:

```bash
sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <usuario> -P <clave> -b -I -f 65001 -i db/fase4/01_precalculo_tablas.sql -i db/fase4/02_precalculo_procedimientos.sql
```

**2. El primer cálculo.** Tarda unos 10–20 minutos. EFI06 es lo más pesado, con unos 0,7 s por entidad y vista. Hay dos formas:
- **A mano**, para todas las entidades con datos:

  ```bash
  sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <usuario> -P <clave> -b -I -f 65001 -t 0 -Q "EXEC api.CalcularCuadros"
  ```

- **Desde la API**, con `Datos:Sql:Precalculo:Habilitado = true` y `Calcular = true`. Calcula solo las 229 entidades del mapa.

**3. Comprobar:**

```bash
sqlcmd -S 192.168.1.5 -d idce_bco_coop -U <usuario> -P <clave> -b -I -f 65001 -i db/fase4/03_pruebas_precalculo.sql
```

### Actualizar desde la primera versión (series en texto)

Se vuelven a ejecutar `01` y `02`, en ese orden y juntos, como en el paso 1:
- `01` copia la carga existente a una tabla nueva, con cada serie comprimida, y las intercambia. No recalcula: tarda lo que tarda leer la tabla una vez.
- Si hay un `api.CalcularCuadros` en curso, `01` se detiene sin tocar nada (`Hay un precálculo en curso`); se repite al terminar.
- `02` se niega a instalarse si la tabla no está convertida.
- Al final, comprobar con `03`.

**La API tiene que ser la de esta versión.** La anterior lee la serie como texto y fallaría con la tabla convertida. La nueva lee los dos formatos, así que conviene actualizarla primero.

## Cómo se mantiene

**Carga nueva (ETL):** cambia la firma de `B11`. La API la detecta en su próxima revisión y lanza `api.CalcularCuadros` en segundo plano. Mientras tanto se calcula en vivo; al terminar, adopta la carga nueva de una sola vez.

**Fórmula editada** (con `docs/guia-agregar-formula.md`):
- `api.fnFirmaCuadro` cambia y ese cuadro deja de estar vigente: la API lo calcula en vivo.
  - Incluye la operación por término (`CuadroFilaTermino.Operacion`) solo cuando la hay, así que instalarla no cambia la firma de los cuadros que no la usan.
  - Por eso `02` exige `db/fase3/03` con esa columna (error 50043 si falta).
- El siguiente cálculo solo recalcula ese cuadro; los demás se copian.
- La API rearma su contexto para leer el catálogo nuevo.

**Una ejecución a la vez:** `api.CalcularCuadros` toma `sp_getapplock`. Si otra instancia lo intenta, recibe `OCUPADO`.

**Fallos:**
- **ERROR:** si falla, o si `B11` cambia mientras calcula, la carga queda en `ERROR` y se sigue calculando en vivo. La API no reintenta la misma firma antes de `HorasEsperaTrasError` (6 h).
- **Ejecución interrumpida:** si alguien detiene una ejecución a mitad, la siguiente la marca como `ERROR` y borra sus restos.

**Espacio:** con las series comprimidas, unos 0,1 GB por carga. Se guardan dos cargas a lo sumo, la que se usa y la que se arma. Las anteriores se borran al empezar el siguiente cálculo, no al terminar, para que ninguna lectura en curso se quede sin datos.

**Forzar un recálculo completo:** `EXEC api.CalcularCuadros @Forzar = 1`.

## Configuración en la API (`Datos:Sql:Precalculo`)

| Clave | Por defecto | Qué hace |
|---|---|---|
| `Habilitado` | `false` | Lee el precálculo. En `false`, todo se calcula en vivo, como antes de la fase 4 |
| `Calcular` | `true` | La API lanza el cálculo al ver una carga sin precálculo. En `false`, solo lee lo calculado a mano |
| `LoteEntidades` | 40 | Entidades por llamada al SP de valores |
| `HorasEsperaTrasError` | 6 | No reintenta una firma que falló antes de este plazo |
| `MinutosEntreCalculos` | 60 | Mínimo entre dos disparos desde la misma instancia |

`/api/meta` informa el estado en `advertencias` (carga leída, cálculo en curso o error) y agrega la fuente `precalculo-cuadros`.

**Permisos:** el usuario de la API necesita `EXECUTE` sobre `api.CalcularCuadros`, que escribe en `dbo.CuadroValor`. Hoy usa `sa`.

## Pruebas en LocalDB

Con datos sintéticos, nunca contra el servidor:

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase3/localdb/00_base_minima.sql
```

Después, en orden:
1. fase 0: `00`–`03`;
2. fase 2: `00`–`02`;
3. fase 3: `01`, `03`, `04` y `07`;
4. fase 4: `01` y `02`, dos veces para probar idempotencia.

Por último:

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -b -f 65001 -i db/fase4/localdb/01_pruebas_precalculo.sql
```

```bash
sqlcmd -S "(localdb)\MSSQLLocalDB" -E -I -i db/fase3/localdb/99_borrar.sql
```

**Qué cubre:**
- precalculado igual al vivo en los 19 cuadros con fórmula, 3 entidades y los sectores con datos;
- una segunda ejecución reutiliza todo;
- editar una fórmula deja ese cuadro no vigente y la siguiente ejecución recalcula solo ese;
- limpieza de cargas anteriores;
- lectura filtrada;
- formato: cada serie comprimida, JSON válido y con los ceros como `0`.

**Resultado al 2026‑11‑16:**
- 9 de 9 pruebas en verde, también al repetirlas sobre cargas existentes. El script del servidor `03` también pasa en LocalDB.
- **Conversión desde la primera versión:** se calculó con los scripts anteriores y se ejecutaron los nuevos encima. Los 18 815 valores quedaron idénticos, la carga siguió `LISTA` y el cálculo siguiente reutilizó los 19 cuadros.
