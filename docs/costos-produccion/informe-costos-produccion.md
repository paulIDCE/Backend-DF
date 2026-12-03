# Costos de producción de DataFinanciera en Azure: recálculo con datos medidos

Fecha: 2026-11-05. Trabajo de solo lectura: no se modificó código, base de datos ni workflows.

## 1. Conclusión

**El costo de SQL depende de las horas que la base está despierta, no de cuántos usuarios concurrentes hay.** La API ya guarda en memoria casi todo lo que consulta. Por eso la CPU en hora pico da entre 0,005 y 0,05 vCore, muy por debajo del piso facturado de 0,67.

| USD/mes | Pesimista | Normal | Optimista |
|---|---|---|---|
| **Hoy, modelo anterior** | ≈ 176 | ≈ 69 | ≈ 30 |
| **Hoy, recalculado** | **161** | **65** | **42** |
| **A 3 años, modelo anterior** | ≈ 372 | ≈ 100 | ≈ 42 |
| **A 3 años, recalculado** | **203** | **69** | **42** |
| Hoy, con las 4 acciones que no dependen del SSO (§10) | 60 | 28 | 24 |

Estos totales no incluyen Supabase, que el modelo anterior no consideraba. Si se mantiene en plan Pro, suma USD 25 en cada celda.

**Qué tan firme es cada parte:**

- **Firme:** precios de Azure y DeepSeek, cantidad de datos, índices, modelo de IA y ausencia de procesos en segundo plano que toquen SQL.
- **Provisional:** la CPU es un proxy de tiempo transcurrido, y los vCores facturados dependen de la memoria real. El benchmark reemplaza ambos valores. La conclusión resiste bastante: la CPU tendría que ser unas 13 veces mayor en el pesimista para superar el piso.
- **Sin dato real:** sesiones, concurrencia y cantidad de informes siguen siendo supuestos. No hay registro de accesos, y n8n solo conserva 8 ejecuciones, todas de un mismo día y casi todas de prueba.

## 2. Lo que cambia respecto al contexto inicial

| Supuesto inicial | Lo encontrado | Efecto |
|---|---|---|
| API con Dapper | ADO.NET con `Microsoft.Data.SqlClient` 6.0.2; Dapper no está en el `.csproj` | Ninguno en costo |
| `B11` casi sin índices | PK clustered `(FechaID, IFIID, CuentaID)`, `IX_B11_IFIID_Cuenta_Fecha` y la vista indexada `api.vSaldoAgregado` | Las consultas ya están optimizadas |
| Crear un índice por `(FechaID, IFIID, CuentaID)` | **Ya existe: es la PK** | Ahorro nulo; el benchmark prueba otro candidato |
| DeepSeek económico a 0,30 / 1,20 | Los informes usan `deepseek-v4-pro` con razonamiento: 0,66 / 1,98 en tarifa valle | Cada informe cuesta 1,5 veces lo previsto en el escenario normal |
| 30k de entrada y 4k de salida por informe | 5,9k de entrada y 8,6k de salida (78 % es razonamiento) | Menos entrada, más salida |
| Varios workflows de informes consultan la BD | Solo `InfMultiTipo0001` toca SQL. `Analizador` y `Asistente` son del módulo RC y `RO2` está inactivo | Su gasto en DeepSeek no es de este producto, aunque comparten credencial |
| Sin caché en el escenario pesimista | La caché de la API existe en todos los escenarios y solo se vacía al cambiar la carga | Los 1,5 vCore pesimistas no tienen sustento en CPU |
| "Semanal" duplica la frecuencia | Pasar de mensual a semanal la multiplica por 4,33 | En §8 se calculan ambos casos |
| Optimista ≈ 30 | Sus propios componentes suman ≈ 38 (SQL 6,5 + App 13 + SWA 9 + DeepSeek 3,4 + n8n 6) | El modelo anterior lo subestimaba |
| 350 instituciones | El catálogo de la API expone 229 entidades; la BD tiene 379 y 327 en el último corte | **Decisión de producto pendiente** (§11) |

**Sobre "a 3 años":** mantuve 1.050 usuarios y proyecté solo los datos, porque no hay supuesto de crecimiento de usuarios. Si el modelo anterior sí lo tenía, esa fila no es comparable.

## 3. Inventario de la API

**Configuración medida:**

- `net8.0` y `Microsoft.Data.SqlClient` 6.0.2.
- `CommandTimeout` de 60 s.
- Sin reintentos explícitos ni parámetros de pool en `appsettings*.json`.
- JWT de Supabase validado con JWKS.
- Sin tabla de auditoría ni registro HTTP.

| Endpoint | Parámetros | Qué ejecuta | ¿Consulta SQL? |
|---|---|---|---|
| `GET /api/catalogos` | — | Datos en memoria | Solo revisión de ventana |
| `GET /api/entidades` | `q`, `tamano`, `rango`, `provincia` | JSON + ventana | Solo revisión de ventana |
| `GET /api/entidades/{id}` | — | Igual | Solo revisión de ventana |
| `GET /api/entidades/{id}/reporte` | `codigos`, `desde`, `hasta` | Índice REP01 en memoria; si no está, `api.ObtenerCuadroEntidad` | **Casi nunca** |
| `GET /api/entidades/series` | `ids`, `codigos`, `desde`, `hasta` | Igual que reporte | Casi nunca |
| `GET /api/rankings` | `cuenta`, `fecha`, `agrupacion`, `entidad` | Índice REP01; una sola carga con `api.ObtenerValoresCuadroEntidades` y `api.ObtenerPlantilla` | Una vez por carga de datos |
| `GET /api/cuadros` | `origen`, `q` | JSON + catálogo | Solo revisión de ventana |
| `GET /api/cuadros/{id}` | `sector`, `entidad`, `analisis`, `credito`, `desde`, `hasta`, `notas` | `api.ObtenerCuadroEntidad` o `api.ObtenerCuadroSector`; los macro salen solo de JSON | **Solo en fallo de caché** |
| `GET /api/sistema/series` | `codigos`, `sectores`, `cuadros`, `desde`, `hasta` | `api.ObtenerCuadroSector` por cuadro y por sector (hasta 10) | Solo en fallo de caché |
| `GET /api/meta` | — | JSON + ventana | Solo revisión de ventana |
| `GET /api/health` | — (anónimo) | Estado en memoria | **Nunca** |

**Cachés** (no se usa `IMemoryCache`, `OutputCache` ni `ResponseCache`):

| Capa | Clave | Capacidad | Vigencia |
|---|---|---|---|
| Frontend (`apiDatos.ts`) | URL + parámetros | Sin límite | 5 min |
| HTTP (`CacheHttpMiddleware`) | ETag según la versión de datos | Navegador | `max-age=3600` |
| `Calculados` | `cuadro\|E{ifi} o S{filtro}\|sub` | 200 (LRU) | Hasta que cambie la firma |
| `Saldos`, `Indicadores` | IFIID | 40 cada una (LRU) | Hasta que cambie la firma |
| `Sectores`, `Plantillas` | Filtro; cuadro + variante | 16 y 32 (LRU) | Hasta que cambie la firma |
| `Reportes` | Todas las entidades | Completa | Hasta que cambie la firma |

**Lo que toca la BD sin un usuario detrás:**

| Proceso | Frecuencia | ¿Despierta SQL? |
|---|---|---|
| `PrecargaHibridaHostedService` | Una vez al arrancar la API | **Sí**: carga masiva de REP01, ≈ 16–23 s |
| `CargaDatosHostedService` | Al arrancar | No: solo lee JSON |
| Health check | Según quien lo consulte | No |
| Temporizadores o `PeriodicTimer` | No existen | — |
| Revisión de ventana (`api.ObtenerVentana`) | Máximo cada 10 min, **solo con peticiones de usuarios** | Solo con uso real |

**El hallazgo que más afecta el costo:** la revisión cada 10 minutos es más corta que la auto-pausa de 15. Mientras haya un usuario activo, la base no se pausa, aunque todo lo que pida ya esté en caché.

## 4. Frontend

Las llamadas salen de leer el código; el recorrido es un supuesto. El flujo "armar el informe semanal" **no existe en el código**: lo más cercano es Kipu, que genera un informe a pedido. Conté este recorrido típico:

| Paso | Llamadas | ¿Va a SQL? |
|---|---|---|
| Entrada a la app | `/health` (1) | No |
| Hub de Análisis | `/entidades`, `/entidades/{id}`, `/meta`, `/health` (4) | No |
| Abrir la revista | `/entidades/{id}/reporte` (1) | No |
| Hoja 36, Resumen | `/rankings` × 3 (3) | No |
| Hoja 2, Evolución | `/sistema/series` (1) | Solo la primera vez por carga |
| Hoja 34, Fuentes y usos | `/cuadros/EFI04` (1) | En fallo de caché |
| Hojas 33 y 12, Auditoría y cartera | `/cuadros/EFI06` (1, se comparte) | En fallo de caché |
| 2 hojas de ranking | `/rankings` × 2 (2) | No |
| 2 hojas macro | `/cuadros/{id}` × 6 (supuse 3 por hoja) | No: son JSON |
| Explorador | `/health` + 2 cuadros (3) | En fallo de caché |
| **Total** | **23 llamadas, 4 con posible SQL** | |
| Kipu (informe) | POST directo a n8n | 2 consultas por informe, sin caché |

- **Polling:** no hay. Los dos `setInterval` son de interfaz (rotación del hub y cronómetro de Kipu).
- **Llamadas repetidas:** `/health` en cada cambio de ruta; no toca SQL, así que no cuesta.
- **Posible mejora:** `/reporte` baja las 776 cuentas (≈ 170 KB comprimidos) y crecerá con la historia. Afecta al tiempo de respuesta, no a la factura.

## 5. Base de datos

- **Servidor:** `WIN-A18RQ9ECQS8`, SQL Server 2022 **Developer Edition**, compatibilidad 160, Query Store activo.
- **Objetos:** coinciden con lo esperado: 15 SPs de negocio (13 en `api`, más `dbo.AplicarOperacionesTiempo` y `dbo.sp_etl_bce`), 4 funciones y 2 vistas.
- **Crecimiento:** ≈ 500 mil filas por corte. El 83 % de los saldos son cero.

| Tabla | Filas | Tamaño |
|---|---|---|
| `B11` | 15.854.668 (32 cortes, 2024-01 a 2026-08) | 589 MB + índices secundarios (sin permiso para medirlos) |
| `B11Temp` | 4.006.959 | 670 MB, **más que la tabla principal** |
| `CuadroFila` / `CuadroFilaTermino` | 25.688 / 37.567 | 10 MB / 3 MB |
| `IndicadorData` | 51.745 | 4 MB |

A 3 años, `B11` llegaría a unos 33,9 M de filas (2,14 veces) y 1,2 GB. Sigue muy lejos del cupo gratuito de 32 GB, así que **el almacenamiento cuesta USD 0**.

**Filas por corte:** 427.428 a 500.964. El dato anómalo es 2025-07, con 279 entidades frente a unas 325 en el resto; conviene revisarlo con quien carga los datos.

**Lo que hacen los SPs:**

| SP | Tablas | Filtro | Agrega el sector | Temporales |
|---|---|---|---|---|
| `ObtenerVentana` (`vVentana`) | B11, vista indexada | Ninguno | Sí, sobre la vista | No |
| `ListarIfi`, `ListarCuentas`, `ListarCuadros`, `ObtenerPlantilla` | Catálogos | Cuadro | No | No |
| `ObtenerSaldosEntidad`, `ObtenerIndicadoresEntidad` | B11, IndicadorData | **IFIID** | No | Variable de tabla |
| `ObtenerSaldosEntidades` | B11 | Lista de IFIID | No | Variable de tabla |
| `ObtenerSaldosAgregado`, `ObtenerValoresCuadroSector` | Vista indexada | Tipo y segmento | Sí | Variable de tabla o `#` |
| `ObtenerValoresCuadroEntidades`, `ObtenerCuadroEntidad` | B11, IndicadorData, catálogo | IFIID | No | `#filas`, `#valores`, `#base` |
| `ObtenerCuadroSector` | Vista indexada, catálogo | Tipo y segmento | Sí | `#` |
| `AplicarOperacionesTiempo` | Solo temporales | — | — | `#meses` |
| `sp_etl_bce` | B11Temp, B11, Ifi, IndicadorData | Corte | No | Variables de tabla y cursor |

**Ningún SP de `api` filtra por `FechaID`**: siempre leen toda la historia. Por eso su costo crece con los datos.

**Tiempos medidos** (transcurridos desde el MCP, en réplicas sin tablas temporales, con la caché del servidor caliente):

| Operación | Tiempo |
|---|---|
| `vVentana` (firma) | 277–498 ms |
| Valores de EFI06, una entidad | 110 ms |
| Valores de SFN06, sector nacional | 383 ms |
| Informe: Pares (1 corte, todo el grupo) | 377 ms |
| Informe: Mercado | 55 ms |
| Informe: Resumen (13 cortes) | 32 ms |
| Carga masiva REP01, 327 entidades (`db/fase3/README.md:93`) | ≈ 23 s |

## 6. n8n

| Workflow | Estado | Disparador | ¿Toca SQL? | Modelo |
|---|---|---|---|---|
| Informes (determinista, multi-tipo) | Activo | Webhook `/informes` | **Sí** | `deepseek-v4-pro` con razonamiento |
| Analizador de Informes (RC) | Activo | Webhook | No | `deepseek-flash` sin razonamiento |
| Asistente de Plantillas (RC) | Activo | Webhook | No | `deepseek-flash` sin razonamiento |
| Agente RO2, Informe Solvencia, AgenteIA | Inactivos | — | — | — |

- **Despertares programados: ninguno.** Los tres workflows activos son webhooks, así que n8n no despierta la base por su cuenta.
- **SQL por informe:** `Pares (común)` más la consulta de cada tipo: Solvencia, Cartera, Rentabilidad, Liquidez, Mercado, Estructura o Resumen. Son consultas con texto directo, no SPs.
- **Nodo sin usar:** `OpenAI gpt-5-mini` está en el workflow, pero no conectado.
- **Credenciales:** `OpenAI account` (`openAiApi`), `DeepSeek account` (`deepSeekApi`), `Microsoft SQL account` (`microsoftSql`).

**Historial:** 8 ejecuciones en 60 días en toda la instancia, todas del 2026-10-23: 4 correctas y 4 con error (15–35 s; no revisé la causa, y ese día se editó el workflow). Solo una llegó por webhook. Con esto no se pueden calcular promedios por día u hora.

**Tokens reales** (`usage` de DeepSeek):

| Ejecución | Tipo | Entrada | Con caché | Salida | Razonamiento | Duración |
|---|---|---|---|---|---|---|
| 192 | `calidad_cartera` | 7.617 | 0 | 9.733 | 7.037 | 82 s |
| 196 | `solvencia` | 7.307 | 0 | 7.251 | 5.024 | 114 s |
| 197 | No leído | 4.243 | 0 | 6.904 | 5.800 | 110 s |
| 198 | No leído | 4.321 | 1.920 | 10.317 | 8.980 | 128 s |
| **Promedio** | | **5.872** | **480** | **8.551** | **6.710** | **109 s** |

Son solo 4 muestras de prueba, y faltan tipos como `resumen_ejecutivo`. El tope configurado es `max_tokens = 32.000`.

## 7. Uso real

**No hay datos, así que sesiones y concurrencia quedan como "Asumido".**

- No hay tabla de auditoría ni de accesos en la BD, y la API no registra peticiones.
- Los logs de IIS no son accesibles desde aquí: acceso denegado, y este equipo no es el servidor.
- Hay dos fuentes por revisar: Query Store (parte A4 del benchmark, actividad por día y hora) y los logs de IIS del servidor (§12). También los logs de Supabase, si el plan los conserva.

## 8. Recálculo

### Parámetros

| Parámetro | Pesimista | Normal | Optimista | Tipo |
|---|---|---|---|---|
| Usuarios | 1.050 | 1.050 | 1.050 | Asumido |
| Sesiones por usuario al mes | 2 | 1,5 | 1 | Asumido |
| Horas de concentración | 20 | 50 | 50 | Asumido |
| Fallos de caché | 100 % | 70 % | 33 % | Asumido |
| Horas de uso, resto del mes | 187 | 50 | 10 | Asumido |
| Informes al mes | 1.050 | 350 | 350 | Asumido |
| Tokens de entrada / salida | 7.617 / 10.317 (máximos) | 5.872 / 8.551 (promedio) | 4.243 / 6.904 (mínimos) | **Medido** |
| Precio del vCore-hora | 0,521758 | 0,521758 | 0,521758 | **Medido** |
| Plan de App Service | B2 (24,82) | B1 (12,41) | B1 (12,41) | Precio **medido**, plan asumido |
| n8n | 20 | 12 | 6 | Asumido |

La lista completa, con la fuente de cada valor, está en [parametros-costos.csv](parametros-costos.csv).

### Paso 1. CPU por sesión

- **Con la caché actual:** 4 SPs × 0,3 s × tasa de fallo = **1,2 / 0,84 / 0,40 s** (a 3 años, × 2,14).
- **Sin ninguna caché (hipotético):** 5 rankings × 16 s + hoja 2 (8 s) + 5 cuadros × 0,3 s = **≈ 89,5 s**.

La caché actual reduce la CPU unas 75 a 220 veces. **Hay que conservarla al migrar a .NET 10.**

### Paso 2. vCores promedio en hora pico

Fórmula: (sesiones/h × CPU por sesión + informes/h × 1 s + 6 revisiones/h × 0,5 s) / 3.600.

| | Sesiones/h | Informes/h | vCores de CPU, hoy | A 3 años | Sin caché (hipotético) |
|---|---|---|---|---|---|
| Pesimista | 105 | 52,5 | **0,050** | 0,108 | 2,62 |
| Normal | 31,5 | 7 | **0,010** | 0,022 | 0,79 |
| Optimista | 21 | 7 | **0,005** | 0,011 | 0,52 |

La CPU nunca alcanza el piso de 0,67. **Lo que puede subir la factura es la memoria**, porque Azure cobra `max(0,67; CPU; memoria usada / 3)`. La fórmula de vCores del encargo no incluía este término, aunque la regla de cobro sí lo menciona.

| vCores facturados (asumido) | Pesimista | Normal | Optimista | Razón |
|---|---|---|---|---|
| Hora pico, hoy | 1,00 | 0,67 | 0,67 | Pesimista: 3 GB si se leen muchas entidades |
| Hora pico, a 3 años | 1,33 | 0,85 | 0,67 | 2,14 veces más datos |
| Resto del mes, hoy | 0,67 | 0,67 | 0,67 | Memoria baja por uso esporádico |
| Resto del mes, a 3 años | 1,00 | 0,67 | 0,67 | |

Este es **el supuesto más débil del modelo**; la parte A2 del benchmark lo valida.

### Paso 3. Horas despierta al mes

| Hoy | Pesimista | Normal | Optimista |
|---|---|---|---|
| Semana pesada: 50 h + 5 colas de 15 min | 51,25 | 51,25 | 51,25 |
| Resto: uso + colas | 187 + 4,25 | 50 + 5 | 10 + 1,25 |
| ETL: 1 h + cola (asumido) | 1,25 | 1,25 | 1,25 |
| 2 reinicios con precarga (asumido) | 0,5 | 0,5 | 0,5 |
| Despertares de n8n programados y health checks | 0 (**medido**) | 0 (**medido**) | 0 (**medido**) |
| **Total** | **244,3** | **108** | **64,3** |

### Paso 4. Costo de SQL

Fórmula: `max(0, vCore-h − 27,78) × 0,521758`. El ETL se calcula a 2 vCores durante 1 h.

| | Pesimista | Normal | Optimista |
|---|---|---|---|
| Semana pesada | 51,25 × 1,00 = 51,25 | 51,25 × 0,67 = 34,34 | 51,25 × 0,67 = 34,34 |
| Resto del mes | 191,25 × 0,67 = 128,14 | 55 × 0,67 = 36,85 | 11,25 × 0,67 = 7,54 |
| ETL + reinicios | 2,50 | 2,50 | 2,50 |
| **vCore-h totales** | **181,89** | **73,69** | **44,38** |
| **USD hoy** | **80,41** | **23,96** | **8,66** |
| vCore-h a 3 años | 261,92 | 82,91 | 44,38 |
| **USD a 3 años** | **122,16** | **28,77** | **8,66** |

### Paso 5. DeepSeek

**Las horas de oficina en Ecuador (13:00–23:00 UTC) caen enteras en tarifa valle**, que cuesta la mitad. El horario pico es 01:00–04:00 y 06:00–10:00 UTC.

Fórmula: informes × (entrada sin caché × 0,66 + entrada con caché × 0,022 + salida × 1,98) / 1.000.000.

- **Pesimista:** 1.050 × (7.617 × 0,66 + 10.317 × 1,98) / 1 M = 1.050 × 0,02546 = **USD 26,73**
- **Normal:** 350 × (5.392 × 0,66 + 480 × 0,022 + 8.551 × 1,98) / 1 M = 350 × 0,02050 = **USD 7,18**
- **Optimista:** 350 × (4.243 × 0,66 + 6.904 × 1,98) / 1 M = 350 × 0,01647 = **USD 5,76**

### Paso 6. Total

| USD/mes, hoy | Pesimista | Normal | Optimista |
|---|---|---|---|
| SQL | 80,41 | 23,96 | 8,66 |
| App Service | 24,82 | 12,41 | 12,41 |
| Static Web Apps | 9,00 | 9,00 | 9,00 |
| n8n | 20,00 | 12,00 | 6,00 |
| DeepSeek | 26,73 | 7,18 | 5,76 |
| Transferencia (≈ 1 MB por sesión, dentro de los 100 GB; verificar) | 0 | 0 | 0 |
| **Total** | **160,96** | **64,54** | **41,84** |
| Con Supabase Pro (+25) | 185,96 | 89,54 | 66,84 |

| USD/mes, a 3 años | Pesimista | Normal | Optimista |
|---|---|---|---|
| SQL | 122,16 | 28,77 | 8,66 |
| Demás componentes (iguales) | 80,55 | 40,59 | 33,17 |
| **Total** | **202,71** | **69,35** | **41,84** |
| Con Supabase Pro (+25) | 227,71 | 94,35 | 66,84 |

### Análisis de sensibilidad (total de hoy, sin Supabase)

| Cambio | Pesimista | Normal | Optimista |
|---|---|---|---|
| Base | 160,96 | 64,54 | 41,84 |
| (a) Doble frecuencia: 2 semanas pesadas | 194,37 (+33,41) | 83,86 (+19,32) | 64,34 (+22,50) |
| (a) Semanal real: 4,33 semanas pesadas | 272,15 (+111,19) | 128,87 (+64,33) | 116,76 (+74,92) |
| (b) Caché por corte con precarga | 107,47 (−53,49) | 49,16 (−15,38) | 38,69 (−3,15) |
| (c) Índice en `B11` | 160,96 (0) | 64,54 (0) | 41,84 (0) |

- **(a)** En los casos con más semanas pesadas, el uso del resto del mes baja al 70 % o a cero, y los informes se multiplican igual.
- **(b)** Una caché por corte **no ahorra por bajar la CPU, que ya está bajo el piso**. Ahorra solo si la base deja de despertarse: hay que precargar los cuadros tras cada ETL y subir `MinutosRevisionVentana` por encima de la auto-pausa. Supuse que el uso del resto del mes baja un 80 %. En la semana pesada no hay ahorro, porque los informes (7 por hora en el normal) mantienen la base despierta.
- **(c)** El índice pedido ya existe. El candidato `(FechaID, CuentaID)` podría acelerar Pares y Mercado, pero solo mejora el tiempo de respuesta: la CPU sigue bajo el piso.

## 9. Punto de cambio a precio fijo

Horas despierta = (precio fijo / 0,521758 + 27,78) / vCores facturados.

| Plan | USD/mes | Conviene desde (a 0,67 vCore) | Conviene desde (a 1,0 vCore) |
|---|---|---|---|
| Standard S1 (20 DTU) | 29,4 | 126 h | 84 h |
| Standard S2 (50 DTU) | 73,6 | **252 h** | 169 h |
| **Standard S3 (100 DTU)** | 147,1 | **462 h** | 310 h |
| vCore aprovisionado GP, 2 vCores (solo cómputo; licencia: verificar) | 222,2 | 677 h | 454 h |

Encendida todo el mes (730 h), la base serverless costaría 240,7 a 0,67 vCore y 366,4 a 1,0 vCore.

**Recomendación:**

- **Normal y optimista (64–108 h):** seguir en serverless.
- **Pesimista (244 h):** S2 cuesta casi lo mismo (73,6 frente a 80,4), con factura fija y sin arranque en frío. Antes hay que comprobar que 50 DTU soporte la carga masiva de REP01 y el ETL: 23 s de carga masiva en el servidor actual pueden alargarse mucho.
- **S3 solo se justifica** si la capacidad de S2 no alcanza, o con más de 310–462 h despierta al mes.

## 10. Las 5 acciones con mayor impacto en costo

Ordenadas por ahorro en el escenario normal; el orden cambia en el pesimista.

| # | Acción | Normal | Pesimista | Optimista | Condición |
|---|---|---|---|---|---|
| 1 | **Reemplazar Supabase Pro** por el SSO propio (la configuración `Auth` ya lo permite) | 25 | 25 | 25 | Solo si ese SSO corre en infraestructura ya pagada. No está en los totales de §1 |
| 2 | **Reducir horas despierta fuera de la semana pesada:** auto-pausa en 15 min, precarga tras el ETL, `MinutosRevisionVentana` por encima de 15 | 15,38 | 53,49 | 3,15 | Requiere el reintento de §11. Dejar la auto-pausa en 60 min costaría 6,55 más en el normal |
| 3 | **Static Web Apps Free** en lugar de Standard | 9 | 9 | 9 | Verificar que no se necesiten SLA ni funciones exclusivas de Standard |
| 4 | **Informes con `deepseek-flash` sin razonamiento**, como ya hace el Analizador de RC | 6,48 | 24,13 | 5,23 | Comparar la calidad antes: el razonamiento se añadió para cruzar datos. Puede subir la salida visible |
| 5 | **n8n en el VPS mínimo:** casi todo el tiempo espera a DeepSeek | 6 | 14 | 0 | Comprobar RAM con informes simultáneos de ≈ 2 min |

Sin el SSO (acción 1), las otras cuatro dejan el total de hoy en **USD 60 / 28 / 24**.

También conviene:

- **Limitar a 1 vCore máximo:** ahorra 8,82 a 3 años en el pesimista y pone techo a la factura.
- **Bajar de B2 a B1 en el pesimista:** ahorra 12,41, pero exige una prueba de carga antes.

## 11. Riesgos encontrados

Hay cuatro asuntos importantes que no aparecen en la factura esperada:

1. **El webhook de informes es público y sin autenticación** (`allowedOrigins: *`), y el frontend lo llama directamente. Cualquiera que tenga la URL puede gastar DeepSeek (≈ USD 0,02 por llamada) y despertar la base. Es el riesgo de costo sin techo. Hay que protegerlo antes de exponer n8n a internet.
2. **Arrancar tras la auto-pausa puede servir datos distintos.** Si la conexión falla mientras la base despierta, `FuenteDatosHibrida` abre el circuito y responde solo con JSON durante 60 s; esos datos difieren de los de SQL (por ejemplo, +0,6 % en el sector nacional, convención C3). Hay que añadir reintentos de conexión antes de activar la auto-pausa. No lo probé en Azure: lo deduzco del código.
3. **`dbo.sp_etl_bce` guarda credenciales de `sa` en un comentario.** Pasarían a Azure con la base. No las copié aquí. Hay que quitarlas y, si siguen vigentes, cambiarlas.
4. **Faltan piezas para la migración:**
   - El ETL depende de R local y de `DBCC SHRINKFILE` sobre un archivo con nombre fijo.
   - La API necesita desplegar 2,71 GB de JSON (B1 tiene 10 GB de disco).
   - La base usa Developer Edition, que no tiene licencia para producción.

**Decisión pendiente:** se esperan 350 instituciones, pero el catálogo de la API expone 229 entidades. Si las demás no pueden entrar, cambian los usuarios del modelo; si deben entrar, hay que ampliar el mapa y los JSON.

## 12. Cómo cerrar lo que falta

**1. Correr [benchmark-costos.sql](benchmark-costos.sql) en SSMS.** No lo he ejecutado. La parte A es de solo lectura en la base real; el resto solo corre en la copia `idce_bco_coop_bench`. Con sus resultados reemplazo los proxies de CPU y memoria.

**2. Obtener el uso real desde los logs de IIS, en el servidor** (solo lectura). Con JWT, IIS no registra el usuario, así que `c-ip` es lo más parecido a usuarios distintos:

```powershell
$f = Get-ChildItem 'C:\inetpub\logs\LogFiles\W3SVC*\*.log'
$campos = $null
$filas = foreach ($a in $f) { foreach ($l in [IO.File]::ReadLines($a.FullName)) {
  if ($l -like '#Fields:*') { $campos = $l.Substring(9).Split(' ') }
  elseif ($l[0] -ne '#') { $v = $l.Split(' '); [pscustomobject]@{
    dia = $v[$campos.IndexOf('date')]; hora = $v[$campos.IndexOf('time')].Substring(0,2)
    ip = $v[$campos.IndexOf('c-ip')]; ruta = $v[$campos.IndexOf('cs-uri-stem')] } } } }
$api = $filas | Where-Object ruta -like '/api/*'
$api | Group-Object dia, hora | Select-Object Name, Count | Export-Csv peticiones-por-hora.csv -NoTypeInformation
$api | Group-Object dia | ForEach-Object { [pscustomobject]@{ dia = $_.Name; peticiones = $_.Count; ips = ($_.Group.ip | Sort-Object -Unique).Count } } | Export-Csv uso-por-dia.csv -NoTypeInformation
```

**3. Comprobar en Azure al desplegar:** el piso real en el portal, una prueba de carga en B1 y el tiempo real de despertar.

## Fuentes de precios

Consultadas el 2026-11-05. Todas las cifras pueden cambiar.

- [API de precios de Azure](https://prices.azure.com/api/retail/prices): SQL serverless, DTU Standard, GP aprovisionado, App Service Linux y Static Web Apps (East US, salvo Static Web Apps, que se consultó sin filtrar por región).
- [Oferta gratuita de Azure SQL](https://learn.microsoft.com/azure/azure-sql/database/free-offer): 100.000 vCore-segundos, 32 GB de datos y 32 GB de backup.
- [Precios de DeepSeek](https://api-docs.deepseek.com/quick_start/pricing): modelos, tarifa valle y pico.
- [Precios de Supabase](https://supabase.com/pricing): plan Pro y pausa del plan gratuito tras una semana sin actividad.
- **Por verificar:** los 100 GB gratuitos de salida de App Service, la licencia del vCore aprovisionado y el costo del VPS de n8n.
