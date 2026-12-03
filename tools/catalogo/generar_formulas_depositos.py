"""
Etapa 2b — saldos de depósitos y sus tasas de variación anual: CAR04 (sector) y las filas que siguen en JSON
de EFI10 (entidad, la misma plantilla con códigos).

    python -P tools/catalogo/generar_formulas_depositos.py [--datos <Database>]

Qué se resuelve:
- CAR04 "SALDO DEPÓSITOS (millones USD)": la cuenta de la fila de EFI10 con el mismo texto (@21, @2101…), y
  "DEPÓSITOS A CORTO PLAZO (Saldo)" (SB011), que no es una cuenta: se prueban 2101 + 2102 + 2103 y
  21 − 2104 − 2105, en ese orden.
- CAR04 y EFI10 "TASA DE VARIACIÓN ANUAL (%)" de esos saldos: 100 × VARIACION_12(S) / RETARDO_12(S), con S
  los términos del saldo (tasa_SB2101 = tasa de la cuenta 2101; tasa_SB011 = tasa de SB011).
- No entran los flujos (MOP, NUM, USD) ni sus tasas: no salen de B11.

Validación con los saldos de la BD (api.ObtenerSaldosEntidades / api.ObtenerSaldosAgregado) contra el valor
publicado, en los meses reales de api.vVentana (las tasas, desde el mes 13: necesitan t − 12):
- EFI10 en las entidades del mapa del backend; OYS aparte.
- CAR04: exacto contra la BD en los 5 sectores sin cooperativas. En los 5 que las suman (nacional, popular y
  solidario, segmentos 1–3) la BD difiere del JSON por la convención C3, como SFN01 y SFN06, que ya salen de la
  BD: ahí la fórmula se comprueba con los balances del propio JSON (base_balances.json) y la diferencia con la
  BD se informa.
- Tolerancia: el redondeo del valor publicado. Los saldos de la BD son exactos.
- En las tasas se excluye (y se informa) solo lo que el propio JSON explica: un 0 publicado donde no hay base,
  o una tasa que contradice la fila de saldo que el mismo JSON publica (historia reprocesada).
- Se acepta una fila solo si no falla en ninguna unidad.

Salida:
  db/fase3/10_depositos.sql         UPDATE idempotente (requiere 03_operaciones_tiempo.sql)
  db/fase3/depositos_reporte.md     comparación por fila
Requiere numpy y pyodbc; la conexión sale de appsettings.json y nunca se imprime.
"""
from __future__ import annotations

import argparse
import collections
import os
import re
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
from generar_formulas_fase3 import ANOMALAS, DATOS_DEF, SALIDA, leer  # noqa: E402
from generar_formulas_fase3_paso2a import (  # noqa: E402
    RE_MES, conectar, decimales, entidades, saldos_entidades, saldos_sectores, ventana)

GRUPO_SALDO = "SALDO DEPÓSITOS (millones USD)"
GRUPO_TASA = "TASA DE VARIACIÓN ANUAL (%)"
# Sectores que suman cooperativas: la BD los arma con todas las COOP y su Ifi.Segmento (convención C3,
# docs/informe-sav-a-sql.md §0.2) y no cuadran con el JSON por diseño (+2,2 % en el sector popular y solidario).
# SFN01 y SFN06 ya se sirven así. Ahí la fórmula se comprueba con los balances del propio JSON.
SECTORES_COOP = {"Sistema Financiero Nacional (privado y eps)", "Sector Financiero Popular y Solidario",
                 "Coop. Segmento 1", "Coop. Segmento 2", "Coop. Segmento 3"}
FLUJOS = re.compile(r"^(tasa_)?(mop|Plazo\d+|OPTPE\d*|pro_MOP|pro_op\d+)$")
SB011 = [("2101 + 2102 + 2103", {2101: 1.0, 2102: 1.0, 2103: 1.0}),
         ("21 − 2104 − 2105", {21: 1.0, 2104: -1.0, 2105: -1.0})]


def terminos_saldo(codigo):
    """Código de una fila de saldo de EFI10 → [(origen, términos)] candidatos."""
    if codigo == "SB011":
        return SB011
    if (m := re.match(r"^@(\d+)$", codigo or "")):
        return [(f"cuenta {m.group(1)}", {int(m.group(1)): 1.0})]
    return []


def candidatos(codigo):
    """Código de EFI10 → [(texto, fórmula)]; fórmula = {tipo, N, D?, opN, opD?}."""
    if (m := re.match(r"^tasa_(?:SB)?(\d+)$", codigo)) and codigo != "tasa_SB011":
        t = {int(m.group(1)): 1.0}
        return [(f"tasa de la cuenta {m.group(1)}", {"tipo": "RATIO", "N": t, "D": t, "opN": "VARIACION_12", "opD": "RETARDO_12"})]
    if codigo == "tasa_SB011":
        return [(f"tasa de {o}", {"tipo": "RATIO", "N": t, "D": t, "opN": "VARIACION_12", "opD": "RETARDO_12"}) for o, t in SB011]
    return [(o, {"tipo": "SUMA", "N": t, "opN": "NIVEL"}) for o, t in terminos_saldo(codigo)]


def suma(terminos, saldos, n):
    """Σ factor·saldo; NaN en los meses sin ningún término con dato (como el SP)."""
    total, hay = np.zeros(n), np.zeros(n, dtype=bool)
    for c, k in terminos.items():
        s = saldos.get(c)
        if s is None:
            continue
        ok = np.isfinite(s)
        total[ok] += k * s[ok]
        hay |= ok
    return np.where(hay, total, np.nan)


def retardo(s, k):
    r = np.full(len(s), np.nan)
    r[k:] = s[:-k]
    return r


def evaluar(f, saldos, n):
    S = suma(f["N"], saldos, n)
    if f["tipo"] == "SUMA":
        return S / 1e6
    base = retardo(S, 12)
    with np.errstate(divide="ignore", invalid="ignore"):
        return np.where(base != 0, 100.0 * (S - base) / base, np.nan)


def tasa_publicada(base):
    """Tasa a 12 meses que el propio JSON implica con su fila de saldo, y su error por el redondeo de esa fila."""
    b12 = retardo(base, 12)
    e = 0.5e-4
    with np.errstate(divide="ignore", invalid="ignore"):
        t = np.where(b12 != 0, 100.0 * (base - b12) / b12, np.nan)
        err = np.where(np.abs(b12) > e, 100.0 * ((np.abs(base) + e) / (np.abs(b12) - e) - np.abs(base) / np.abs(b12)) * 1.05, np.inf)
    return t, err


class Resultado:
    def __init__(self):
        self.comparados = self.distintos_de_cero = self.comparados_aparte = self.sin_valor_bd = 0
        self.unidades = set()
        self.fallas, self.aparte = [], []
        self.explicadas = collections.Counter()
        self.ejemplos = {}
        self.dif_rel_aparte = 0.0

    @property
    def ok(self):
        return self.comparados > 0 and not self.fallas


def validar(f, objetivo, base_publicada, saldos_por_unidad, meses, aparte):
    n = len(meses)
    r = Resultado()
    for u, y in sorted(objetivo.items()):
        sal = saldos_por_unidad.get(u)
        if sal is None:
            continue
        p = evaluar(f, sal, n)
        tol = 0.5 * 10.0 ** -decimales(y) + 1e-6 * np.abs(y) + 1e-9
        m = np.isfinite(y) & np.isfinite(p)
        r.sin_valor_bd += int((np.isfinite(y) & ~np.isfinite(p) & (np.arange(n) >= (12 if f["tipo"] == "RATIO" else 0))
                               & (y != 0)).sum())
        malos = np.flatnonzero(m & ~(np.abs(p - y) <= tol))
        if u in aparte:
            r.comparados_aparte += int(m.sum())
            if f["tipo"] == "SUMA" and (mm := m & (y != 0)).any():
                r.dif_rel_aparte = max(r.dif_rel_aparte, float(np.max(np.abs(p[mm] - y[mm]) / np.abs(y[mm]))))
        else:
            r.comparados += int(m.sum())
            r.distintos_de_cero += int((m & (y != 0)).sum())
            if m.any():
                r.unidades.add(u)
        reales = []
        for i in malos:
            cat = None
            if f["tipo"] == "RATIO":
                if y[i] == 0:
                    cat = "cero"
                elif (b := base_publicada.get(u)) is not None:
                    t, err = tasa_publicada(b)
                    if np.isfinite(t[i]) and abs(t[i] - y[i]) > err[i] + tol[i]:
                        cat = "base"
            if cat and u not in aparte:
                r.explicadas[cat] += 1
                r.ejemplos.setdefault(cat, f"{u} {meses[i]}: publicado {y[i]:g}, BD {p[i]:.4f}")
            else:
                reales.append(i)
        destino = r.aparte if u in aparte else r.fallas
        for i in reales[:3]:
            destino.append(f"{u} {meses[i]}: publicado {y[i]:g}, BD {p[i]:.6g}")
    return r


def validar_json(f, objetivo, base_publicada, bal_json, sectores, meses):
    """
    Fórmula comprobada con el propio JSON en los sectores con cooperativas: el saldo publicado = la suma de las
    cuentas en el balance del sector (base_balances.json, 4 decimales por término); la tasa publicada = la tasa de
    su fila de saldo publicada (salvo un 0 publicado, que el JSON pone cuando no hay base).
    """
    n = len(meses)
    comparados, fallas = 0, []
    for u in sorted(sectores):
        y = objetivo.get(u)
        if y is None:
            continue
        if f["tipo"] == "SUMA":
            if not (sal := bal_json.get(u)) or any(c not in sal for c in f["N"]):
                continue
            p = evaluar(f, sal, n)
            tol = 0.5 * 10.0 ** -decimales(y) + 1.05 * len(f["N"]) * 0.5e-4 + 1e-9
            m = np.isfinite(y) & np.isfinite(p)
        else:
            if (b := base_publicada.get(u)) is None:
                continue
            p, err = tasa_publicada(b)
            tol = 0.5 * 10.0 ** -decimales(y) + err + 1e-9
            m = np.isfinite(y) & np.isfinite(p) & (y != 0)
        comparados += int(m.sum())
        for i in np.flatnonzero(m & ~(np.abs(p - y) <= tol))[:3]:
            fallas.append(f"{u} {meses[i]}: publicado {y[i]:g}, según el propio JSON {p[i]:.6g}")
    return comparados, fallas


CATEGORIAS = {"cero": "con 0 publicado (el JSON no tenía base)",
              "base": "en que la tasa publicada contradice la fila de saldo del propio JSON (historia reprocesada)"}


# =============================================================================================

def main():
    a = argparse.ArgumentParser()
    a.add_argument("--datos", default=DATOS_DEF)
    args = a.parse_args()

    cx = conectar()
    meses = ventana(cx)
    idx = {m: i for i, m in enumerate(meses)}
    cur = cx.cursor()
    filas = cur.execute("SELECT CuadroID, Grupo, Etiqueta, Codigo, Calculo FROM dbo.CuadroFila "
                        "WHERE CuadroID IN ('EFI10', 'CAR04') AND Grupo IN (?, ?)", GRUPO_SALDO, GRUPO_TASA).fetchall()
    efi10 = {(g, e): (c, calc) for cuadro, g, e, c, calc in filas if cuadro == "EFI10"}
    car04 = {(g, e): calc for cuadro, g, e, c, calc in filas if cuadro == "CAR04"}
    # Código de EFI10 → base de su tasa (la fila de saldo con el mismo texto sin " (%)").
    codigo_por_texto = {e: c for (g, e), (c, _) in efi10.items() if g == GRUPO_SALDO}

    # Filas a resolver: las que siguen en JSON, salvo flujos.
    objetivos = []   # (cuadro, grupo, etiqueta, código EFI10)
    for (g, e), (c, calc) in sorted(efi10.items()):
        if calc == "JSON" and c and not FLUJOS.match(c) and candidatos(c):
            objetivos.append(("EFI10", g, e, c))
    for (g, e), calc in sorted(car04.items()):
        if calc == "JSON" and (g, e) in efi10 and not FLUJOS.match(efi10[(g, e)][0] or "") and candidatos(efi10[(g, e)][0]):
            objetivos.append(("CAR04", g, e, efi10[(g, e)][0]))
    cuentas = sorted({c for *_, cod in objetivos for _, f in candidatos(cod) for c in list(f["N"]) + list(f.get("D", {}))})
    print(f"Ventana {meses[0]}..{meses[-1]}; {len(objetivos)} filas; cuentas {cuentas}", file=sys.stderr)

    mapa, fuera = entidades(cx)
    por_ifi = saldos_entidades(cx, mapa.values(), cuentas, idx)
    sal_entidad = {archivo: por_ifi.get(ifi, {}) for archivo, ifi in mapa.items()}
    sal_sector = saldos_sectores(cx, cuentas, idx)

    # ---- JSON publicado ----
    def serie(x):
        s = np.full(len(meses), np.nan)
        for k, v in x.items():
            if RE_MES.match(k) and k in idx and isinstance(v, (int, float)):
                s[idx[k]] = float(v)
        return s

    codigos = {cod for *_, cod in objetivos} | {codigo_por_texto.get(e[:-4]) for (_, g, e, _) in objetivos if e.endswith(" (%)")}
    pub_efi10 = collections.defaultdict(dict)      # código → entidad → serie
    for n, ent in enumerate(e["archivo"] for e in leer(os.path.join(args.datos, "entidades_lista.json"))):
        ruta = os.path.join(args.datos, "entidades", ent + ".json")
        if os.path.exists(ruta):
            for x in leer(ruta):
                if x.get("Cuadro") == "EFI10" and x.get("CUC") in codigos:
                    pub_efi10[x["CUC"]].setdefault(ent, serie(x))
        if (n + 1) % 50 == 0:
            print(f"  JSON: {n + 1} entidades", file=sys.stderr, flush=True)
    bal_json = collections.defaultdict(dict)       # sector → cuenta → serie (USD), balance publicado
    for x in leer(os.path.join(args.datos, "base_balances.json")):
        cb = str(x.get("Codigo_Base", "")).strip()
        if x.get("ID") == "Saldo Millones USD" and cb.isdigit() and int(cb) in cuentas:
            bal_json[x.get("Filtro")].setdefault(int(cb), serie(x) * 1e6)
    pub_car04 = collections.defaultdict(dict)      # (grupo, etiqueta) → sector → serie
    for x in leer(os.path.join(args.datos, "base_estru_sistema.json")):
        if x.get("Cuadro") == "CAR04":
            pub_car04[(x.get("Grupo"), x.get("Variable"))].setdefault(x.get("Filtro"), serie(x))

    # ---- Validación ----
    aceptadas, filas_rep, excluidas = {}, [], collections.Counter()
    elegida_sb011 = {}
    orden = sorted(objetivos, key=lambda o: (o[0], o[1] != GRUPO_SALDO, o[3] != "SB011", o[2]))
    for cuadro, g, e, cod in orden:
        es_sector = cuadro == "CAR04"
        objetivo = pub_car04.get((g, e), {}) if es_sector else pub_efi10.get(cod, {})
        texto_base = e[:-4] if e.endswith(" (%)") else None
        if texto_base is None and e.endswith(" (Saldo %)"):
            texto_base = e.replace(" (Saldo %)", " (Saldo)")
        base = (pub_car04.get((GRUPO_SALDO, texto_base), {}) if es_sector
                else pub_efi10.get(codigo_por_texto.get(texto_base), {})) if texto_base else {}
        lista = candidatos(cod)
        if cod == "tasa_SB011" and cuadro in elegida_sb011:   # la misma regla que su saldo
            lista = [x for x in lista if x[0] == "tasa de " + elegida_sb011[cuadro]] or lista
        elegida, detalle = None, ""
        for origen, f in lista:
            r = validar(f, objetivo, base, sal_sector if es_sector else sal_entidad, meses,
                        SECTORES_COOP if es_sector else ANOMALAS)
            nj, fj = validar_json(f, objetivo, base, bal_json, SECTORES_COOP, meses) if es_sector else (0, [])
            txt = f"{r.comparados:,} valores en {len(r.unidades)} {'sectores' if es_sector else 'entidades'} ({r.distintos_de_cero:,} ≠ 0)"
            if r.fallas:
                txt += f"; {len(r.fallas)}+ fallas, p. ej. " + "; ".join(r.fallas[:2])
            if r.explicadas:
                txt += "; excluidas por el propio JSON: " + ", ".join(
                    f"{k} {CATEGORIAS[c]} (p. ej. {r.ejemplos[c]})" for c, k in sorted(r.explicadas.items()))
            if r.sin_valor_bd:
                txt += f"; {r.sin_valor_bd} valores publicados ≠ 0 sin valor en la BD (base 0 o sin dato)"
            if es_sector:
                aparte = ("sectores con cooperativas (C3): " + (
                    f"distintos de la BD, como en SFN01 (p. ej. {r.aparte[0]}"
                    + (f"; hasta {100 * r.dif_rel_aparte:.2f} % en el saldo" if r.dif_rel_aparte else "") + ")"
                    if r.aparte else f"{r.comparados_aparte:,} valores iguales a la BD")
                    + f"; fórmula con el propio JSON: {nj:,} valores, "
                    + (f"{len(fj)}+ fallas, p. ej. {fj[0]}" if fj else "0 fallas" if nj else "sin balance para comprobar"))
            else:
                aparte = "OYS: " + (f"{len(r.aparte)}+ diferencias, p. ej. {r.aparte[0]}" if r.aparte
                                    else f"{r.comparados_aparte:,} valores, sin diferencias" if r.comparados_aparte else "sin datos")
            detalle += f"**{origen}**: {txt} · {aparte}. "
            if r.ok and not fj:
                elegida = (origen, f)
                excluidas.update(r.explicadas)
                if cod == "SB011":
                    elegida_sb011[cuadro] = origen
                break
        if elegida:
            aceptadas[(cuadro, g, e, cod)] = elegida[1]
        filas_rep.append(f"| {cuadro} | {e} | `{cod}` | {detalle.strip()} | {'✅ ' + elegida[0] if elegida else '❌ queda JSON'} |")

    # ---- Reporte ----
    rep = ["# Etapa 2b — saldos de depósitos y sus tasas (CAR04 y EFI10)\n",
           f"Generado por `tools/catalogo/generar_formulas_depositos.py`. Meses reales {meses[0]} → {meses[-1]} "
           "(`api.vVentana`); las tasas se comparan desde el mes 13, porque necesitan el saldo de t − 12.\n",
           "**Fórmulas:** el saldo de cada fila es la cuenta de la fila de EFI10 con el mismo texto; \"DEPÓSITOS A CORTO "
           "PLAZO\" (SB011) no es una cuenta: se prueban 2101 + 2102 + 2103 y 21 − 2104 − 2105. Cada tasa es "
           "100 × VARIACION_12 / RETARDO_12 de su saldo, como las tasas ya cargadas.\n",
           "**Validación:** contra los saldos de la BD (`api.ObtenerSaldosEntidades`, `api.ObtenerSaldosAgregado`), con "
           f"tolerancia de redondeo del valor publicado; {len(sal_entidad)} entidades y {len(sal_sector)} sectores. OYS se "
           "informa aparte. En las tasas se excluye solo lo que explica el propio JSON (0 publicado; tasa que contradice "
           "su propia fila de saldo).\n",
           "**Sectores con cooperativas (convención C3).**\n",
           "- **Sin cooperativas** (privado, bancos grandes, medianos y pequeños, mutualistas): CAR04 tiene que coincidir "
           "con la BD sin excepción.\n",
           "- **Con cooperativas** (nacional, popular y solidario, segmentos 1–3): la BD usa todas las COOP y su "
           "`Ifi.Segmento` (docs/informe-sav-a-sql.md §0.2), y no cuadra con el JSON por diseño.\n",
           "  - SFN01 y SFN06, que ya salen de la BD, muestran exactamente la misma diferencia, y el JSON publica en "
           "CAR04 los mismos saldos que en SFN01.\n",
           "  - Ahí la fórmula se comprueba con los balances del propio JSON (`base_balances.json`), y la diferencia con "
           "la BD se informa.\n",
           "- **Al pasar a fórmula,** CAR04 queda igual que SFN01 en la aplicación.\n",
           "**No entran** los flujos (MOP, NUM, USD) ni sus tasas: no salen de los saldos de B11.\n"]
    if fuera:
        rep.append(f"Entidades del mapa sin IFIID en la BD (no se comparan): {', '.join(fuera)}.\n")
    rep.append(f"**Resultado:** {len(aceptadas)} de {len(objetivos)} filas aceptadas.\n")
    rep.append("| Cuadro | Fila | Código (EFI10) | Comparación | Resultado |\n|---|---|---|---|---|")
    rep += filas_rep
    rep.append("\n**\"Sin valor en la BD\":** valores que el JSON publica y la BD deja vacíos porque a esa entidad le falta "
               "en B11 el mes, o el mes de 12 antes (huecos esporádicos, sobre todo en cooperativas chicas). `tasa_21`, "
               "que ya tiene fórmula desde el paso 2, deja vacíos los mismos meses.\n")
    rep.append("\n## Diferencias excluidas por el propio JSON (filas aceptadas)\n")
    rep += [f"- {k:,} valores {CATEGORIAS[c]}." for c, k in sorted(excluidas.items())] or ["- Ninguna."]

    # ---- SQL ----
    def valores_sql(f):
        escala = 1e-6 if f["tipo"] == "SUMA" else 100.0
        opD = f"'{f['opD']}'" if f["tipo"] == "RATIO" else "NULL"
        return f"'{f['tipo']}', {escala!r}, '{f['opN']}', {opD}"

    def q(t):
        return t.replace("'", "''")

    filas_f, filas_t = [], []
    for (cuadro, g, e, cod), f in sorted(aceptadas.items()):
        clave = f"('{cuadro}', N'{q(g)}', N'{q(e)}'"
        filas_f.append(f"{clave}, {valores_sql(f)})")
        for rol in ("N", "D"):
            for c, k in sorted(f.get(rol, {}).items()):
                filas_t.append(f"{clave}, '{rol}', {c}, {float(k)!r})")
    with open(os.path.join(SALIDA, "10_depositos.sql"), "w", encoding="utf-8", newline="\n") as out:
        out.write(PLANTILLA_SQL.format(desde=meses[0], hasta=meses[-1], n=len(aceptadas),
                                       n_car04=sum(1 for k in aceptadas if k[0] == "CAR04"),
                                       n_efi10=sum(1 for k in aceptadas if k[0] == "EFI10"),
                                       filas=",\n".join(filas_f) or "('NINGUNO', N'', N'', 'SUMA', 1.0, 'NIVEL', NULL)",
                                       terminos=",\n".join(filas_t) or "('NINGUNO', N'', N'', 'N', 0, 0.0)"))
    with open(os.path.join(SALIDA, "depositos_reporte.md"), "w", encoding="utf-8", newline="\n") as out:
        out.write("\n".join(rep) + "\n")
    print(f"Aceptadas {len(aceptadas)} de {len(objetivos)} filas.")
    return 0


PLANTILLA_SQL = """/* =====================================================================================
   Fase 3 · 10 — Saldos de depósitos y sus tasas de variación anual (GENERADO)
   Origen: tools/catalogo/generar_formulas_depositos.py · validado con los saldos de la BD, meses {desde} → {hasta}.
   Detalle: db/fase3/depositos_reporte.md
   Requiere 03_operaciones_tiempo.sql (OperacionN / OperacionD).
   {n} filas: {n_car04} de CAR04 (sector; sin código: se identifican por grupo y texto) y {n_efi10} de EFI10.
   - Saldo: SUMA de su cuenta (escala 1e-6); DEPÓSITOS A CORTO PLAZO (SB011) es una suma de cuentas.
   - Tasa: RATIO 100 × VARIACION_12 / RETARDO_12 de su saldo.
   Los flujos (MOP, NUM, USD) siguen en JSON. Idempotente: rehace los términos de cada fila tocada; no crea ni
   borra filas. Solo cambia filas que siguen en JSON o que ya tienen esta misma forma de cálculo.
   Al cambiar la fórmula cambia la firma de esos cuadros: la API los vuelve a precalcular (db/fase4).
   ===================================================================================== */
USE idce_bco_coop;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF COL_LENGTH('dbo.CuadroFila', 'OperacionN') IS NULL
    THROW 50030, N'Falta ejecutar db/fase3/03_operaciones_tiempo.sql.', 1;
GO

BEGIN TRANSACTION;

DECLARE @f TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), Calculo varchar(8), Escala float,
                  OperacionN varchar(16), OperacionD varchar(16));
INSERT INTO @f VALUES
{filas};

DECLARE @t TABLE (CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400), Rol char(1), CuentaID int, Factor float);
INSERT INTO @t VALUES
{terminos};

DECLARE @filas TABLE (CuadroFilaID int PRIMARY KEY, CuadroID varchar(16), Grupo nvarchar(400), Etiqueta nvarchar(400));
INSERT INTO @filas
SELECT cf.CuadroFilaID, cf.CuadroID, f.Grupo, f.Etiqueta
FROM dbo.CuadroFila AS cf
INNER JOIN @f AS f ON f.CuadroID = cf.CuadroID AND f.Grupo = cf.Grupo AND f.Etiqueta = cf.Etiqueta
WHERE cf.Calculo = 'JSON' OR cf.Calculo = f.Calculo;

DELETE t FROM dbo.CuadroFilaTermino AS t INNER JOIN @filas AS x ON x.CuadroFilaID = t.CuadroFilaID;
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, CuentaID, Factor)
SELECT x.CuadroFilaID, t.Rol, 'CUENTA', t.CuentaID, t.Factor
FROM @filas AS x
INNER JOIN @t AS t ON t.CuadroID = x.CuadroID AND t.Grupo = x.Grupo AND t.Etiqueta = x.Etiqueta;
UPDATE cf SET Calculo = f.Calculo, Escala = f.Escala, OperacionN = f.OperacionN, OperacionD = f.OperacionD
FROM dbo.CuadroFila AS cf
INNER JOIN @filas AS x ON x.CuadroFilaID = cf.CuadroFilaID
INNER JOIN @f AS f ON f.CuadroID = x.CuadroID AND f.Grupo = x.Grupo AND f.Etiqueta = x.Etiqueta;

DECLARE @n int = (SELECT COUNT(*) FROM @filas);
PRINT CONCAT(N'Depósitos (CAR04 y EFI10): ', @n, N' filas actualizadas');

COMMIT TRANSACTION;
PRINT N'10_depositos: OK';
GO
"""

if __name__ == "__main__":
    sys.exit(main())
