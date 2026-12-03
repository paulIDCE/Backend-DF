# Etapa 2b — Saldos de depósitos de CAR04 y EFI10 en la BD

2026‑11‑17. Compara la API solo JSON con la ruta con BD después de pasar a fórmula los saldos de depósitos y sus tasas (`db/fase3/10_depositos.sql`) y recalcular el precálculo. Mismo binario Release que las etapas 1b y 2a, mismo equipo y 904 peticiones por vuelta. Método en [README](README.md).

## Qué cambió

- **40 filas pasan de `JSON` a fórmula:** los 14 saldos de depósitos de CAR04 y sus 14 tasas anuales, más 12 filas de EFI10 (`SB011` = 2101 + 2102 + 2103 y las tasas de los saldos). Detalle en [`db/fase3/depositos_reporte.md`](../../db/fase3/depositos_reporte.md).
  - En el servidor, `06_pruebas_tiempo.sql` dio 21 de 21.
  - **Sectores con cooperativas:** CAR04 queda igual que SFN01 (convención C3).
- **Siguen en JSON** los flujos de operaciones pasivas (MOP, NUM y USD) y sus tasas, 42 filas por cuadro. CAR04 y EFI10 quedan mixtos, y `/api/meta` cuenta 12 cuadros mixtos (antes 11).
- **Recálculo automático:** la API armó la carga 3 en 32 s.
  - Calculó CAR04 por primera vez (280 series, 1,3 s) y recalculó EFI10 (6 412 series, 8 s); copió los otros 18.
  - `db/fase4/03_pruebas_precalculo.sql` en el servidor: 615 038 valores comparados contra el cálculo en vivo, 0 distintos (el resto solo por redondeo de punto flotante, como mucho 2,9 × 10⁻¹¹).

## Resultado

| Peticiones | Solo JSON | BD | BD / JSON |
|---|---:|---:|---:|
| Frío, por entidad | 22,6 s | 17,5 s | 0,78 |
| Frío, todo | 27,3 s | 21,8 s | 0,80 |
| Caliente, todo | 15,1 s | 16,1 s | 1,07 |

- **En frío, la BD es más rápida.**
- **En caliente, empate dentro del ruido:** esta corrida de solo JSON fue la más rápida de todas (15,1 s; las anteriores, 19,9–23,2 s).
- **CAR04 pasa holgado:** p95 en frío 25 frente a 45 ms; p50 en caliente 7 frente a 11 ms. Ahora sale del precálculo de sector, que está en memoria.
- **EFI10 sale ❌ en caliente (29 frente a 12 ms), pero es ruido** (ver abajo).

## Ruido bimodal en caliente

Las peticiones en caliente tardan unos 10 ms o unos 30 ms: hay un modo lento de unos +20 ms que aparece al azar, en las dos instancias y en cualquier cuadro.
- **Lo que mide la tabla:** con 30 peticiones, el p50 de un cuadro depende de en qué modo cae la mayoría.
- **Cómo se comprobó**, con 100 peticiones repetidas en caliente (5 entidades × 20) en cada instancia, por separado:

  | Cuadro | BD p50 | Solo JSON p50 | Peticiones lentas (BD / JSON) |
  |---|---:|---:|---:|
  | EFI10 | 10,8 ms | 14,2 ms | 31 % / 28 % |
  | EFI09 (mismo código en las dos) | 26,1 ms | 9,4 ms | 63 % / 24 % |
  | EFI02 | 19,0 ms | 15,0 ms | 49 % / 24 % |
  | EFI11 | 8,0 ms | 28,2 ms | 17 % / 68 % |

- **EFI10 con BD está a la par o por debajo del JSON.** EFI09, que hace lo mismo en las dos instancias, muestra la misma clase de diferencia al revés. El modo lento no depende del tamaño de la respuesta: las de EFI10 con BD pesan menos (8–11 KB frente a 11–15 KB).
- **Consecuencia para la puerta:** el veredicto en caliente de un cuadro suelto no es concluyente. El total de la vuelta y las repeticiones sí lo son.

## Comparación con la corrida de solo JSON

Referencia: la corrida de solo JSON tomada a continuación de la de BD. El ruido es la diferencia con la corrida de solo JSON de la etapa 2a.

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 %, +2 ms o el ruido medido del cuadro (diferencia entre dos corridas de solo JSON), el mayor.

**31 de 46 pasan.** No pasan: CAR01, EFI03, EFI07, EFI08, EFI09, EFI10, EFI11, GEO04, REP01, SFN05, SFN06 vertical, SISTEMA, TEA01, TEA02, TPE01.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON | Solo JSON, 2.ª corrida (s) |
|---|---|---:|---:|---:|---:|
| entidad | frio | 22.6 | 17.5 | 0.78 | 23.3 |
| entidad | caliente | 10.7 | 12.2 | 1.14 | 16.1 |
| sector y otros | frio | 4.7 | 4.3 | 0.90 | 5.5 |
| sector y otros | caliente | 4.4 | 3.9 | 0.89 | 5.4 |
| todo | frio | 27.3 | 21.8 | 0.80 | 28.9 |
| todo | caliente | 15.1 | 16.1 | 1.07 | 21.5 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | Ruido frío / caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---:|---|
| CAR01 | mixto | 35 | 63 | 12 | 17 | 2 / 8 | ❌ |
| CAR02 | json | 34 | 39 | 12 | 14 | 8 / 10 | ✅ |
| CAR03 | json | 36 | 43 | 9 | 11 | 20 / 13 | ✅ |
| CAR04 | mixto | 45 | 25 | 11 | 7 | 15 / 16 | ✅ |
| CAR05 | mixto | 28 | 11 | 11 | 9 | 4 / 2 | ✅ |
| EFI01 | bd | 368 | 236 | 10 | 11 | 95 / 16 | ✅ |
| EFI02 | bd | 33 | 36 | 9 | 8 | 1 / 15 | ✅ |
| EFI03 | bd | 34 | 49 | 8 | 8 | 0 / 18 | ❌ |
| EFI04 | mixto | 33 | 30 | 10 | 6 | 2 / 17 | ✅ |
| EFI05 | mixto | 16 | 25 | 18 | 9 | 17 / 5 | ✅ |
| EFI06 horizontal | bd | 51 | 46 | 37 | 21 | 2 / 4 | ✅ |
| EFI06 saldo | bd | 317 | 179 | 42 | 24 | 114 / 2 | ✅ |
| EFI06 vertical | bd | 35 | 51 | 25 | 23 | 23 / 12 | ✅ |
| EFI07 | mixto | 31 | 40 | 7 | 25 | 3 / 10 | ❌ |
| EFI08 | json | 31 | 30 | 6 | 26 | 1 / 4 | ❌ |
| EFI09 | json | 30 | 30 | 10 | 28 | 12 / 9 | ❌ |
| EFI10 | mixto | 33 | 36 | 12 | 29 | 2 / 14 | ❌ |
| EFI11 | mixto | 29 | 33 | 14 | 28 | 6 / 14 | ❌ |
| EFI12 | mixto | 22 | 33 | 8 | 9 | 11 / 14 | ✅ |
| EFI13 | mixto | 29 | 25 | 7 | 7 | 4 / 20 | ✅ |
| GEE01 | - | 27 | 26 | 6 | 7 | 6 / 18 | ✅ |
| GEE03 | - | 32 | 27 | 7 | 6 | 0 / 15 | ✅ |
| GEE04 | - | 22 | 25 | 5 | 8 | 10 / 19 | ✅ |
| GEO01 | - | 30 | 22 | 5 | 8 | 4 / 12 | ✅ |
| GEO02 | - | 29 | 25 | 6 | 6 | 4 / 4 | ✅ |
| GEO03 | - | 33 | 33 | 7 | 9 | 2 / 10 | ✅ |
| GEO04 | - | 23 | 26 | 7 | 18 | 9 / 0 | ❌ |
| PDA01 | - | 28 | 29 | 9 | 5 | 2 / 10 | ✅ |
| PDA02 | - | 31 | 31 | 16 | 6 | 1 / 3 | ✅ |
| PDE01 | - | 33 | 31 | 8 | 6 | 0 / 2 | ✅ |
| PDE02 | - | 31 | 28 | 7 | 9 | 1 / 2 | ✅ |
| RANKING | - | 57 | 57 | 12 | 12 | 0 / 17 | ✅ |
| REP01 | mixto | 47 | 52 | 26 | 36 | 11 / 5 | ❌ |
| SFN01 | bd | 37 | 35 | 39 | 11 | 4 / 10 | ✅ |
| SFN02 | bd | 40 | 25 | 18 | 8 | 3 / 7 | ✅ |
| SFN03 | bd | 40 | 14 | 28 | 11 | 6 / 14 | ✅ |
| SFN04 | mixto | 30 | 21 | 27 | 8 | 1 / 2 | ✅ |
| SFN05 | json | 31 | 46 | 30 | 12 | 0 / 2 | ❌ |
| SFN06 horizontal | bd | 63 | 55 | 52 | 30 | 13 / 10 | ✅ |
| SFN06 saldo | bd | 85 | 49 | 65 | 57 | 4 / 2 | ✅ |
| SFN06 vertical | bd | 41 | 73 | 32 | 60 | 19 / 14 | ❌ |
| SISTEMA | - | 49 | 82 | 31 | 50 | 8 / 18 | ❌ |
| TEA01 | - | 23 | 42 | 9 | 30 | 9 / 6 | ❌ |
| TEA02 | - | 24 | 33 | 8 | 29 | 9 / 22 | ❌ |
| TPE01 | json | 33 | 40 | 6 | 13 | 1 / 24 | ❌ |
| TPE02 | json | 33 | 32 | 7 | 19 | 1 / 22 | ✅ |
