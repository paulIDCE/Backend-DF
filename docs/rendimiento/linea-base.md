# Línea base: solo JSON frente a la ruta con BD actual

2026‑11‑12, antes de cualquier cambio (etapa 0). Método en [README](README.md); resultado de la etapa siguiente en [etapa-1a.md](etapa-1a.md).

- **En caliente, la ruta con BD era 5,5 veces más lenta.** Causa: la caché de cuadros calculados tenía 200 entradas y recorrer 30 entidades necesita unas 700, así que cada vuelta recalculaba todo.
- **En frío, 3,9 veces más lenta:** cada primer acceso calcula en el SP y además lee el JSON.
- **Detalle por cuadro:** en caliente, las diferencias de un cuadro suelto por debajo de unos 15 ms son ruido (ver [etapa-1a.md](etapa-1a.md)).

---

Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en p50 en caliente, con margen de ruido de +10 % o +2 ms.

**4 de 46 pasan.** No pasan: CAR01, CAR02, CAR03, CAR04, CAR05, EFI01, EFI02, EFI03, EFI04, EFI05, EFI06 horizontal, EFI06 saldo, EFI06 vertical, EFI07, EFI08, EFI09, EFI10, EFI11, EFI12, EFI13, GEE01, GEE04, GEO01, GEO02, GEO03, PDA01, PDE01, PDE02, RANKING, SFN01, SFN02, SFN03, SFN04, SFN05, SFN06 horizontal, SFN06 saldo, SFN06 vertical, SISTEMA, TEA01, TEA02, TPE01, TPE02.

### Tiempo total de cada vuelta

| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON |
|---|---|---:|---:|---:|
| entidad | frio | 34.0 | 117.1 | 3.45 |
| entidad | caliente | 16.3 | 84.9 | 5.20 |
| sector y otros | frio | 5.7 | 39.3 | 6.89 |
| sector y otros | caliente | 5.9 | 36.4 | 6.21 |
| todo | frio | 39.7 | 156.4 | 3.94 |
| todo | caliente | 22.2 | 121.4 | 5.47 |

### Por cuadro

| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | ¿Pasa? |
|---|---|---:|---:|---:|---:|---|
| CAR01 | mixto | 71 | 223 | 17 | 130 | ❌ |
| CAR02 | json | 34 | 88 | 15 | 84 | ❌ |
| CAR03 | json | 33 | 126 | 11 | 64 | ❌ |
| CAR04 | json | 40 | 94 | 19 | 33 | ❌ |
| CAR05 | mixto | 35 | 167 | 13 | 17 | ❌ |
| EFI01 | bd | 568 | 954 | 17 | 125 | ❌ |
| EFI02 | bd | 42 | 235 | 16 | 93 | ❌ |
| EFI03 | mixto | 34 | 166 | 16 | 116 | ❌ |
| EFI04 | mixto | 38 | 81 | 15 | 53 | ❌ |
| EFI05 | mixto | 36 | 69 | 11 | 45 | ❌ |
| EFI06 horizontal | bd | 71 | 915 | 48 | 604 | ❌ |
| EFI06 saldo | bd | 393 | 1 603 | 37 | 527 | ❌ |
| EFI06 vertical | bd | 92 | 743 | 39 | 570 | ❌ |
| EFI07 | mixto | 39 | 149 | 14 | 57 | ❌ |
| EFI08 | json | 44 | 76 | 17 | 57 | ❌ |
| EFI09 | json | 40 | 84 | 15 | 41 | ❌ |
| EFI10 | mixto | 50 | 63 | 21 | 39 | ❌ |
| EFI11 | mixto | 35 | 79 | 18 | 36 | ❌ |
| EFI12 | mixto | 38 | 95 | 15 | 58 | ❌ |
| EFI13 | mixto | 48 | 88 | 20 | 48 | ❌ |
| GEE01 | - | 39 | 38 | 19 | 30 | ❌ |
| GEE03 | - | 36 | 35 | 16 | 17 | ✅ |
| GEE04 | - | 31 | 36 | 19 | 22 | ❌ |
| GEO01 | - | 25 | 38 | 15 | 12 | ❌ |
| GEO02 | - | 10 | 41 | 15 | 8 | ❌ |
| GEO03 | - | 18 | 34 | 14 | 13 | ❌ |
| GEO04 | - | 32 | 34 | 14 | 12 | ✅ |
| PDA01 | - | 24 | 34 | 19 | 9 | ❌ |
| PDA02 | - | 31 | 24 | 19 | 17 | ✅ |
| PDE01 | - | 33 | 39 | 16 | 29 | ❌ |
| PDE02 | - | 34 | 38 | 15 | 27 | ❌ |
| RANKING | - | 102 | 84 | 15 | 31 | ❌ |
| REP01 | mixto | 56 | 58 | 38 | 41 | ✅ |
| SFN01 | bd | 40 | 389 | 27 | 168 | ❌ |
| SFN02 | bd | 38 | 222 | 18 | 138 | ❌ |
| SFN03 | mixto | 40 | 246 | 25 | 178 | ❌ |
| SFN04 | mixto | 32 | 161 | 25 | 140 | ❌ |
| SFN05 | json | 36 | 123 | 17 | 86 | ❌ |
| SFN06 horizontal | bd | 84 | 1 187 | 69 | 869 | ❌ |
| SFN06 saldo | bd | 103 | 764 | 69 | 589 | ❌ |
| SFN06 vertical | bd | 68 | 812 | 56 | 596 | ❌ |
| SISTEMA | - | 62 | 1 611 | 16 | 1 429 | ❌ |
| TEA01 | - | 28 | 115 | 17 | 56 | ❌ |
| TEA02 | - | 28 | 70 | 15 | 44 | ❌ |
| TPE01 | json | 29 | 162 | 25 | 66 | ❌ |
| TPE02 | json | 45 | 75 | 16 | 47 | ❌ |
