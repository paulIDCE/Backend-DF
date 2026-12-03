"""
Etapa 2c — EFI04 (entidad) y SFN04 (sector): FUENTES, USOS y RESULTADOS, más las 4 filas de "VARIACIÓN MENSUAL"
que siguen en JSON.

    python -P tools/catalogo/generar_formulas_fuentes_usos.py [--datos <Database>]

Regla (comprobada en los JSON; ver memoria del análisis de los RDS):
- Fuente de una cuenta = max(Δ, 0) y uso = max(−Δ, 0), con Δ = saldo_t − saldo_{t−1}, igual para activo, pasivo y
  patrimonio. Es no lineal y va cuenta por cuenta: los totales (ACTIVO, PASIVOS, PATRIMONIO, TOTAL) suman la
  fuente (o el uso) de cada cuenta del grupo, que no es la fuente del total. Por eso usa la operación por término
  de db/fase3/03 (CuadroFilaTermino.Operacion = ALZA_1 / BAJA_1).
- RESULTADOS: INGRESOS = saldo de 5, GASTOS = saldo de 4 (acumulados del año), INGRESOS − GASTOS = 5 − 4, y
  RESULTADOS + FUENTES − USOS = 5 − 4 + Σ Δ de las cuentas de fuentes y usos (Σ alza − Σ baja = Σ Δ).
- VARIACIÓN MENSUAL pendientes: VARIACION_1 de su cuenta (15, 2, 24, 32).

Validación con los saldos de la BD (api.ObtenerSaldosEntidades / api.ObtenerSaldosAgregado), meses reales de
api.vVentana desde el 2.º (los anteriores no tienen mes previo):
- EFI04 en las entidades del mapa; OYS aparte.
- SFN04: exacto contra la BD en los 5 sectores sin cooperativas; en los 5 con cooperativas la BD difiere del JSON
  por la convención C3 (como SFN01): ahí la fórmula se comprueba con los balances del propio JSON (base_balances).
- Tolerancia: el redondeo de lo publicado. El JSON publica fuentes y usos con 2 decimales y sus totales como suma
  de los valores ya redondeados, así que la tolerancia de un total es la suma de los redondeos de sus términos.
- Se excluye (y se informa) solo lo que explica el propio JSON: una fuente o uso coherente con la variación que el
  mismo JSON publica para esa cuenta, cuando esa variación difiere de la BD (balance del mes anterior distinto).

Salida:
  db/fase3/11_fuentes_usos.sql        UPDATE idempotente (requiere 03 con la operación por término)
  db/fase3/fuentes_usos_reporte.md    comparación por fila
Requiere numpy y pyodbc; la conexión sale de appsettings.json y nunca se imprime.
"""
from __future__ import annotations

import argparse
import collections
import os
import re
import sys
import unicodedata

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
from generar_formulas_fase3 import ANOMALAS, DATOS_DEF, SALIDA, leer  # noqa: E402
from generar_formulas_fase3_paso2a import (  # noqa: E402
    RE_MES, conectar, entidades, saldos_entidades, saldos_sectores, ventana)

VARIACION = "VARIACIÓN MENSUAL"
FUENTES, USOS, RESULTADOS = "FUENTES", "USOS", "RESULTADOS"
SECTORES_COOP = {"Sistema Financiero Nacional (privado y eps)", "Sector Financiero Popular y Solidario",
                 "Coop. Segmento 1", "Coop. Segmento 2", "Coop. Segmento 3"}
# Filas de VARIACIÓN MENSUAL sin cuenta en el catálogo (el paso 2 no las emparejó con EFI01).
CUENTA_POR_TEXTO = {"DEUDORES POR ACEPTACIONES": 15, "PASIVOS": 2, "ACEPTACIONES EN CIRCULACION": 24,
                    "PRIMA O DESCUENTO EN COLOCACION DE ACCIONES": 32}
REDONDEO = 0.005   # fuentes, usos y variaciones: 2 decimales


def normal(t):
    t = unicodedata.normalize("NFKD", str(t or "")).encode("ascii", "ignore").decode()
    return re.sub(r"\s+", " ", t).strip().upper()


def cuenta_por_texto(etiqueta):
    """Cuenta de una fila de VARIACIÓN MENSUAL sin término en el catálogo: texto exacto, o el comienzo del texto."""
    e = normal(etiqueta)
    return next((c for t, c in CUENTA_POR_TEXTO.items() if e == t or (len(t) > 20 and e.startswith(t))), None)


# =============================================================================================
# Fórmulas: [(cuenta, factor, operación del término)], operación de la fila
# =============================================================================================

def formulas(filas, cuenta_de):
    """
    filas: [(grupo, etiqueta, nivel, calculo)] de VARIACIÓN MENSUAL en orden. cuenta_de: etiqueta → cuenta.
    → (por (grupo, etiqueta): fórmula, hijos por padre). Fórmula = {"terminos": [(c, k, op)], "opN": …, "tol": …}.
    """
    hijos = collections.OrderedDict()   # padre (ACTIVO, PASIVOS, PATRIMONIO) → [etiquetas de nivel 2]
    padre = None
    for g, e, nivel, _ in filas:
        if nivel == 1:
            padre = e
            hijos[padre] = []
        elif padre is not None:
            hijos[padre].append(e)
    out = {}
    for g, e, nivel, calc in filas:   # VARIACIÓN MENSUAL pendientes
        if calc == "JSON" and cuenta_por_texto(e) is not None:
            out[(VARIACION, e)] = {"terminos": [(cuenta_por_texto(e), 1.0, None)], "opN": "VARIACION_1", "tol": REDONDEO}
    todas = [h for hs in hijos.values() for h in hs]
    for grupo, op in ((FUENTES, "ALZA_1"), (USOS, "BAJA_1")):
        for p, hs in hijos.items():
            out[(grupo, p)] = {"terminos": [(cuenta_de[h], 1.0, op) for h in hs], "opN": "NIVEL", "tol": (len(hs) + 1) * REDONDEO}
            for h in hs:
                out[(grupo, h)] = {"terminos": [(cuenta_de[h], 1.0, op)], "opN": "NIVEL", "tol": REDONDEO}
        out[(grupo, f"TOTAL {grupo}")] = {"terminos": [(cuenta_de[h], 1.0, op) for h in todas], "opN": "NIVEL",
                                          "tol": (len(todas) + 1) * REDONDEO}
    tot = (len(todas) + 1) * REDONDEO
    out[(RESULTADOS, "INGRESOS")] = {"terminos": [(5, 1.0, None)], "opN": "NIVEL", "tol": 0.5e-4}
    out[(RESULTADOS, "GASTOS")] = {"terminos": [(4, 1.0, None)], "opN": "NIVEL", "tol": 0.5e-4}
    out[(RESULTADOS, "INGRESOS - GASTOS")] = {"terminos": [(5, 1.0, None), (4, -1.0, None)], "opN": "NIVEL", "tol": 1.5e-4}
    out[(RESULTADOS, "RESULTADOS + FUENTES - USOS")] = {
        "terminos": [(5, 1.0, None), (4, -1.0, None)] + [(cuenta_de[h], 1.0, "VARIACION_1") for h in todas],
        "opN": "NIVEL", "tol": 1.5e-4 + 2 * tot}
    return out, hijos


def evaluar(f, saldos, n):
    """Espejo de api.ObtenerValoresCuadro*: operación por término; sin el mes anterior, el mes queda sin valor."""
    total, hay, falta = np.zeros(n), np.zeros(n, dtype=bool), np.zeros(n, dtype=bool)
    for c, k, op in f["terminos"]:
        s = saldos.get(c)
        if s is None:
            continue
        if op is None:
            v = s
        else:
            prev = np.full(n, np.nan)
            prev[1:] = s[:-1]
            d = s - prev
            v = {"VARIACION_1": d, "ALZA_1": np.where(d > 0, d, 0.0), "BAJA_1": np.where(d < 0, -d, 0.0)}[op]
            v = np.where(np.isfinite(d), v, np.nan)
            falta |= np.isfinite(s) & ~np.isfinite(d)
        ok = np.isfinite(v)
        total[ok] += k * v[ok]
        hay |= ok
    S = np.where(hay & ~falta, total, np.nan)
    if f["opN"] == "VARIACION_1":
        prev = np.full(n, np.nan)
        prev[1:] = S[:-1]
        S = S - prev
    return S / 1e6


class Resultado:
    def __init__(self):
        self.comparados = self.distintos_de_cero = self.comparados_aparte = 0
        self.unidades = set()
        self.fallas, self.aparte = [], []
        self.explicadas = collections.Counter()
        self.ejemplo = None


def validar(f, objetivo, variacion_publicada, saldos_por_unidad, meses, aparte, grupo):
    n = len(meses)
    r = Resultado()
    for u, y in sorted(objetivo.items()):
        sal = saldos_por_unidad.get(u)
        if sal is None:
            continue
        p = evaluar(f, sal, n)
        tol = f["tol"] + 1e-6 * np.abs(y) + 1e-9
        m = np.isfinite(y) & np.isfinite(p)
        malos = np.flatnonzero(m & ~(np.abs(p - y) <= tol))
        if u in aparte:
            r.comparados_aparte += int(m.sum())
        else:
            r.comparados += int(m.sum())
            r.distintos_de_cero += int((m & (y != 0)).sum())
            if m.any():
                r.unidades.add(u)
        reales = []
        for i in malos:
            # Fuente o uso de una cuenta coherente con la variación que el propio JSON publica para esa cuenta.
            v = variacion_publicada.get(u)
            if (u not in aparte and grupo in (FUENTES, USOS) and len(f["terminos"]) == 1 and v is not None
                    and np.isfinite(v[i]) and abs((max(v[i], 0) if grupo == FUENTES else max(-v[i], 0)) - y[i]) <= 2 * REDONDEO):
                r.explicadas["variacion"] += 1
                r.ejemplo = r.ejemplo or f"{u} {meses[i]}: publicado {y[i]:g}, BD {p[i]:.4f}, variación publicada {v[i]:g}"
            else:
                reales.append(i)
        destino = r.aparte if u in aparte else r.fallas
        for i in reales[:3]:
            destino.append(f"{u} {meses[i]}: publicado {y[i]:g}, BD {p[i]:.6g}")
    return r


def validar_json(f, objetivo, bal_json, sectores, meses):
    """Sectores con cooperativas: la fórmula aplicada a los balances del propio JSON (4 decimales por saldo); una
    cuenta que el balance del sector no trae vale 0 en los meses en que el sector tiene balance."""
    n = len(meses)
    comparados, fallas = 0, []
    for u in sorted(sectores):
        y, sal = objetivo.get(u), bal_json.get(u)
        if y is None or not sal:
            continue
        # El balance del JSON omite las cuentas que el sector no usa (p. ej. 15 o 24 en cooperativas): valen 0.
        cero = np.where(np.isfinite(sal[1]), 0.0, np.nan) if 1 in sal else np.zeros(n)
        sal = {**{c: cero for c, _, _ in f["terminos"]}, **sal}
        p = evaluar(f, sal, n)
        tol = f["tol"] + 2 * len(f["terminos"]) * 0.5e-4 + 1e-6 * np.abs(y) + 1e-9
        m = np.isfinite(y) & np.isfinite(p)
        comparados += int(m.sum())
        for i in np.flatnonzero(m & ~(np.abs(p - y) <= tol))[:3]:
            fallas.append(f"{u} {meses[i]}: publicado {y[i]:g}, según el propio JSON {p[i]:.6g}")
    return comparados, fallas


# =============================================================================================

def main():
    a = argparse.ArgumentParser()
    a.add_argument("--datos", default=DATOS_DEF)
    args = a.parse_args()

    cx = conectar()
    meses = ventana(cx)
    idx = {m: i for i, m in enumerate(meses)}
    cur = cx.cursor()
    cat = cur.execute(
        "SELECT f.CuadroID, f.Grupo, f.Etiqueta, f.Nivel, f.Calculo, f.Orden, "
        "       (SELECT TOP 1 t.CuentaID FROM dbo.CuadroFilaTermino t WHERE t.CuadroFilaID = f.CuadroFilaID) "
        "FROM dbo.CuadroFila f WHERE f.CuadroID IN ('EFI04', 'SFN04') ORDER BY f.CuadroID, f.Orden").fetchall()
    filas = {c: [x for x in cat if x[0] == c] for c in ("EFI04", "SFN04")}
    var04 = [(g, e, nivel, calc) for _, g, e, nivel, calc, _, _ in filas["EFI04"] if g == VARIACION]
    cuenta_de = {e: (cta if cta else cuenta_por_texto(e)) for _, g, e, _, _, _, cta in filas["EFI04"] if g == VARIACION}
    if missing := [e for e, c in cuenta_de.items() if c is None]:
        sys.exit(f"Filas de VARIACIÓN MENSUAL sin cuenta: {missing}")
    formula, hijos = formulas(var04, cuenta_de)

    objetivos = []   # (cuadro, grupo, etiqueta)
    for cuadro in ("EFI04", "SFN04"):
        for _, g, e, _, calc, _, _ in filas[cuadro]:
            if calc == "JSON":
                if (g, e) not in formula:
                    sys.exit(f"{cuadro}: fila en JSON sin fórmula: {g} / {e}")
                objetivos.append((cuadro, g, e))
    cuentas = sorted({c for f in formula.values() for c, _, _ in f["terminos"]})
    print(f"Ventana {meses[0]}..{meses[-1]}; {len(objetivos)} filas; cuentas {cuentas}", file=sys.stderr)

    mapa, fuera = entidades(cx)
    por_ifi = saldos_entidades(cx, mapa.values(), cuentas, idx)
    sal_entidad = {archivo: por_ifi.get(ifi, {}) for archivo, ifi in mapa.items()}
    sal_sector = saldos_sectores(cx, cuentas, idx)

    def serie(x):
        s = np.full(len(meses), np.nan)
        for k, v in x.items():
            if RE_MES.match(k) and k in idx and isinstance(v, (int, float)):
                s[idx[k]] = float(v)
        return s

    pub = {"EFI04": collections.defaultdict(dict), "SFN04": collections.defaultdict(dict)}   # (grupo, etiqueta) → unidad → serie
    for n, ent in enumerate(e["archivo"] for e in leer(os.path.join(args.datos, "entidades_lista.json"))):
        ruta = os.path.join(args.datos, "entidades", ent + ".json")
        if os.path.exists(ruta):
            for x in leer(ruta):
                if x.get("Cuadro") == "EFI04":
                    pub["EFI04"][(x.get("Grupo"), x.get("Variable"))].setdefault(ent, serie(x))
        if (n + 1) % 50 == 0:
            print(f"  JSON: {n + 1} entidades", file=sys.stderr, flush=True)
    for archivo in ("base_estru_sistema.json", "base_balances.json"):
        for x in leer(os.path.join(args.datos, archivo)):
            if x.get("Cuadro") == "SFN04":
                pub["SFN04"][(x.get("Grupo"), x.get("Variable"))].setdefault(x.get("Filtro"), serie(x))
    bal_json = collections.defaultdict(dict)
    for x in leer(os.path.join(args.datos, "base_balances.json")):
        cb = str(x.get("Codigo_Base", "")).strip()
        if x.get("ID") == "Saldo Millones USD" and cb.isdigit() and (int(cb) in cuentas or cb == "1"):
            bal_json[x.get("Filtro")].setdefault(int(cb), serie(x) * 1e6)

    # ---- Validación ----
    aceptadas, filas_rep, excluidas = {}, [], collections.Counter()
    for cuadro, g, e in objetivos:
        es_sector = cuadro == "SFN04"
        f = formula[(g, e)]
        objetivo = pub[cuadro].get((g, e), {})
        variacion = pub[cuadro].get((VARIACION, e), {})
        r = validar(f, objetivo, variacion, sal_sector if es_sector else sal_entidad, meses,
                    SECTORES_COOP if es_sector else ANOMALAS, g)
        nj, fj = validar_json(f, objetivo, bal_json, SECTORES_COOP, meses) if es_sector else (0, [])
        txt = f"{r.comparados:,} valores en {len(r.unidades)} {'sectores' if es_sector else 'entidades'} ({r.distintos_de_cero:,} ≠ 0)"
        if r.fallas:
            txt += f"; {len(r.fallas)}+ fallas, p. ej. " + "; ".join(r.fallas[:2])
        if r.explicadas:
            txt += (f"; excluidas {r.explicadas['variacion']} coherentes con la variación que publica el propio JSON, "
                    f"distinta de la BD (p. ej. {r.ejemplo})")
        if es_sector:
            aparte = ("sectores con cooperativas (C3): " + (f"distintos de la BD, como en SFN01 (p. ej. {r.aparte[0]})" if r.aparte
                                                             else f"{r.comparados_aparte:,} valores iguales a la BD")
                      + f"; fórmula con el propio JSON: {nj:,} valores, "
                      + (f"{len(fj)}+ fallas, p. ej. {fj[0]}" if fj else "0 fallas" if nj else "sin balance para comprobar"))
        else:
            aparte = "OYS: " + (f"{len(r.aparte)}+ diferencias, p. ej. {r.aparte[0]}" if r.aparte
                                else f"{r.comparados_aparte:,} valores, sin diferencias" if r.comparados_aparte else "sin datos")
        ok = r.comparados > 0 and not r.fallas and not fj
        if ok:
            aceptadas[(cuadro, g, e)] = f
            excluidas.update(r.explicadas)
        terminos = f["terminos"]
        desc = (f"{len(terminos)} términos" if len(terminos) > 3 else
                " ".join(f"{'+' if k > 0 else '−'}{c}{'·' + op if op else ''}" for c, k, op in terminos))
        filas_rep.append(f"| {cuadro} | {g} | {e} | {desc}{' · ' + f['opN'] if f['opN'] != 'NIVEL' else ''} | {txt} · {aparte} | "
                         f"{'✅' if ok else '❌ queda JSON'} |")

    # ---- Reporte ----
    rep = ["# Etapa 2c — FUENTES, USOS y RESULTADOS de EFI04 y SFN04\n",
           f"Generado por `tools/catalogo/generar_formulas_fuentes_usos.py`. Meses reales {meses[0]} → {meses[-1]} "
           "(`api.vVentana`); el primero no tiene mes anterior y no se compara.\n",
           "**Regla:** fuente de una cuenta = max(Δ, 0), uso = max(−Δ, 0), con Δ = saldo del mes − saldo del mes anterior, "
           "igual en activo, pasivo y patrimonio. Los totales (ACTIVO, PASIVOS, PATRIMONIO, TOTAL) suman la fuente o el uso "
           "de cada cuenta: por eso usan la operación por término (`ALZA_1`, `BAJA_1`) de `03_operaciones_tiempo.sql`. "
           "INGRESOS y GASTOS son los saldos de 5 y 4; la última fila es 5 − 4 + Σ Δ de las cuentas.\n",
           "**Cuentas:** " + "; ".join(f"{p}: " + ", ".join(str(cuenta_de[h]) for h in hs) for p, hs in hijos.items()) + ".\n",
           "**Tolerancia:** el redondeo de lo publicado. Fuentes y usos van con 2 decimales y sus totales son la suma de "
           "los valores ya redondeados, así que la tolerancia de un total suma el redondeo de cada término.\n",
           "**Sectores con cooperativas (C3):** como en la etapa 2b, la BD difiere del JSON por diseño en los 5 sectores "
           "con cooperativas (igual que SFN01, que ya sale de la BD); ahí la fórmula se comprueba con los balances del "
           "propio JSON. En los otros 5 tiene que coincidir con la BD.\n"]
    if fuera:
        rep.append(f"Entidades del mapa sin IFIID en la BD (no se comparan): {', '.join(fuera)}.\n")
    rep.append(f"**Resultado:** {len(aceptadas)} de {len(objetivos)} filas aceptadas.\n")
    rep.append("| Cuadro | Grupo | Fila | Fórmula | Comparación | Resultado |\n|---|---|---|---|---|---|")
    rep += filas_rep
    rep.append("\n## Diferencias excluidas por el propio JSON (filas aceptadas)\n")
    rep.append(f"- {excluidas['variacion']:,} fuentes o usos coherentes con la variación que el JSON publica para esa cuenta, "
               "cuando esa variación difiere de la de la BD (el JSON tomó otro saldo del mes anterior)." if excluidas else "- Ninguna.")

    # ---- SQL ----
    def q(t):
        return t.replace("'", "''")

    f_sql, t_sql = [], []
    for (cuadro, g, e), f in sorted(aceptadas.items()):
        clave = f"('{cuadro}', N'{q(g)}', N'{q(e)}'"
        f_sql.append(f"{clave}, '{f['opN']}')")
        for c, k, op in f["terminos"]:
            t_sql.append(f"{clave}, {c}, {k!r}, {('N' + chr(39) + op + chr(39)) if op else 'NULL'})")
    with open(os.path.join(SALIDA, "11_fuentes_usos.sql"), "w", encoding="utf-8", newline="\n") as out:
        out.write(PLANTILLA_SQL.format(desde=meses[1], hasta=meses[-1], n=len(aceptadas),
                                       n_efi=sum(1 for k in aceptadas if k[0] == "EFI04"),
                                       n_sfn=sum(1 for k in aceptadas if k[0] == "SFN04"),
                                       filas=",\n".join(f_sql) or "('NINGUNO', N'', N'', 'NIVEL')",
                                       terminos=",\n".join(t_sql) or "('NINGUNO', N'', N'', 0, 0.0, NULL)"))
    with open(os.path.join(SALIDA, "fuentes_usos_reporte.md"), "w", encoding="utf-8", newline="\n") as out:
        out.write("\n".join(rep) + "\n")
    print(f"Aceptadas {len(aceptadas)} de {len(objetivos)} filas.")
    return 0


PLANTILLA_SQL = """/* =====================================================================================
   Fase 3 · 11 — FUENTES, USOS y RESULTADOS de EFI04 y SFN04 (GENERADO)
   Origen: tools/catalogo/generar_formulas_fuentes_usos.py · validado con los saldos de la BD, meses {desde} → {hasta}.
   Detalle: db/fase3/fuentes_usos_reporte.md
   Requiere 03_operaciones_tiempo.sql con la operación por término (dbo.CuadroFilaTermino.Operacion).
   {n} filas: {n_efi} de EFI04 y {n_sfn} de SFN04 (sin código: se identifican por grupo y texto).
   - Fuente de una cuenta = ALZA_1 (max(Δ, 0)); uso = BAJA_1 (max(−Δ, 0)); los totales suman la de cada cuenta.
   - INGRESOS = 5, GASTOS = 4, INGRESOS − GASTOS = 5 − 4; RESULTADOS + FUENTES − USOS = 5 − 4 + Σ VARIACION_1.
   - VARIACIÓN MENSUAL pendientes: VARIACION_1 de su cuenta (fila).
   Idempotente: rehace los términos de cada fila tocada; no crea ni borra filas. Solo cambia filas que siguen en
   JSON o que ya son SUMA. Al cambiar la fórmula cambia la firma de esos cuadros: la API los vuelve a precalcular.
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF COL_LENGTH('dbo.CuadroFilaTermino', 'Operacion') IS NULL
    THROW 50031, N'Falta la operación por término: ejecute antes db/fase3/03_operaciones_tiempo.sql.', 1;
GO

BEGIN TRANSACTION;

DECLARE @f TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), OperacionN varchar(16));
INSERT INTO @f VALUES
{filas};

DECLARE @t TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), CuentaID int, Factor float, Operacion varchar(16));
INSERT INTO @t VALUES
{terminos};

DECLARE @filas TABLE (CuadroFilaID int PRIMARY KEY, CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400));
INSERT INTO @filas
SELECT cf.CuadroFilaID, cf.CuadroID, f.Grupo, f.Etiqueta
FROM dbo.CuadroFila AS cf
INNER JOIN @f AS f ON f.CuadroID = cf.CuadroID AND f.Grupo = cf.Grupo AND f.Etiqueta = cf.Etiqueta
WHERE cf.Calculo IN ('JSON', 'SUMA');

DELETE t FROM dbo.CuadroFilaTermino AS t INNER JOIN @filas AS x ON x.CuadroFilaID = t.CuadroFilaID;
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, CuentaID, Factor, Operacion)
SELECT x.CuadroFilaID, 'N', 'CUENTA', t.CuentaID, t.Factor, t.Operacion
FROM @filas AS x
INNER JOIN @t AS t ON t.CuadroID = x.CuadroID AND t.Grupo = x.Grupo AND t.Etiqueta = x.Etiqueta;
UPDATE cf SET Calculo = 'SUMA', Escala = 1e-6, OperacionN = f.OperacionN, OperacionD = NULL
FROM dbo.CuadroFila AS cf
INNER JOIN @filas AS x ON x.CuadroFilaID = cf.CuadroFilaID
INNER JOIN @f AS f ON f.CuadroID = x.CuadroID AND f.Grupo = x.Grupo AND f.Etiqueta = x.Etiqueta;

DECLARE @n int = (SELECT COUNT(*) FROM @filas);
PRINT CONCAT(N'Fuentes y usos (EFI04 y SFN04): ', @n, N' filas actualizadas');

COMMIT TRANSACTION;
PRINT N'11_fuentes_usos: OK';
GO
"""

if __name__ == "__main__":
    sys.exit(main())
