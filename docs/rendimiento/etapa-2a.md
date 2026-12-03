# Etapa 2a — EFI03 y SFN03 completos en la BD

2026‑11‑17. Compara la API solo JSON con la ruta con BD después de pasar a fórmula los anualizados pendientes (`db/fase3/09_anualizados_bd.sql`) y recalcular el precálculo. Mismo binario Release que la etapa 1b, mismo equipo y 904 peticiones por vuelta. Método en [README](README.md).

## Qué cambió

- **51 filas `@<cuenta>A`** de EFI03, SFN03 y REP01 (17 en cada uno) pasan de `JSON` a `SUMA` con `ANUALIZADO` de su cuenta.
  - Se validaron contra los saldos de la BD: 0 fallas en 229 entidades y 10 sectores. Detalle en [`db/fase3/anualizados_bd_reporte.md`](../../db/fase3/anualizados_bd_reporte.md).
  - En el servidor, `06_pruebas_tiempo.sql` dio 18 de 18.
- **EFI03 y SFN03 quedan 100 % en la BD:** la API ya no lee el JSON para EFI03. `/api/meta` cuenta 8 cuadros solo de BD (antes 6). REP01 sigue mixto por sus otras filas.
- **Recálculo automático:** la API detectó el cambio de firma y armó la carga 2 en 3 min 46 s.
  - Recalculó solo EFI03 (72 s), REP01 (104 s) y SFN03 (3 s); copió los otros 16.
  - `db/fase4/03_pruebas_precalculo.sql` en el servidor: 612 341 valores comparados contra el cálculo en vivo, 0 distintos (31 414 solo por redondeo de punto flotante, como mucho 4,6 × 10⁻¹¹).

## Resultado

| Peticiones | Solo JSON | BD | BD / JSON |
|---|---:|---:|---:|
| Frío, por entidad | 23,3 s | 22,6 s | 0,97 |
| Frío, todo | 28,9 s | 28,1 s | 0,97 |
| Caliente, todo | 21,5 s | 22,2 s | 1,03 |

- **A la par del JSON.** El caliente con BD (22,2 s) está dentro del rango de las cinco corridas de solo JSON de estos dos días (19,9–23,2 s).
- **EFI03 pasa la puerta:** p95 en frío 35 ms frente a 34 ms; p50 en caliente 18 ms frente a 25 ms.
- **REP01 pasa:** 49 frente a 58 ms en frío.
- **SFN03 sale ❌ por ruido.** Los sectores se sirven de memoria en las dos rutas, y sus tiempos son bimodales en ambas (unos 10–15 ms o 25–40 ms). Con 10 sectores, el p50 depende de en cuál cae: en la corrida de la etapa 1b, la BD dio 14 ms para este mismo cuadro.

## Cómo leer la tabla por cuadro

- **Referencia:** la corrida de solo JSON tomada a continuación de la de BD. El ruido es la diferencia con la corrida D de la etapa 1b.
- **El veredicto por cuadro está en el piso del ruido:** ver [etapa 1b](etapa-1b.md#por-cuadro). Varios cuadros que no tocan la BD (GEO, PDA, PDE) salen ❌ con el mismo código en las dos instancias.

## Comparación con la corrida de solo JSON

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 %, +2 ms o el ruido medido del cuadro (diferencia entre dos corridas de solo JSON), el mayor.

**28 de 46 pasan.** No pasan: CAR01, EFI05, EFI07, EFI09, EFI12, GEE03, GEO01, GEO02, GEO03, GEO04, PDA01, PDE01, PDE02, SFN03, SFN05, SFN06 vertical, SISTEMA, TEA01.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON | Solo JSON, 2.ª corrida (s) |
|---|---|---:|---:|---:|---:|
| entidad | frio | 23.3 | 22.6 | 0.97 | 29.0 |
| entidad | caliente | 16.1 | 16.7 | 1.04 | 17.4 |
| sector y otros | frio | 5.5 | 5.5 | 1.00 | 6.6 |
| sector y otros | caliente | 5.4 | 5.5 | 1.01 | 5.4 |
| todo | frio | 28.9 | 28.1 | 0.97 | 35.7 |
| todo | caliente | 21.5 | 22.2 | 1.03 | 22.7 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | Ruido frío / caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---:|---|
| CAR01 | mixto | 37 | 45 | 20 | 26 | 34 / 1 | ❌ |
| CAR02 | json | 42 | 47 | 22 | 29 | 10 / 11 | ✅ |
| CAR03 | json | 16 | 37 | 22 | 17 | 23 / 12 | ✅ |
| CAR04 | json | 30 | 31 | 27 | 11 | 8 / 5 | ✅ |
| CAR05 | mixto | 32 | 31 | 13 | 8 | 1 / 2 | ✅ |
| EFI01 | bd | 273 | 311 | 25 | 25 | 176 / 3 | ✅ |
| EFI02 | bd | 32 | 34 | 24 | 28 | 6 / 8 | ✅ |
| EFI03 | bd | 34 | 35 | 25 | 18 | 3 / 1 | ✅ |
| EFI04 | mixto | 31 | 34 | 27 | 15 | 3 / 7 | ✅ |
| EFI05 | mixto | 32 | 32 | 12 | 25 | 3 / 7 | ❌ |
| EFI06 horizontal | bd | 53 | 50 | 41 | 32 | 17 / 4 | ✅ |
| EFI06 saldo | bd | 202 | 213 | 40 | 35 | 125 / 9 | ✅ |
| EFI06 vertical | bd | 58 | 53 | 36 | 36 | 1 / 12 | ✅ |
| EFI07 | mixto | 34 | 38 | 17 | 11 | 1 / 5 | ❌ |
| EFI08 | json | 32 | 33 | 10 | 16 | 2 / 18 | ✅ |
| EFI09 | json | 42 | 34 | 19 | 29 | 7 / 4 | ❌ |
| EFI10 | mixto | 34 | 34 | 26 | 29 | 4 / 7 | ✅ |
| EFI11 | mixto | 35 | 34 | 28 | 30 | 0 / 9 | ✅ |
| EFI12 | mixto | 34 | 34 | 22 | 30 | 1 / 6 | ❌ |
| EFI13 | mixto | 33 | 33 | 27 | 30 | 4 / 12 | ✅ |
| GEE01 | - | 33 | 33 | 24 | 30 | 0 / 10 | ✅ |
| GEE03 | - | 31 | 33 | 22 | 30 | 1 / 4 | ❌ |
| GEE04 | - | 32 | 33 | 24 | 29 | 1 / 10 | ✅ |
| GEO01 | - | 34 | 34 | 17 | 28 | 2 / 7 | ❌ |
| GEO02 | - | 32 | 30 | 10 | 30 | 3 / 1 | ❌ |
| GEO03 | - | 32 | 32 | 17 | 31 | 1 / 6 | ❌ |
| GEO04 | - | 32 | 34 | 7 | 31 | 2 / 21 | ❌ |
| PDA01 | - | 30 | 33 | 20 | 31 | 6 / 2 | ❌ |
| PDA02 | - | 32 | 27 | 13 | 9 | 2 / 1 | ✅ |
| PDE01 | - | 33 | 33 | 10 | 23 | 1 / 5 | ❌ |
| PDE02 | - | 32 | 32 | 8 | 30 | 1 / 4 | ❌ |
| RANKING | - | 58 | 39 | 29 | 12 | 42 / 12 | ✅ |
| REP01 | mixto | 58 | 49 | 32 | 27 | 0 / 1 | ✅ |
| SFN01 | bd | 42 | 32 | 29 | 23 | 2 / 0 | ✅ |
| SFN02 | bd | 37 | 38 | 25 | 18 | 5 / 13 | ✅ |
| SFN03 | bd | 33 | 38 | 14 | 24 | 1 / 5 | ❌ |
| SFN04 | mixto | 31 | 32 | 25 | 27 | 1 / 7 | ✅ |
| SFN05 | json | 31 | 57 | 27 | 17 | 1 / 19 | ❌ |
| SFN06 horizontal | bd | 77 | 50 | 62 | 39 | 5 / 3 | ✅ |
| SFN06 saldo | bd | 89 | 70 | 67 | 47 | 24 / 7 | ✅ |
| SFN06 vertical | bd | 60 | 47 | 45 | 58 | 2 / 7 | ❌ |
| SISTEMA | - | 57 | 85 | 12 | 26 | 23 / 23 | ❌ |
| TEA01 | - | 32 | 36 | 15 | 18 | 3 / 1 | ❌ |
| TEA02 | - | 33 | 35 | 30 | 13 | 1 / 16 | ✅ |
| TPE01 | json | 34 | 34 | 30 | 29 | 0 / 1 | ✅ |
| TPE02 | json | 33 | 34 | 29 | 17 | 1 / 14 | ✅ |
