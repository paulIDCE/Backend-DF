# Etapa 1a — Atajos en el backend

2026‑11‑12. Compara la API solo JSON (la misma medición de la [línea base](linea-base.md)) con la ruta con BD después de los cambios de la etapa 1a. Mismo binario Release, mismo equipo y 904 peticiones por vuelta. Método en [README](README.md).

## Resultado

| Vuelta | Solo JSON | BD antes (línea base) | BD con la etapa 1a |
|---|---:|---:|---:|
| Caliente | 22,2 s | 121,4 s (5,47×) | **22,4 s (1,01×)** |
| Frío | 39,7 s | 156,4 s (3,94×) | 123,9 s (3,12×) |

- **En caliente, a la par del JSON.** Solo en los cuadros del catálogo: 18,0 s frente a 18,2 s.
- **En frío, todavía 3,1 veces más lenta.** Cada primer acceso calcula en el SP. En p95:

  | Cuadro | Primer acceso |
  |---|---|
  | SFN06 | 0,7–1,3 s |
  | EFI06 | 0,6–0,8 s |
  | EFI03 | 0,7 s |
  | SFN01–SFN04 | 0,17–0,28 s |

  Es lo que resuelve la etapa 1b (precálculo).

## Qué cambió (solo backend: no se tocó la BD ni ningún valor)

1. **Caché de cuadros calculados del tamaño del uso real.**
   - Nueva opción `Datos:MaxCuadrosEnCache`, por defecto 1 500. Antes eran 200 fijos.
   - Recorrer 30 entidades necesita unas 700 entradas, así que la caché se vaciaba en cada vuelta y todo se recalculaba.
   - Era la causa principal de la lentitud en caliente.
2. **El cuadro armado queda en caché.** Antes se volvía a armar en cada petición, unos 8 ms. La ruta de respaldo (SQL caído) nunca se guarda.
3. **Sin SP de valores en cuadros sin filas con fórmula** (`FilasBd = 0`: CAR02, CAR03, EFI08, EFI09, SFN05, TEA01, TEA02, TPE01, TPE02). La plantilla se cachea por variante.
4. **No se lee el JSON en cuadros sin filas pendientes** (EFI01, EFI02, EFI06, SFN01, SFN02, SFN06). Solo se consulta la lista de entidades en memoria, para que "entidad inexistente" y "sin balance" respondan igual que antes.
5. **La revisión de la firma ya no se espera dentro de la petición.** Si venció el plazo, la petición sigue con el contexto vigente y la revisión corre en segundo plano, una sola a la vez y solo cuando hay peticiones.

## Cómo leer la tabla por cuadro

- **En frío es fiable:** las diferencias son de cientos de milisegundos.
- **En caliente, el veredicto de un cuadro suelto no es concluyente.**
  - Con 10 a 30 muestras de 10 a 60 ms, el ruido por cuadro llega a ±15 ms.
  - Los cuadros que no tocan la BD (GEO, GEE, PDA, PDE) siguen el mismo código en las dos instancias y aun así difieren hasta 16 ms (GEO01: 15 frente a 31 ms).
  - El total por vuelta sí es fiable. En esos mismos cuadros de control da 4,0 frente a 4,4 s.
- **Para la etapa 1b:**
  - medir la referencia JSON dos veces y usar la diferencia entre esas corridas como margen de ruido de cada cuadro;
  - hacer más vueltas en caliente.

## Puerta de la etapa

- **Valores:** sin cambios. No se tocaron la BD ni las fórmulas, y las 123 pruebas pasan, incluidas las de integración con el servidor.
- **Tiempo:**
  - Caliente: ✅ en el total.
  - Frío: ❌, queda para la etapa 1b.

---

## Detalle generado por `medir_api.py comparar`

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 % o +2 ms.

**5 de 46 pasan.** No pasan: CAR01, CAR02, CAR03, CAR04, CAR05, EFI01, EFI02, EFI03, EFI04, EFI05, EFI06 horizontal, EFI06 saldo, EFI06 vertical, EFI07, EFI08, EFI09, EFI10, EFI11, EFI12, EFI13, GEE03, GEE04, GEO01, GEO02, GEO03, GEO04, PDA01, PDE01, RANKING, SFN01, SFN02, SFN03, SFN04, SFN06 horizontal, SFN06 saldo, SFN06 vertical, SISTEMA, TEA01, TEA02, TPE01, TPE02.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON |
|---|---|---:|---:|---:|
| entidad | frio | 34.0 | 91.8 | 2.70 |
| entidad | caliente | 16.3 | 16.7 | 1.02 |
| sector y otros | frio | 5.7 | 32.1 | 5.63 |
| sector y otros | caliente | 5.9 | 5.7 | 0.97 |
| todo | frio | 39.7 | 123.9 | 3.12 |
| todo | caliente | 22.2 | 22.4 | 1.01 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---|
| CAR01 | mixto | 71 | 199 | 17 | 18 | ❌ |
| CAR02 | json | 34 | 48 | 15 | 12 | ❌ |
| CAR03 | json | 33 | 53 | 11 | 13 | ❌ |
| CAR04 | json | 40 | 90 | 19 | 11 | ❌ |
| CAR05 | mixto | 35 | 159 | 13 | 20 | ❌ |
| EFI01 | bd | 568 | 254 | 17 | 22 | ❌ |
| EFI02 | bd | 42 | 210 | 16 | 15 | ❌ |
| EFI03 | mixto | 34 | 699 | 16 | 24 | ❌ |
| EFI04 | mixto | 38 | 75 | 15 | 13 | ❌ |
| EFI05 | mixto | 36 | 86 | 11 | 28 | ❌ |
| EFI06 horizontal | bd | 71 | 780 | 48 | 39 | ❌ |
| EFI06 saldo | bd | 393 | 619 | 37 | 39 | ❌ |
| EFI06 vertical | bd | 92 | 685 | 39 | 43 | ❌ |
| EFI07 | mixto | 39 | 109 | 14 | 14 | ❌ |
| EFI08 | json | 44 | 34 | 17 | 20 | ❌ |
| EFI09 | json | 40 | 37 | 15 | 25 | ❌ |
| EFI10 | mixto | 50 | 68 | 21 | 26 | ❌ |
| EFI11 | mixto | 35 | 90 | 18 | 25 | ❌ |
| EFI12 | mixto | 38 | 94 | 15 | 27 | ❌ |
| EFI13 | mixto | 48 | 100 | 20 | 14 | ❌ |
| GEE01 | - | 39 | 36 | 19 | 15 | ✅ |
| GEE03 | - | 36 | 34 | 16 | 21 | ❌ |
| GEE04 | - | 31 | 35 | 19 | 23 | ❌ |
| GEO01 | - | 25 | 32 | 15 | 31 | ❌ |
| GEO02 | - | 10 | 32 | 15 | 31 | ❌ |
| GEO03 | - | 18 | 34 | 14 | 16 | ❌ |
| GEO04 | - | 32 | 32 | 14 | 22 | ❌ |
| PDA01 | - | 24 | 32 | 19 | 11 | ❌ |
| PDA02 | - | 31 | 32 | 19 | 17 | ✅ |
| PDE01 | - | 33 | 33 | 16 | 22 | ❌ |
| PDE02 | - | 34 | 34 | 15 | 12 | ✅ |
| RANKING | - | 102 | 80 | 15 | 27 | ❌ |
| REP01 | mixto | 56 | 56 | 38 | 39 | ✅ |
| SFN01 | bd | 40 | 283 | 27 | 39 | ❌ |
| SFN02 | bd | 38 | 191 | 18 | 28 | ❌ |
| SFN03 | mixto | 40 | 223 | 25 | 29 | ❌ |
| SFN04 | mixto | 32 | 165 | 25 | 20 | ❌ |
| SFN05 | json | 36 | 35 | 17 | 11 | ✅ |
| SFN06 horizontal | bd | 84 | 1 253 | 69 | 41 | ❌ |
| SFN06 saldo | bd | 103 | 662 | 69 | 58 | ❌ |
| SFN06 vertical | bd | 68 | 711 | 56 | 58 | ❌ |
| SISTEMA | - | 62 | 82 | 16 | 51 | ❌ |
| TEA01 | - | 28 | 47 | 17 | 28 | ❌ |
| TEA02 | - | 28 | 33 | 15 | 13 | ❌ |
| TPE01 | json | 29 | 62 | 25 | 29 | ❌ |
| TPE02 | json | 45 | 35 | 16 | 28 | ❌ |
