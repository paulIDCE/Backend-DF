# Etapa 1b — Precálculo en la BD

2026‑11‑16. Compara la API solo JSON con la ruta con BD que lee el precálculo (`Datos:Sql:Precalculo:Habilitado=true`, `Calcular=false`). Mismo binario Release, mismo equipo y 904 peticiones por vuelta. Método en [README](README.md).

## Resultado

| Corrida | Frío, por entidad | Frío, todo | Caliente, todo |
|---|---:|---:|---:|
| Solo JSON, corrida A (mañana) | 22,0 s | 26,6 s | 23,2 s |
| Solo JSON, corrida B (mañana) | 29,3 s | 35,5 s | 22,8 s |
| Solo JSON, corrida C (tarde) | 28,2 s | 33,5 s | 19,9 s |
| Solo JSON, corrida D (tarde, la referencia de las tablas) | 29,0 s | 35,7 s | 22,7 s |
| BD, primera versión del precálculo | 45,6 s | 51,7 s | 20,5 s |
| BD, + vistas de una vez y JSON en paralelo | 34,3 s | 39,9 s | 18,6 s |
| BD, + series comprimidas | 35,1 s | 40,1 s | 19,3 s |
| **BD, + entidad de una vez (estado final)** | **24,8 s** | **31,2 s** | **21,6 s** |

- **Con BD es más rápida que con solo JSON, en frío y en caliente:** 0,88 veces en frío (31,2 s frente a 35,7 s) y 0,95 en caliente (21,6 s frente a 22,7 s), contra la corrida D tomada a continuación.
  - De las cuatro corridas de solo JSON del día, solo la A de la mañana fue más rápida en frío por entidad (22,0 s).
  - En la etapa 1a el frío con BD era 123,9 s.
- **EFI06 saldo, el cuadro más pesado:** 123 ms de media en la primera petición, frente a 277–303 ms del JSON.
- **El ruido en frío es grande:** las cuatro corridas de solo JSON van de 22,0 a 29,3 s por entidad.

## Qué cambió

1. **Precálculo** (`db/fase4/`): los 19 cuadros con fórmula se calculan una vez por carga y se guardan en `dbo.CuadroValor`. Las peticiones solo leen. Valores comprobados contra el cálculo en vivo (`03_pruebas_precalculo.sql` y la prueba .NET `Fase 4`, también después de comprimir).
2. **Series comprimidas** (`COMPRESS`, con el cero escrito `0`). La tabla del servidor bajó de 305 MB a 96 MB y una entidad completa, de 2,4 MB a 0,4 MB.
3. **Cuadros con varias vistas se leen completos en la primera petición** (EFI06, EFI07, CAR01); las otras vistas quedan en memoria.
4. **En los cuadros mixtos, el JSON y la BD se leen en paralelo.**
5. **Toda la entidad en una lectura.**
   - La primera petición de una entidad trae los 11 cuadros de entidad con fórmula en un solo viaje a la BD: un `EXEC api.ObtenerValoresPrecalculados` por cuadro, en el mismo lote. No cambia nada en la BD.
   - Las series quedan sin leer (comprimidas) en una caché de 40 entidades, el mismo tamaño que la del JSON (`MaxEntidadesEnCache`). Cada cuadro descomprime solo las suyas cuando se pide.
   - REP01 queda fuera: sale de la carga masiva de reportes.
   - La prueba `Fase 4` contra el servidor comprueba que esa lectura trae exactamente las mismas series que la de cada cuadro.
6. **El archivo JSON de la entidad se carga en segundo plano** en su primera petición, si le quedan cuadros mixtos. Una vez por entidad.
   - **Por qué:** así lo paga la primera petición, a la vez que la lectura de la BD, como en la ruta JSON, y no el primer cuadro mixto (EFI03 pasó de 10,0 s en total a 0,9 s).
   - **Efecto lateral:** una entidad de la que solo se mira un cuadro sin JSON (EFI01, EFI02 o EFI06) también carga su archivo de `entidades/`, como haría la ruta JSON con su primer cuadro.

## Por cuadro

**El veredicto por p95 en frío está en el piso del ruido.**
- Los cuadros que no están en el catálogo de la BD (GEE, GEO, PDA, PDE, TEA) siguen el mismo código en las dos instancias y aun así 6 de 13 salen ❌.
- Entre los cuadros con BD o mixtos salen ❌ 11 de 23: casi la misma proporción.

**Con la media** (30 entidades o 10 sectores, frente a la más lenta de las corridas C y D), los cuadros con BD o mixtos que quedan más lentos son:

| Cuadro | Frío | Caliente |
|---|---:|---:|
| EFI02 | +5 ms | +6 ms |
| EFI03 | +13 ms | — |
| EFI06 vertical | +4 ms | — |
| EFI07 | +7 ms | +2 ms |
| SFN03, SFN04 | +5 ms y +4 ms | — |
| SFN06 horizontal | +12 ms | — |
| SFN06 vertical | +20 ms | +5 ms |

- Con la misma cuenta, 6 de los 21 cuadros cuyos valores salen del JSON en las dos instancias también quedan 3–5 ms más lentos. Por encima de eso solo están EFI03, EFI07 y SFN06.
- **SFN06 no va a la BD:** los sectores están precargados en memoria, así que su diferencia tiene que estar en armar las filas (962 por vista). No está investigado.

## Dónde estaba la diferencia antes de leer la entidad de una vez

Con las series comprimidas, el frío por entidad todavía era 1,25 veces el JSON (35,1 s frente a 28,2 s). Sondeos sobre entidades que la medición no usa:

| Petición | Solo JSON | BD |
|---|---:|---:|
| La primera que necesita el archivo JSON de la entidad | 90–580 ms | 150–310 ms |
| Cada cuadro siguiente con BD (EFI01, EFI02, EFI04, EFI05…) | 6–35 ms | 16–65 ms, con picos de 100–140 |

1. **El archivo JSON de la entidad costaba lo mismo en las dos rutas, pero lo pagaba otro cuadro:** en solo JSON, EFI01; con BD, EFI03, el primer cuadro mixto.
2. **Lo que de verdad sumaba era un viaje a la BD por cuadro.**
   - Leer en el servidor es rápido: EFI03 10 ms, EFI01 11 ms y EFI06 con sus tres vistas 92 ms, incluida la descompresión.
   - En la API, cada cuadro con BD tardaba de 10 a 35 ms más que servido de memoria. Con unos 12 cuadros por entidad y 30 entidades eran unos 7 s.
   - Los cambios 5 y 6 resuelven las dos cosas.

## Cómo leer la tabla por cuadro

- **Referencia:** la corrida D de solo JSON, tomada justo después de la de BD. El ruido es la diferencia con la corrida C.
- **`SISTEMA` es una sola petición** (`/sistema/series`): es una muestra, no un p95.
- **Las tablas de las corridas intermedias** se regeneran con `comparar` a partir de sus CSV.

## Comparación con la corrida D de solo JSON

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 %, +2 ms o el ruido medido del cuadro (diferencia entre dos corridas de solo JSON), el mayor.

**22 de 46 pasan.** No pasan: CAR02, CAR03, CAR04, EFI02, EFI03, EFI05, EFI06 horizontal, EFI06 vertical, EFI07, EFI08, EFI12, GEE01, GEO01, GEO02, GEO03, PDA02, PDE02, SFN01, SFN03, SFN05, SFN06 horizontal, SFN06 vertical, SISTEMA, TPE02.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON | Solo JSON, 2.ª corrida (s) |
|---|---|---:|---:|---:|---:|
| entidad | frio | 29.0 | 24.8 | 0.86 | 28.2 |
| entidad | caliente | 17.4 | 16.0 | 0.92 | 15.0 |
| sector y otros | frio | 6.6 | 6.4 | 0.96 | 5.3 |
| sector y otros | caliente | 5.4 | 5.5 | 1.03 | 4.9 |
| todo | frio | 35.7 | 31.2 | 0.88 | 33.5 |
| todo | caliente | 22.7 | 21.6 | 0.95 | 19.9 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | Ruido frío / caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---:|---|
| CAR01 | mixto | 71 | 54 | 21 | 14 | 0 / 1 | ✅ |
| CAR02 | json | 33 | 59 | 11 | 19 | 1 / 1 | ❌ |
| CAR03 | json | 39 | 47 | 10 | 13 | 7 / 11 | ❌ |
| CAR04 | json | 39 | 45 | 22 | 22 | 5 / 2 | ❌ |
| CAR05 | mixto | 31 | 26 | 15 | 14 | 2 / 13 | ✅ |
| EFI01 | bd | 449 | 336 | 22 | 23 | 125 / 1 | ✅ |
| EFI02 | bd | 38 | 45 | 17 | 29 | 2 / 1 | ❌ |
| EFI03 | mixto | 31 | 47 | 26 | 22 | 2 / 8 | ❌ |
| EFI04 | mixto | 35 | 28 | 20 | 17 | 8 / 7 | ✅ |
| EFI05 | mixto | 29 | 33 | 19 | 14 | 3 / 6 | ❌ |
| EFI06 horizontal | bd | 71 | 79 | 45 | 36 | 6 / 4 | ❌ |
| EFI06 saldo | bd | 327 | 297 | 49 | 40 | 45 / 10 | ✅ |
| EFI06 vertical | bd | 59 | 72 | 48 | 32 | 4 / 18 | ❌ |
| EFI07 | mixto | 33 | 60 | 13 | 18 | 0 / 2 | ❌ |
| EFI08 | json | 34 | 39 | 29 | 19 | 2 / 1 | ❌ |
| EFI09 | json | 35 | 33 | 15 | 16 | 2 / 2 | ✅ |
| EFI10 | mixto | 38 | 30 | 19 | 15 | 4 / 1 | ✅ |
| EFI11 | mixto | 35 | 31 | 19 | 18 | 1 / 8 | ✅ |
| EFI12 | mixto | 34 | 40 | 28 | 16 | 2 / 15 | ❌ |
| EFI13 | mixto | 36 | 35 | 15 | 17 | 4 / 8 | ✅ |
| GEE01 | - | 34 | 38 | 14 | 15 | 1 / 3 | ❌ |
| GEE03 | - | 33 | 28 | 26 | 20 | 0 / 14 | ✅ |
| GEE04 | - | 33 | 33 | 13 | 15 | 3 / 4 | ✅ |
| GEO01 | - | 32 | 28 | 10 | 18 | 0 / 0 | ❌ |
| GEO02 | - | 35 | 35 | 11 | 27 | 3 / 4 | ❌ |
| GEO03 | - | 32 | 37 | 11 | 15 | 1 / 5 | ❌ |
| GEO04 | - | 34 | 31 | 29 | 16 | 0 / 8 | ✅ |
| PDA01 | - | 36 | 33 | 18 | 15 | 5 / 9 | ✅ |
| PDA02 | - | 34 | 32 | 12 | 26 | 5 / 2 | ❌ |
| PDE01 | - | 32 | 33 | 15 | 16 | 0 / 7 | ✅ |
| PDE02 | - | 31 | 36 | 13 | 14 | 2 / 1 | ❌ |
| RANKING | - | 100 | 75 | 17 | 26 | 27 / 12 | ✅ |
| REP01 | mixto | 58 | 59 | 33 | 27 | 3 / 5 | ✅ |
| SFN01 | bd | 43 | 51 | 28 | 25 | 4 / 6 | ❌ |
| SFN02 | bd | 43 | 43 | 38 | 23 | 19 / 20 | ✅ |
| SFN03 | mixto | 32 | 49 | 19 | 15 | 3 / 5 | ❌ |
| SFN04 | mixto | 32 | 37 | 19 | 12 | 9 / 9 | ✅ |
| SFN05 | json | 32 | 31 | 8 | 21 | 1 / 11 | ❌ |
| SFN06 horizontal | bd | 72 | 110 | 65 | 60 | 3 / 10 | ❌ |
| SFN06 saldo | bd | 113 | 77 | 60 | 56 | 48 / 7 | ✅ |
| SFN06 vertical | bd | 62 | 109 | 52 | 52 | 2 / 7 | ❌ |
| SISTEMA | - | 80 | 98 | 35 | 40 | 44 / 4 | ❌ |
| TEA01 | - | 35 | 41 | 16 | 19 | 9 / 8 | ✅ |
| TEA02 | - | 34 | 35 | 14 | 12 | 1 / 10 | ✅ |
| TPE01 | json | 35 | 39 | 29 | 13 | 5 / 17 | ✅ |
| TPE02 | json | 32 | 37 | 15 | 15 | 0 / 2 | ❌ |
