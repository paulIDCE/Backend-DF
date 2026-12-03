# Fase 3 · paso 2a — anualizados validados con los saldos de la BD

Generado por `tools/catalogo/generar_formulas_fase3_paso2a.py`. Meses reales 2024-01 → 2026-08 (`api.vVentana`); las proyecciones del JSON no se comparan.

**Por qué un paso aparte:** en el paso 2 estas filas quedaron en JSON porque su cuenta no aparece en los balances del JSON, que eran la base de comparación. Aquí la base son los saldos de la BD, leídos con los mismos procedimientos que usa la API, y la fórmula es la misma de los anualizados ya cargados: `saldo × 12 / mes`, en millones.

**Tolerancia:** el redondeo del valor publicado (2 o 4 decimales). Los saldos de la BD son exactos.

**Unidades:** 229 entidades del mapa del backend y los 10 sectores de `dbo.SectorCalculo`. Se informan aparte, sin rechazar la fila, OYS (anomalía conocida del JSON) y los segmentos 1–3 de cooperativas (la BD los arma con `Ifi.Segmento`, convención C3).

**Resultado:** 51 de 51 filas aceptadas.

| Cuadro | Código | Fórmula | Comparación | Aparte | Resultado |
|---|---|---|---|---|---|
| EFI03 | `@4204A` | ANUALIZADO(4204) | 7,243 valores en 228 entidades (0 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@4301A` | ANUALIZADO(4301) | 7,243 valores en 228 entidades (303 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@4407A` | ANUALIZADO(4407) | 7,243 valores en 228 entidades (1 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@4602A` | ANUALIZADO(4602) | 7,243 valores en 228 entidades (195 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5201A` | ANUALIZADO(5201) | 7,243 valores en 228 entidades (46 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5202A` | ANUALIZADO(5202) | 7,243 valores en 228 entidades (48 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5301A` | ANUALIZADO(5301) | 7,243 valores en 228 entidades (463 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5305A` | ANUALIZADO(5305) | 7,243 valores en 228 entidades (33 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5404A` | ANUALIZADO(5404) | 7,243 valores en 228 entidades (128 ≠ 0) | OYS: 3+ diferencias, p. ej. COAC___ORDEN_Y_SEGURIDAD__OYS_ 2025-11: publicado -0.0138, BD 0 | ✅ |
| EFI03 | `@5406A` | ANUALIZADO(5406) | 7,243 valores en 228 entidades (735 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5407A` | ANUALIZADO(5407) | 7,243 valores en 228 entidades (620 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@5502A` | ANUALIZADO(5502) | 7,243 valores en 228 entidades (122 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@520105A` | ANUALIZADO(520105) | 7,243 valores en 228 entidades (41 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@520110A` | ANUALIZADO(520110) | 7,243 valores en 228 entidades (32 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@520115A` | ANUALIZADO(520115) | 7,243 valores en 228 entidades (0 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@520120A` | ANUALIZADO(520120) | 7,243 valores en 228 entidades (32 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| EFI03 | `@520125A` | ANUALIZADO(520125) | 7,243 valores en 228 entidades (0 ≠ 0) | OYS: 31 valores, sin diferencias | ✅ |
| REP01 | `@4204A` | ANUALIZADO(4204) | 7,016 valores en 228 entidades (0 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@4301A` | ANUALIZADO(4301) | 7,016 valores en 228 entidades (293 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@4407A` | ANUALIZADO(4407) | 7,016 valores en 228 entidades (1 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@4602A` | ANUALIZADO(4602) | 7,016 valores en 228 entidades (184 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5201A` | ANUALIZADO(5201) | 7,016 valores en 228 entidades (44 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5202A` | ANUALIZADO(5202) | 7,016 valores en 228 entidades (47 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5301A` | ANUALIZADO(5301) | 7,016 valores en 228 entidades (447 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5305A` | ANUALIZADO(5305) | 7,016 valores en 228 entidades (32 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5404A` | ANUALIZADO(5404) | 7,016 valores en 228 entidades (124 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5406A` | ANUALIZADO(5406) | 7,016 valores en 228 entidades (712 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5407A` | ANUALIZADO(5407) | 7,016 valores en 228 entidades (600 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@5502A` | ANUALIZADO(5502) | 7,016 valores en 228 entidades (119 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@520105A` | ANUALIZADO(520105) | 7,016 valores en 228 entidades (39 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@520110A` | ANUALIZADO(520110) | 7,016 valores en 228 entidades (31 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@520115A` | ANUALIZADO(520115) | 7,016 valores en 228 entidades (0 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@520120A` | ANUALIZADO(520120) | 7,016 valores en 228 entidades (31 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| REP01 | `@520125A` | ANUALIZADO(520125) | 7,016 valores en 228 entidades (0 ≠ 0) | OYS: 30 valores, sin diferencias | ✅ |
| SFN03 | `@4204A` | ANUALIZADO(4204) | 224 valores en 7 sectores (0 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@4301A` | ANUALIZADO(4301) | 224 valores en 7 sectores (160 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@4407A` | ANUALIZADO(4407) | 224 valores en 7 sectores (3 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@4602A` | ANUALIZADO(4602) | 224 valores en 7 sectores (162 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5201A` | ANUALIZADO(5201) | 224 valores en 7 sectores (110 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5202A` | ANUALIZADO(5202) | 224 valores en 7 sectores (96 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5301A` | ANUALIZADO(5301) | 224 valores en 7 sectores (160 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5305A` | ANUALIZADO(5305) | 224 valores en 7 sectores (97 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5404A` | ANUALIZADO(5404) | 224 valores en 7 sectores (128 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5406A` | ANUALIZADO(5406) | 224 valores en 7 sectores (160 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5407A` | ANUALIZADO(5407) | 224 valores en 7 sectores (160 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@5502A` | ANUALIZADO(5502) | 224 valores en 7 sectores (100 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@520105A` | ANUALIZADO(520105) | 224 valores en 7 sectores (95 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@520110A` | ANUALIZADO(520110) | 224 valores en 7 sectores (96 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@520115A` | ANUALIZADO(520115) | 224 valores en 7 sectores (0 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@520120A` | ANUALIZADO(520120) | 224 valores en 7 sectores (96 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |
| SFN03 | `@520125A` | ANUALIZADO(520125) | 224 valores en 7 sectores (0 ≠ 0) | C3 (segmentos 1–3): 96 valores, sin diferencias | ✅ |

**Muchas series son casi todo ceros:** son comisiones y cuentas que pocas entidades usan. Un 0 publicado que la BD también da como 0 cuenta como coincidencia; la columna "≠ 0" dice cuántos valores no nulos se compararon.

