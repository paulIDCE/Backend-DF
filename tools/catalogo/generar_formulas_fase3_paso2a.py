"""
Fase 3 · paso 2a — filas @<cuenta>A de EFI03, SFN03 y REP01 que quedaron con Calculo = 'JSON'.

    python -P tools/catalogo/generar_formulas_fase3_paso2a.py [--datos <Database>]

En el paso 2 (generar_formulas_fase3_paso2.py) no se pudieron validar: su cuenta no aparece en los balances
del JSON, que eran la base de comparación. Aquí la base son los saldos de la propia BD, leídos con los mismos
procedimientos que usa la API (api.ObtenerSaldosEntidades y api.ObtenerSaldosAgregado), y se comparan con
el valor publicado en el JSON:

    valor_t = ANUALIZADO(cuenta) = saldo_t × 12 / mes(t)   (millones: escala 1e-6)

Validación:
- Entidades: las del mapa del backend (Data/FuenteSql/mapa-entidades.json), resueltas por IFIID y RUC
  como en la API. OYS se informa aparte (anomalía conocida del JSON).
- Sectores: los 10 de dbo.SectorCalculo. Los segmentos 1, 2 y 3 de cooperativas se informan aparte:
  la BD los arma con Ifi.Segmento (convención C3) y el JSON con otra regla (decisión E1 pendiente).
- Meses reales de la BD (api.vVentana); las proyecciones del JSON no se comparan.
- Tolerancia: redondeo del valor publicado (2 o 4 decimales). Los saldos de la BD son exactos.
- Se acepta una fila solo si no falla en ninguna unidad (salvo las informadas aparte).

Salida:
  db/fase3/09_anualizados_bd.sql         UPDATE idempotente (requiere 03_operaciones_tiempo.sql)
  db/fase3/anualizados_bd_reporte.md     comparación por fila y por qué se acepta o no

La cadena de conexión sale de appsettings.json (DefaultConnection) y nunca se imprime. Requiere numpy y pyodbc.
"""
from __future__ import annotations

import argparse
import collections
import json
import os
import re
import sys

import numpy as np
import pyodbc

sys.path.insert(0, os.path.dirname(__file__))
from generar_formulas_fase3 import ANOMALAS, DATOS_DEF, RAIZ, SALIDA, leer  # noqa: E402

CUADROS = ("EFI03", "SFN03", "REP01")
RE_ANUALIZADO = re.compile(r"^@(\d+)A$")
RE_MES = re.compile(r"^\d{4}-\d{2}$")
APPSETTINGS = os.path.join(RAIZ, "BackendDF", "src", "BackendDF", "appsettings.json")
MAPA = os.path.join(RAIZ, "BackendDF", "src", "BackendDF", "Data", "FuenteSql", "mapa-entidades.json")
# Sectores cuyo armado difiere a propósito entre la BD (C3: Ifi.Segmento) y el JSON (decisión E1).
SECTORES_C3 = {"Coop. Segmento 1", "Coop. Segmento 2", "Coop. Segmento 3"}


# =============================================================================================
# BD
# =============================================================================================

def conectar():
    """Conexión con la cadena DefaultConnection del backend (no se imprime)."""
    texto = open(APPSETTINGS, encoding="utf-8").read()
    cadena = re.search(r'"DefaultConnection"\s*:\s*"([^"]+)"', texto).group(1)
    kv = {k.strip().lower(): v.strip() for k, v in (p.split("=", 1) for p in cadena.split(";") if "=" in p)}
    partes = ["DRIVER={ODBC Driver 17 for SQL Server}", f"SERVER={kv.get('server') or kv.get('data source')}",
              f"DATABASE={kv.get('database') or kv.get('initial catalog')}", "TrustServerCertificate=yes"]
    usuario = kv.get("user id") or kv.get("uid") or kv.get("user")
    if usuario:
        partes += [f"UID={usuario}", "PWD={" + (kv.get("password") or kv.get("pwd") or "").replace("}", "}}") + "}"]
    else:
        partes.append("Trusted_Connection=yes")
    return pyodbc.connect(";".join(partes), timeout=15)


def ventana(cx):
    desde, hasta = cx.cursor().execute("SELECT Desde, Hasta FROM api.vVentana").fetchone()
    meses, (y, m) = [], (int(desde[:4]), int(desde[5:7]))
    while f"{y}-{m:02d}" <= hasta:
        meses.append(f"{y}-{m:02d}")
        y, m = (y + 1, 1) if m == 12 else (y, m + 1)
    return meses


def filas_pendientes(cx):
    """(cuadro, idsub, código) → cuenta, de las filas @<cuenta>A que siguen en JSON."""
    sql = ("SELECT CuadroID, IdSub, Codigo FROM dbo.CuadroFila "
           "WHERE CuadroID IN ('EFI03', 'SFN03', 'REP01') AND Calculo = 'JSON' AND Codigo LIKE '@%A'")
    salida = {}
    for cuadro, idsub, codigo in cx.cursor().execute(sql).fetchall():
        if (m := RE_ANUALIZADO.match(codigo or "")):
            salida[(cuadro, idsub or "", codigo)] = int(m.group(1))
    return salida


def entidades(cx):
    """archivo JSON → IFIID, como MapaEntidades.Resolver: IFIID con el mismo RUC; si no, por RUC; si no, fuera."""
    ifis = cx.cursor().execute("SELECT IFIID, LTRIM(RTRIM(Ruc)) FROM dbo.Ifi").fetchall()
    por_id = {i: r for i, r in ifis}
    por_ruc = {r: i for i, r in ifis}
    salida, fuera = {}, []
    for e in leer(MAPA)["entidades"]:
        ruc = str(e.get("ruc", "")).strip()
        if por_id.get(e.get("ifiId")) == ruc:
            salida[e["archivo"]] = e["ifiId"]
        elif ruc in por_ruc:
            salida[e["archivo"]] = por_ruc[ruc]
        else:
            fuera.append(e["archivo"])
    return salida, fuera


def saldos_entidades(cx, ifis, cuentas, idx):
    """IFIID → cuenta → serie (USD) en el eje de la ventana; NaN = sin fila en la BD."""
    cur = cx.cursor()
    cur.execute("EXEC api.ObtenerSaldosEntidades @IFIIDs = ?, @Cuentas = ?",
                ",".join(map(str, sorted(set(ifis)))), ",".join(map(str, sorted(cuentas))))
    salida = collections.defaultdict(dict)
    for ifi, cuenta, periodo, saldo, *_ in cur.fetchall():
        i = idx.get(periodo)
        if i is None:
            continue
        s = salida[ifi].setdefault(int(cuenta), np.full(len(idx), np.nan))
        s[i] = np.nan if saldo is None else float(saldo)
    return salida


def saldos_sectores(cx, cuentas, idx):
    """Filtro del sector → cuenta → serie (USD), con api.ObtenerSaldosAgregado y dbo.SectorCalculo."""
    cur = cx.cursor()
    sectores = cur.execute("SELECT Filtro, TiposEntidad, Segmentos FROM dbo.SectorCalculo ORDER BY SectorID").fetchall()
    salida = {}
    for filtro, tipos, segmentos in sectores:
        cur.execute("EXEC api.ObtenerSaldosAgregado @TiposEntidad = ?, @Segmentos = ?, @Cuentas = ?",
                    tipos, segmentos, ",".join(map(str, sorted(cuentas))))
        por_cuenta = {}
        for cuenta, periodo, saldo, *_ in cur.fetchall():   # Cuenta, Periodo, Saldo, Entidades
            i = idx.get(periodo)
            if i is None:
                continue
            s = por_cuenta.setdefault(int(cuenta), np.full(len(idx), np.nan))
            s[i] = np.nan if saldo is None else float(saldo)
        salida[filtro] = por_cuenta
    return salida


# =============================================================================================
# JSON
# =============================================================================================

def publicados(datos, claves, idx):
    """(cuadro, idsub, código) → unidad → serie publicada en la ventana (millones)."""
    def serie(x):
        s = np.full(len(idx), np.nan)
        for k, v in x.items():
            if RE_MES.match(k) and k in idx and isinstance(v, (int, float)):
                s[idx[k]] = float(v)
        return s

    objetivo = {(c, i, k) for (c, i, k) in claves}
    salida = collections.defaultdict(dict)

    def tomar(unidad, filas, cuadros):
        for x in filas:
            clave = (x.get("Cuadro"), x.get("ID") or "", x.get("CUC"))
            if clave[0] in cuadros and clave in objetivo:
                salida[clave].setdefault(unidad, serie(x))

    lista = [e["archivo"] for e in leer(os.path.join(datos, "entidades_lista.json"))]
    for n, a in enumerate(lista, 1):
        for carpeta, cuadro in (("entidades", "EFI03"), ("reportes", "REP01")):
            ruta = os.path.join(datos, carpeta, a + ".json")
            if os.path.exists(ruta):
                tomar(a, leer(ruta), {cuadro})
        if n % 50 == 0:
            print(f"  JSON: {n}/{len(lista)} entidades", file=sys.stderr, flush=True)
    por_filtro = collections.defaultdict(list)
    for x in leer(os.path.join(datos, "base_estru_sistema.json")):
        por_filtro[x.get("Filtro")].append(x)
    for filtro, xs in por_filtro.items():
        tomar(filtro, xs, {"SFN03"})
    return salida


# =============================================================================================
# Validación
# =============================================================================================

def decimales(y):
    v = y[np.isfinite(y)]
    return 2 if len(v) and np.all(np.abs(v * 100 - np.round(v * 100)) < 1e-6) else 4


class Resultado:
    def __init__(self):
        self.comparados = self.distintos_de_cero = self.comparados_aparte = 0
        self.unidades = set()
        self.fallas, self.aparte, self.sin_bd = [], [], set()

    @property
    def ok(self):
        return self.comparados > 0 and not self.fallas


def validar(cuenta, objetivo, saldos_por_unidad, mes, aparte):
    """Compara el valor publicado con ANUALIZADO(cuenta) / 1e6 en cada unidad y mes con dato en los dos lados."""
    r = Resultado()
    for u, y in sorted(objetivo.items()):
        sal = saldos_por_unidad.get(u)
        if sal is None:
            r.sin_bd.add(u)
            continue
        s = sal.get(cuenta)
        if s is None:
            s = np.full(len(mes), np.nan)
        p = s * 12.0 / mes / 1e6
        tol = 0.5 * 10.0 ** -decimales(y) + 1e-6 * np.abs(y) + 1e-9
        m = np.isfinite(y) & np.isfinite(p)
        malos = np.flatnonzero(m & ~(np.abs(p - y) <= tol))
        destino = r.aparte if u in aparte else r.fallas
        if u in aparte:
            r.comparados_aparte += int(m.sum())
        else:
            r.comparados += int(m.sum())
            r.distintos_de_cero += int((m & (y != 0)).sum())
            if m.any():
                r.unidades.add(u)
        for i in malos[:3]:
            destino.append((u, int(i), float(y[i]), round(float(p[i]), 6)))
    return r


def ejemplo(f, meses):
    u, i, y, p = f
    return f"{u} {meses[i]}: publicado {y:g}, BD {p:g}"


# =============================================================================================

def main():
    a = argparse.ArgumentParser()
    a.add_argument("--datos", default=DATOS_DEF)
    args = a.parse_args()

    cx = conectar()
    meses = ventana(cx)
    idx = {m: i for i, m in enumerate(meses)}
    mes = np.array([int(m[5:7]) for m in meses], dtype=float)
    pendientes = filas_pendientes(cx)
    cuentas = sorted(set(pendientes.values()))
    print(f"Ventana {meses[0]}..{meses[-1]}; {len(pendientes)} filas pendientes, {len(cuentas)} cuentas.", file=sys.stderr)

    mapa, fuera = entidades(cx)
    por_ifi = saldos_entidades(cx, mapa.values(), cuentas, idx)
    sal_entidad = {archivo: por_ifi.get(ifi, {}) for archivo, ifi in mapa.items()}
    sal_sector = saldos_sectores(cx, cuentas, idx)
    print(f"Saldos de la BD: {len(sal_entidad)} entidades, {len(sal_sector)} sectores.", file=sys.stderr)
    objetivos = publicados(args.datos, pendientes, idx)

    aceptadas, filas_rep = {}, []
    for clave in sorted(pendientes, key=lambda k: (k[0], pendientes[k])):
        cuadro, idsub, codigo = clave
        cuenta = pendientes[clave]
        es_sector = cuadro == "SFN03"
        r = validar(cuenta, objetivos.get(clave, {}), sal_sector if es_sector else sal_entidad, mes,
                    SECTORES_C3 if es_sector else ANOMALAS)
        if r.ok:
            aceptadas[clave] = cuenta
        detalle = f"{r.comparados:,} valores en {len(r.unidades)} {'sectores' if es_sector else 'entidades'} ({r.distintos_de_cero:,} ≠ 0)"
        if r.fallas:
            detalle += f"; {len(r.fallas)}+ fallas, p. ej. " + "; ".join(ejemplo(f, meses) for f in r.fallas[:2])
        aparte = ("C3 (segmentos 1–3)" if es_sector else "OYS")
        aparte_txt = (f"{len(r.aparte)}+ diferencias, p. ej. {ejemplo(r.aparte[0], meses)}" if r.aparte
                      else f"{r.comparados_aparte:,} valores, sin diferencias" if r.comparados_aparte else "sin datos")
        filas_rep.append(f"| {cuadro} | `{codigo}` | ANUALIZADO({cuenta}) | {detalle} | {aparte}: {aparte_txt} | "
                         f"{'✅' if r.ok else '❌ queda JSON'} |")

    # ---- Reporte ----
    rep = ["# Fase 3 · paso 2a — anualizados validados con los saldos de la BD\n",
           f"Generado por `tools/catalogo/generar_formulas_fase3_paso2a.py`. Meses reales {meses[0]} → {meses[-1]} "
           "(`api.vVentana`); las proyecciones del JSON no se comparan.\n",
           "**Por qué un paso aparte:** en el paso 2 estas filas quedaron en JSON porque su cuenta no aparece en los "
           "balances del JSON, que eran la base de comparación. Aquí la base son los saldos de la BD, leídos con los "
           "mismos procedimientos que usa la API, y la fórmula es la misma de los anualizados ya cargados: "
           "`saldo × 12 / mes`, en millones.\n",
           "**Tolerancia:** el redondeo del valor publicado (2 o 4 decimales). Los saldos de la BD son exactos.\n",
           f"**Unidades:** {len(sal_entidad)} entidades del mapa del backend y los {len(sal_sector)} sectores de "
           "`dbo.SectorCalculo`. Se informan aparte, sin rechazar la fila, OYS (anomalía conocida del JSON) y los "
           "segmentos 1–3 de cooperativas (la BD los arma con `Ifi.Segmento`, convención C3).\n"]
    if fuera:
        rep.append(f"Entidades del mapa sin IFIID en la BD (no se comparan): {', '.join(fuera)}.\n")
    rep.append(f"**Resultado:** {len(aceptadas)} de {len(pendientes)} filas aceptadas.\n")
    rep.append("| Cuadro | Código | Fórmula | Comparación | Aparte | Resultado |\n|---|---|---|---|---|---|")
    rep += filas_rep
    rep.append("")
    rep.append("**Muchas series son casi todo ceros:** son comisiones y cuentas que pocas entidades usan. Un 0 publicado "
               "que la BD también da como 0 cuenta como coincidencia; la columna \"≠ 0\" dice cuántos valores no nulos se "
               "compararon.\n")

    # ---- SQL ----
    filas_sql = ",\n".join(f"('{c}', N'{i}', '{k}', {cuenta})" for (c, i, k), cuenta in sorted(aceptadas.items()))
    with open(os.path.join(SALIDA, "09_anualizados_bd.sql"), "w", encoding="utf-8", newline="\n") as out:
        out.write(PLANTILLA_SQL.format(desde=meses[0], hasta=meses[-1], n=len(aceptadas),
                                       filas=filas_sql or "('NINGUNO', N'', 'NINGUNO', 0)"))
    with open(os.path.join(SALIDA, "anualizados_bd_reporte.md"), "w", encoding="utf-8", newline="\n") as out:
        out.write("\n".join(rep) + "\n")
    print(f"Aceptadas {len(aceptadas)} de {len(pendientes)} filas.")
    return 0


PLANTILLA_SQL = """/* =====================================================================================
   Fase 3 · 09 — Anualizados @<cuenta>A validados con los saldos de la BD (GENERADO)
   Origen: tools/catalogo/generar_formulas_fase3_paso2a.py · validado con meses reales {desde} → {hasta}.
   Detalle: db/fase3/anualizados_bd_reporte.md
   Requiere 03_operaciones_tiempo.sql (OperacionN). La misma fórmula que los anualizados del paso 2:
   SUMA de la cuenta con OperacionN = 'ANUALIZADO' (saldo × 12 / mes) y escala 1e-6 (millones).
   {n} filas de EFI03, SFN03 y REP01. Idempotente: rehace los términos de cada fila tocada; no crea ni borra
   filas. Solo cambia filas que siguen en JSON o que ya tienen esta misma fórmula.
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

DECLARE @f TABLE (CuadroID varchar(16), IdSub nvarchar(80), Codigo varchar(64), CuentaID int);
INSERT INTO @f VALUES
{filas};

DECLARE @filas TABLE (CuadroFilaID int PRIMARY KEY, CuentaID int NOT NULL);
INSERT INTO @filas (CuadroFilaID, CuentaID)
SELECT cf.CuadroFilaID, f.CuentaID
FROM dbo.CuadroFila AS cf
INNER JOIN @f AS f ON f.CuadroID = cf.CuadroID AND f.IdSub = cf.IdSub AND f.Codigo = cf.Codigo
WHERE cf.Calculo = 'JSON' OR (cf.Calculo = 'SUMA' AND cf.OperacionN = 'ANUALIZADO');

DELETE t FROM dbo.CuadroFilaTermino AS t INNER JOIN @filas AS x ON x.CuadroFilaID = t.CuadroFilaID;
INSERT INTO dbo.CuadroFilaTermino (CuadroFilaID, Rol, Fuente, CuentaID, Factor)
SELECT CuadroFilaID, 'N', 'CUENTA', CuentaID, 1 FROM @filas;
UPDATE cf SET Calculo = 'SUMA', Escala = 1e-6, OperacionN = 'ANUALIZADO', OperacionD = NULL
FROM dbo.CuadroFila AS cf
INNER JOIN @filas AS x ON x.CuadroFilaID = cf.CuadroFilaID;

DECLARE @n int = (SELECT COUNT(*) FROM @filas);
PRINT CONCAT(N'Anualizados con saldos de la BD: ', @n, N' filas → SUMA ANUALIZADO');

COMMIT TRANSACTION;
PRINT N'09_anualizados_bd: OK';
GO
"""

if __name__ == "__main__":
    sys.exit(main())
