"""
Mide el tiempo de respuesta de la API, para comparar la ruta "solo JSON" con la ruta que lee de la BD.

    python tools/rendimiento/medir_api.py medir --base http://localhost:5101 --ruta json    --salida docs/rendimiento/json.csv
    python tools/rendimiento/medir_api.py medir --base http://localhost:5102 --ruta hibrida --salida docs/rendimiento/hibrida.csv
    python tools/rendimiento/medir_api.py comparar docs/rendimiento/json.csv docs/rendimiento/hibrida.csv --salida docs/rendimiento/linea-base.md
    python tools/rendimiento/medir_api.py comparar json-a.csv hibrida.csv --ruido json-b.csv --salida etapa.md

Con --ruido (una segunda medición de solo JSON, con la API recién arrancada) el margen de cada cuadro incluye la
diferencia entre las dos corridas JSON: es el ruido propio de la máquina para ese cuadro.

Cómo mide (igual en las dos rutas, con la misma lista de peticiones):
- Espera a que /api/health diga Healthy. En la ruta híbrida pide además un reporte, que espera la precarga de
  REP01, y lo descarta. Así se mide el estado estable que ve un usuario, no el arranque.
- Pide cada cuadro no macro con todos sus parámetros: 30 entidades fijas, repartidas entre tipos, en los cuadros
  por entidad; los 10 sectores en los de sistema; las tres vistas de los balances; crédito "total" en cartera.
  Suma /entidades/{id}/reporte, /rankings y /sistema/series.
- Recorre la lista dos veces. La primera vuelta es "frío": cada combinación de cuadro y entidad o sector se pide por
  primera vez. La segunda es "caliente": lo mismo, ya en caché. Se recorre cuadro por cuadro, como un usuario que
  revisa varios cuadros de una entidad, y el JSON se beneficia de que un mismo archivo sirve a varios cuadros.
- Sin If-None-Match: no se mide la caché HTTP (304). Con Accept-Encoding gzip, como un navegador.
- El tiempo incluye la descarga completa del cuerpo. La API debe correr en Development (sin token).

Requiere solo la biblioteca estándar.
"""
from __future__ import annotations

import argparse
import csv
import gzip
import json
import math
import statistics
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict

TIPOS_ENTIDAD = {"entidad", "balancesEntidad", "carteraEntidad"}
TIPOS_SECTOR = {"sistema", "balances", "cartera"}
CAMPOS = ["ruta", "fase", "orden", "grupo", "cuadro", "tipo", "unidad", "vista", "estado", "ms", "bytes", "fuente", "filas"]


# =============================================================================================
# HTTP
# =============================================================================================

def pedir(base: str, ruta: str, params: dict | None = None, timeout: float = 180.0):
    """GET y devuelve (estado, milisegundos, bytes recibidos, cuerpo JSON o None)."""
    url = base.rstrip("/") + ruta
    if params:
        url += "?" + urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    req = urllib.request.Request(url, headers={"Accept": "application/json", "Accept-Encoding": "gzip"})
    inicio = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            crudo = r.read()
            estado, codificacion = r.status, r.headers.get("Content-Encoding", "")
    except urllib.error.HTTPError as e:
        crudo, estado, codificacion = e.read(), e.code, e.headers.get("Content-Encoding", "")
    ms = (time.perf_counter() - inicio) * 1000.0
    try:
        texto = gzip.decompress(crudo) if codificacion == "gzip" else crudo
        cuerpo = json.loads(texto) if texto else None
    except (OSError, ValueError):
        cuerpo = None
    return estado, ms, len(crudo), cuerpo


def datos(cuerpo):
    """Desarma el sobre { success, data } de la API."""
    return cuerpo.get("data", cuerpo) if isinstance(cuerpo, dict) else cuerpo


def esperar_meta(base: str, texto: str, segundos: int = 600) -> None:
    """Espera a que /api/meta incluya el texto en sus advertencias (p. ej. la carga precalculada)."""
    limite = time.time() + segundos
    while time.time() < limite:
        _, _, _, cuerpo = pedir(base, "/api/meta", timeout=60)
        if any(texto in a for a in (datos(cuerpo) or {}).get("advertencias", [])):
            return
        time.sleep(3)
    sys.exit(f"/api/meta de {base} no informó '{texto}' en {segundos} s.")


def esperar_lista(base: str, segundos: int = 900) -> None:
    limite = time.time() + segundos
    ultimo = None
    while time.time() < limite:
        try:
            _, _, _, cuerpo = pedir(base, "/api/health", timeout=10)
            ultimo = (cuerpo or {}).get("status")
            if ultimo == "Healthy":
                return
        except (urllib.error.URLError, ConnectionError, TimeoutError):
            ultimo = "sin conexión"
        time.sleep(2)
    sys.exit(f"La API en {base} no quedó Healthy (último estado: {ultimo}).")


# =============================================================================================
# Lista de peticiones
# =============================================================================================

def elegir_entidades(entidades: list[dict], cantidad: int) -> list[dict]:
    """Muestra fija y repartida: mismo orden alfabético, pasos regulares, con bancos, cooperativas y mutualistas."""
    orden = sorted(entidades, key=lambda e: e["id"])
    if len(orden) <= cantidad:
        return orden
    paso = len(orden) / cantidad
    elegidas = [orden[int(i * paso)] for i in range(cantidad)]
    for tipo in ("banco", "cooperativa", "mutualista"):
        if not any(e.get("tipo") == tipo for e in elegidas):
            candidata = next((e for e in orden if e.get("tipo") == tipo), None)
            if candidata:
                elegidas[-1] = candidata
    return elegidas


def armar_peticiones(base: str, cantidad: int) -> list[dict]:
    _, _, _, c = pedir(base, "/api/catalogos")
    catalogos = datos(c)
    _, _, _, c = pedir(base, "/api/entidades")
    entidades = elegir_entidades(datos(c), cantidad)
    _, _, _, c = pedir(base, "/api/cuadros")
    cuadros = [q for q in datos(c) if q["tipo"] != "macro"]
    _, _, _, c = pedir(base, "/api/meta")
    corte = (datos(c) or {}).get("ultimoCorteComun")

    sectores = [s["id"] for s in catalogos["sectores"]]
    analisis = [a["id"] for a in catalogos["analisis"]]
    creditos = [x["id"] for x in catalogos["creditos"]]
    credito = "total" if "total" in creditos else creditos[0]

    lista: list[dict] = []
    for q in sorted(cuadros, key=lambda q: q["id"]):
        vistas = analisis if q["tipo"] in ("balances", "balancesEntidad") else [None]
        for vista in vistas:
            if q["tipo"] in TIPOS_ENTIDAD:
                for e in entidades:
                    if q["tipo"] == "balancesEntidad" and not e.get("tieneBalance"):
                        continue
                    p = {"entidad": e["id"], "analisis": vista}
                    if q["tipo"] == "carteraEntidad":
                        p["credito"] = credito
                    lista.append(dict(grupo="cuadro", cuadro=q["id"], tipo=q["tipo"], unidad=e["id"], vista=vista or "",
                                      ruta=f"/api/cuadros/{q['id']}", params=p))
            elif q["tipo"] in TIPOS_SECTOR:
                for s in sectores:
                    p = {"sector": s, "analisis": vista}
                    if q["tipo"] == "cartera":
                        p["credito"] = credito
                    lista.append(dict(grupo="cuadro", cuadro=q["id"], tipo=q["tipo"], unidad=s, vista=vista or "",
                                      ruta=f"/api/cuadros/{q['id']}", params=p))
    for e in entidades:
        lista.append(dict(grupo="reporte", cuadro="REP01", tipo="reporte", unidad=e["id"], vista="",
                          ruta=f"/api/entidades/{e['id']}/reporte", params={}))
    if corte:
        for cuenta in ("@1", "@14", "@2"):
            lista.append(dict(grupo="ranking", cuadro="RANKING", tipo="ranking", unidad=cuenta, vista="todas",
                              ruta="/api/rankings", params={"cuenta": cuenta, "fecha": corte, "agrupacion": "todas"}))
    lista.append(dict(grupo="series", cuadro="SISTEMA", tipo="series", unidad="10 sectores", vista="",
                      ruta="/api/sistema/series", params={"codigos": "@1,@2,@3,Gan_Eje"}))
    return lista


# =============================================================================================
# Medición
# =============================================================================================

def medir(args) -> None:
    esperar_lista(args.base)
    if args.esperar_meta:
        esperar_meta(args.base, args.esperar_meta)
        time.sleep(10)   # la precarga de sectores corre en segundo plano después de adoptar la carga
    lista = armar_peticiones(args.base, args.entidades)
    print(f"{len(lista)} peticiones por vuelta", file=sys.stderr, flush=True)

    # Estado estable: en la ruta híbrida esto espera la precarga de REP01. No se mide.
    primera = next((p for p in lista if p["grupo"] == "reporte"), None)
    if primera:
        pedir(args.base, primera["ruta"], primera["params"])

    filas = []
    for fase in ("frio", "caliente"):
        for orden, p in enumerate(lista):
            estado, ms, tam, cuerpo = pedir(args.base, p["ruta"], p["params"])
            d = datos(cuerpo) if isinstance(cuerpo, dict) else None
            fuente = d.get("fuenteDatos") if isinstance(d, dict) else None
            n = len(d.get("filas") or d.get("cuentas") or []) if isinstance(d, dict) else ""
            filas.append(dict(ruta=args.ruta, fase=fase, orden=orden, grupo=p["grupo"], cuadro=p["cuadro"], tipo=p["tipo"],
                              unidad=p["unidad"], vista=p["vista"], estado=estado, ms=f"{ms:.2f}", bytes=tam,
                              fuente=fuente or "", filas=n))
            if (orden + 1) % 100 == 0:
                print(f"  {fase}: {orden + 1}/{len(lista)}", file=sys.stderr, flush=True)

    with open(args.salida, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=CAMPOS)
        w.writeheader()
        w.writerows(filas)
    errores = sum(1 for x in filas if str(x["estado"]) != "200")
    print(f"Listo: {len(filas)} mediciones en {args.salida} ({errores} con estado distinto de 200)", file=sys.stderr)


# =============================================================================================
# Comparación
# =============================================================================================

def percentil(valores: list[float], p: float) -> float:
    """Percentil con interpolación lineal (p entre 0 y 100)."""
    v = sorted(valores)
    if not v:
        return math.nan
    k = (len(v) - 1) * p / 100.0
    i, j = math.floor(k), math.ceil(k)
    return v[i] if i == j else v[i] + (v[j] - v[i]) * (k - i)


def leer(ruta: str) -> list[dict]:
    with open(ruta, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def resumir(filas: list[dict]) -> dict:
    """(clave del cuadro, fase) → {p50, p95, n, errores, fuente}. La clave une cuadro y vista (EFI06 saldo...)."""
    grupos = defaultdict(list)
    fuentes = defaultdict(set)
    errores = defaultdict(int)
    for x in filas:
        clave = x["cuadro"] + (f" {x['vista']}" if x["vista"] and x["grupo"] == "cuadro" else "")
        if x["estado"] != "200":
            errores[(clave, x["fase"])] += 1
            continue
        grupos[(clave, x["fase"])].append(float(x["ms"]))
        if x["fuente"]:
            fuentes[clave].add(x["fuente"])
    return {k: dict(p50=percentil(v, 50), p95=percentil(v, 95), n=len(v), errores=errores[k],
                    fuente="/".join(sorted(fuentes[k[0]])) or "-") for k, v in grupos.items()}


def pasa(base: float, nuevo: float, ruido: float = 0.0) -> bool:
    """Igual o más rápido, con margen de ruido de medición: +10 %, +2 ms o el ruido medido del cuadro (el mayor)."""
    return nuevo - base <= max(base * 0.10, 2.0, ruido)


def comparar(args) -> None:
    a, b = resumir(leer(args.json)), resumir(leer(args.hibrida))
    r = resumir(leer(args.ruido)) if args.ruido else {}
    claves = sorted({k for k, _ in a} | {k for k, _ in b})

    def ruido(k, f, m):
        x, y = a.get((k, f)), r.get((k, f))
        return abs(x[m] - y[m]) if x and y else 0.0

    def fmt(v):
        return "—" if v is None or (isinstance(v, float) and math.isnan(v)) else f"{v:,.0f}".replace(",", " ")

    def val(r, k, f, m):
        x = r.get((k, f))
        return x[m] if x else None

    lineas = [
        "| Cuadro | Fuente en híbrida | JSON p95 frío | Híbrida p95 frío | JSON p50 caliente | Híbrida p50 caliente | Ruido frío / caliente | ¿Pasa? |",
        "|---|---|---:|---:|---:|---:|---:|---|",
    ]
    no_pasan = []
    for k in claves:
        jf, hf = val(a, k, "frio", "p95"), val(b, k, "frio", "p95")
        jc, hc = val(a, k, "caliente", "p50"), val(b, k, "caliente", "p50")
        fuente = (b.get((k, "frio")) or {}).get("fuente", "-")
        rf, rc = ruido(k, "frio", "p95"), ruido(k, "caliente", "p50")
        ok = None if None in (jf, hf, jc, hc) else (pasa(jf, hf, rf) and pasa(jc, hc, rc))
        marca = "—" if ok is None else ("✅" if ok else "❌")
        if ok is False:
            no_pasan.append(k)
        lineas.append(f"| {k} | {fuente} | {fmt(jf)} | {fmt(hf)} | {fmt(jc)} | {fmt(hc)} | {fmt(rf)} / {fmt(rc)} | {marca} |")

    total = sum(1 for k in claves if (k, "frio") in a and (k, "frio") in b)

    # Totales por vuelta: no dependen del orden (en frío, el primer cuadro que toca una entidad paga la
    # lectura de su archivo JSON; el total reparte ese costo igual en las dos rutas).
    def totales(ruta_csv):
        t = defaultdict(float)
        for x in leer(ruta_csv):
            alcance = "entidad" if x["tipo"] in TIPOS_ENTIDAD or x["grupo"] == "reporte" else "sector y otros"
            t[(alcance, x["fase"])] += float(x["ms"])
            t[("todo", x["fase"])] += float(x["ms"])
        return t

    ta, tb = totales(args.json), totales(args.hibrida)
    tr = totales(args.ruido) if args.ruido else None
    lineas_tot = ["| Peticiones | Fase | Solo JSON (s) | Híbrida (s) | Híbrida / JSON |" + (" Solo JSON, 2.ª corrida (s) |" if tr else ""),
                  "|---|---|---:|---:|---:|" + ("---:|" if tr else "")]
    for alcance in ("entidad", "sector y otros", "todo"):
        for fase in ("frio", "caliente"):
            x, y = ta.get((alcance, fase), 0) / 1000, tb.get((alcance, fase), 0) / 1000
            extra = f" {tr.get((alcance, fase), 0) / 1000:,.1f} |" if tr else ""
            lineas_tot.append(f"| {alcance} | {fase} | {x:,.1f} | {y:,.1f} | {y / x if x else math.nan:.2f} |{extra}")

    texto = [
        f"Tiempos en milisegundos. Pasa = la ruta híbrida es igual o más rápida que la de solo JSON, en p95 en frío y en "
        f"p50 en caliente, con margen de ruido de +10 %, +2 ms" + (" o el ruido medido del cuadro (diferencia entre dos corridas "
        f"de solo JSON), el mayor." if args.ruido else "."),
        "",
        f"**{total - len(no_pasan)} de {total} pasan.** No pasan: {', '.join(no_pasan) if no_pasan else 'ninguno'}.",
        "",
        "### Tiempo total de cada vuelta",
        "",
        *lineas_tot,
        "",
        "### Por cuadro",
        "",
        *lineas,
    ]
    salida = "\n".join(texto) + "\n"
    if args.salida:
        with open(args.salida, "w", encoding="utf-8") as f:
            f.write(salida)
    print(salida)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="accion", required=True)

    m = sub.add_parser("medir", help="Mide una instancia de la API y guarda un CSV")
    m.add_argument("--base", required=True, help="URL de la API, p. ej. http://localhost:5101")
    m.add_argument("--ruta", required=True, help="Etiqueta de la ruta medida: json, hibrida…")
    m.add_argument("--salida", required=True, help="CSV de salida")
    m.add_argument("--entidades", type=int, default=30, help="Entidades distintas por cuadro (30)")
    m.add_argument("--esperar-meta", help="Antes de medir, esperar a que /api/meta informe este texto (p. ej. 'cuadros ya calculados')")
    m.set_defaults(fn=medir)

    c = sub.add_parser("comparar", help="Compara dos mediciones y escribe una tabla Markdown")
    c.add_argument("json", help="CSV de la ruta solo JSON (referencia)")
    c.add_argument("hibrida", help="CSV de la ruta con BD")
    c.add_argument("--ruido", help="Segundo CSV de solo JSON: su diferencia con el primero es el margen de ruido de cada cuadro")
    c.add_argument("--salida", help="Archivo Markdown de salida")
    c.set_defaults(fn=comparar)

    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
