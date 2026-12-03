# Etapa 2c — Fuentes y usos (EFI04 y SFN04) en la BD

2026‑11‑18. Compara la API solo JSON con la ruta con BD después de pasar a fórmula FUENTES, USOS y RESULTADOS (`db/fase3/11_fuentes_usos.sql`), con la operación por término nueva (`CuadroFilaTermino.Operacion`), y recalcular el precálculo. Mismo binario Release que las etapas anteriores y mismo equipo. Método en [README](README.md).

## Qué cambió

- **128 filas pasan de `JSON` a fórmula,** 64 de EFI04 y 64 de SFN04. Detalle en [`db/fase3/fuentes_usos_reporte.md`](../../db/fase3/fuentes_usos_reporte.md).
  - **Fuente** de una cuenta = max(Δ, 0) y **uso** = max(−Δ, 0), con Δ la variación del mes.
  - **Totales:** suman la fuente o el uso de cada cuenta.
  - **RESULTADOS:** INGRESOS = cuenta 5, GASTOS = cuenta 4, y R + F − U = 5 − 4 + la variación de las 24 cuentas.
- **EFI04 y SFN04 quedan 100 % en la BD** y dejan de leer el JSON. `/api/meta` cuenta 10 cuadros `bd` y 10 `mixto`; en la etapa 2b eran 8 y 12.
- **Servidor:** `06_pruebas_tiempo.sql` dio 24 de 24, después de corregir la prueba 6.
  - La prueba 6 exigía que todo EFI04 estuviera vacío en 2024‑01, el primer mes de `B11`.
  - INGRESOS, GASTOS e INGRESOS − GASTOS son niveles y sí tienen ese mes, igual que en el JSON. Pichincha: 188,943739, 178,659055 y 10,284684 frente a 188,9437, 178,6591 y 10,2847 publicados.
  - Ahora la prueba 6 excluye esas tres filas, y la 22 comprueba INGRESOS de 2024‑01.
- **Recálculo automático:** la API armó la carga 4 en 65 s.
  - Recalculó EFI04 (229 entidades, 19 923 series, 25,5 s) y SFN04 (10 sectores, 870 series, 22 s), y copió los otros 18.
  - SFN04 tarda más que los demás cuadros de sector (CAR04: 1,3 s) por la ruta de la operación por término en el SP de sector. Se paga una vez por carga.
  - `db/fase4/03_pruebas_precalculo.sql` en el servidor comparó 626 960 valores contra el cálculo en vivo: 0 distintos. Las diferencias que hay son de redondeo de punto flotante, como mucho 4,4 × 10⁻¹¹.

**Valores publicados frente a la BD:**
- El JSON publica EFI04 con 2 decimales, y sus totales son la suma de componentes ya redondeados. Pichincha 2026‑06, FUENTES ACTIVO: 270,49 publicado frente a 270,4801 exacto.
- La BD da el valor exacto, así que un total puede diferir del publicado en lo que suman los redondeos de sus términos.
- Las filas de VARIACIÓN MENSUAL, que salen de la BD desde la fase 3, ya se comportaban así.

## Por qué esta vez la medición es pareada

**Las dos corridas secuenciales de siempre no sirven esta vez:** el equipo estaba ocupado por otros programas (Visual Studio, Chrome), con la CPU al 44–57 % sin ninguna medición en curso.
- **Solo JSON** tardó 47,2 s en frío, frente a 27,3 s en la etapa 2b con el mismo binario.
- **Cuadros que no tocan la BD** (CAR02, CAR03, TEA01, TEA02 y SISTEMA) llegaron a ~500 ms de p95 en la instancia con BD.
- **Resultado:** la comparación salía de cuándo cayó la carga del equipo, no de la ruta. Los CSV quedan como registro (`etapa-2c-json.csv` y `etapa-2c-precalculo.csv`).

**Medición pareada** con [`tools/rendimiento/medir_pareado.py`](../../tools/rendimiento/medir_pareado.py):
- Las dos instancias están levantadas a la vez y cada petición va a una y a la otra seguidas, alternando cuál va primero. Así las dos comparten la carga del equipo.
- La lista de peticiones es la misma que en `medir_api.py`. Solo los rankings usan el último corte de cada instancia, como antes.
- Escribe los mismos CSV, que se comparan con `medir_api.py comparar`.

## Resultado (pareado)

| Peticiones | Solo JSON | BD | BD / JSON |
|---|---:|---:|---:|
| Frío, por entidad | 41,9 s | 19,8 s | 0,47 |
| Frío, todo | 46,1 s | 24,2 s | 0,53 |
| Caliente, todo | 24,9 s | 23,3 s | 0,94 |

- **En frío, la BD tarda la mitad.** En caliente, a la par.
- **SFN04 pasa:** p95 en frío 32 frente a 37 ms. En caliente, p50 9 frente a 22 ms: la BD fue más rápida en los 10 sectores.
- **EFI04 pasa en caliente** (p50 16 frente a 15 ms; mediana de la diferencia pareada −0,3 ms; la BD igual o más rápida en 16 de 30). **En frío queda a 2 ms del margen** (p95 37 frente a 32 ms).

## EFI04 en frío

Para ver si EFI04 es más lento por sí mismo, se repitió su petición en frío con entidades que ninguna instancia había cargado.
- **Orden:** primero EFI01 de la entidad, como en la medición; después una pausa de 1,5 s para la precarga del JSON en segundo plano; después el cuadro en las dos instancias seguidas.
- **Resultados:**

| Prueba | Cuadro | JSON p50 / p95 | BD p50 / p95 | Diferencia pareada (mediana) | BD igual o menor |
|---|---|---:|---:|---:|---:|
| 99 entidades | EFI04 | 14,0 / 162,7 | 16,7 / 143,4 | +3,4 ms | 23 / 99 |
| 100 entidades, instancias nuevas | EFI02 | 24,4 / 154,2 | 26,5 / 202,4 | +2,8 ms | 35 / 100 |
| | EFI03 | 30,8 / 164,9 | 42,0 / 383,6 | +2,9 ms | 36 / 100 |
| | EFI04 | 27,1 / 116,2 | 30,2 / 108,1 | +1,8 ms | 40 / 100 |

- **EFI04 se comporta igual que EFI02 y EFI03,** que ya salían de la BD y pasaron sus etapas. Los tres muestran el mismo sesgo de +2–3 ms en la primera petición de una entidad nueva, y EFI04 es el menor. No es un retroceso de esta etapa.
- **En p95 EFI04 gana en las dos pruebas** (143 frente a 163 ms y 108 frente a 116 ms). Las colas son del equipo y no coinciden entre los pares, por ejemplo (788, 15) o (158, 549).
- **No es la precisión de los valores:** la BD manda EFI04 con todos los decimales (10,5 KB frente a 8,1 KB comprimidos). Pero no hay caché de respuestas, así que en caliente también se serializa todo, y ahí va a la par.

## Comparación pareada completa

Margen de ruido: la diferencia con la corrida de solo JSON de la etapa 2b. Con el equipo cargado, el veredicto de un cuadro suelto es poco fiable: también salen ❌ cuadros que no tocan la BD (GEO02, GEO04, PDA01, PDA02, PDE01, SISTEMA, TEA02 y TPE01).

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 %, +2 ms o el ruido medido del cuadro (diferencia entre dos corridas de solo JSON), el mayor.

**29 de 46 pasan.** No pasan: CAR01, CAR02, CAR04, CAR05, EFI04, EFI07, EFI10, GEO02, GEO04, PDA01, PDA02, PDE01, SFN02, SFN06 vertical, SISTEMA, TEA02, TPE01.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON | Solo JSON, 2.ª corrida (s) |
|---|---|---:|---:|---:|---:|
| entidad | frio | 41.9 | 19.8 | 0.47 | 22.6 |
| entidad | caliente | 18.7 | 16.7 | 0.90 | 10.7 |
| sector y otros | frio | 4.2 | 4.4 | 1.04 | 4.7 |
| sector y otros | caliente | 6.3 | 6.6 | 1.06 | 4.4 |
| todo | frio | 46.1 | 24.2 | 0.53 | 27.3 |
| todo | caliente | 24.9 | 23.3 | 0.94 | 15.1 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | Ruido frío / caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---:|---|
| CAR01 | mixto | 31 | 32 | 8 | 14 | 4 / 3 | ❌ |
| CAR02 | json | 22 | 37 | 11 | 8 | 12 / 0 | ❌ |
| CAR03 | json | 22 | 25 | 20 | 26 | 13 / 11 | ✅ |
| CAR04 | mixto | 31 | 36 | 9 | 21 | 14 / 2 | ❌ |
| CAR05 | mixto | 34 | 31 | 8 | 14 | 6 / 3 | ❌ |
| EFI01 | bd | 1 080 | 287 | 21 | 12 | 712 / 11 | ✅ |
| EFI02 | bd | 36 | 33 | 19 | 10 | 2 / 11 | ✅ |
| EFI03 | bd | 37 | 34 | 11 | 12 | 3 / 3 | ✅ |
| EFI04 | bd | 32 | 37 | 15 | 16 | 1 / 5 | ❌ |
| EFI05 | mixto | 33 | 33 | 10 | 14 | 17 / 7 | ✅ |
| EFI06 horizontal | bd | 47 | 47 | 41 | 40 | 4 / 5 | ✅ |
| EFI06 saldo | bd | 1 162 | 224 | 33 | 21 | 845 / 9 | ✅ |
| EFI06 vertical | bd | 64 | 73 | 45 | 38 | 29 / 20 | ✅ |
| EFI07 | mixto | 37 | 52 | 19 | 16 | 6 / 12 | ❌ |
| EFI08 | json | 30 | 30 | 27 | 20 | 1 / 21 | ✅ |
| EFI09 | json | 70 | 47 | 24 | 28 | 40 / 13 | ✅ |
| EFI10 | mixto | 30 | 26 | 14 | 19 | 3 / 3 | ❌ |
| EFI11 | mixto | 34 | 33 | 13 | 12 | 5 / 1 | ✅ |
| EFI12 | mixto | 45 | 52 | 21 | 27 | 23 / 13 | ✅ |
| EFI13 | mixto | 33 | 32 | 23 | 15 | 5 / 16 | ✅ |
| GEE01 | - | 32 | 32 | 26 | 17 | 5 / 20 | ✅ |
| GEE03 | - | 33 | 33 | 27 | 11 | 2 / 20 | ✅ |
| GEE04 | - | 31 | 32 | 17 | 14 | 9 / 12 | ✅ |
| GEO01 | - | 31 | 27 | 22 | 17 | 1 / 17 | ✅ |
| GEO02 | - | 26 | 29 | 25 | 21 | 2 / 19 | ❌ |
| GEO03 | - | 27 | 30 | 16 | 10 | 6 / 10 | ✅ |
| GEO04 | - | 29 | 24 | 12 | 36 | 6 / 5 | ❌ |
| PDA01 | - | 31 | 30 | 11 | 31 | 3 / 2 | ❌ |
| PDA02 | - | 19 | 29 | 10 | 17 | 12 / 6 | ❌ |
| PDE01 | - | 32 | 30 | 16 | 29 | 1 / 8 | ❌ |
| PDE02 | - | 29 | 28 | 12 | 12 | 2 / 5 | ✅ |
| RANKING | - | 38 | 36 | 11 | 10 | 19 / 1 | ✅ |
| REP01 | mixto | 47 | 40 | 31 | 19 | 0 / 4 | ✅ |
| SFN01 | bd | 30 | 36 | 28 | 28 | 8 / 11 | ✅ |
| SFN02 | bd | 35 | 37 | 18 | 28 | 5 / 1 | ❌ |
| SFN03 | bd | 30 | 35 | 33 | 16 | 10 / 5 | ✅ |
| SFN04 | bd | 37 | 32 | 22 | 9 | 6 / 5 | ✅ |
| SFN05 | json | 19 | 28 | 15 | 16 | 12 / 14 | ✅ |
| SFN06 horizontal | bd | 45 | 30 | 37 | 34 | 18 / 15 | ✅ |
| SFN06 saldo | bd | 68 | 61 | 109 | 90 | 17 / 44 | ✅ |
| SFN06 vertical | bd | 58 | 54 | 30 | 37 | 17 / 1 | ❌ |
| SISTEMA | - | 32 | 55 | 8 | 14 | 17 / 23 | ❌ |
| TEA01 | - | 27 | 21 | 9 | 9 | 4 / 1 | ✅ |
| TEA02 | - | 26 | 30 | 13 | 10 | 2 / 6 | ❌ |
| TPE01 | json | 31 | 38 | 23 | 20 | 2 / 17 | ❌ |
| TPE02 | json | 30 | 33 | 16 | 17 | 2 / 9 | ✅ |
