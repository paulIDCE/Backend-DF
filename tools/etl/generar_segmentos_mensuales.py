"""Genera db/fase5/02_segmentos_historicos.sql: el segmento de cada entidad en cada mes, leído del .sav.

Reglas (las mismas que aplica dbo.sp_etl_bce_v2, la carga mensual desde la fase 5, script 03):
- Cooperativas: la columna `segmento` del mes (S1…S5 → 1…5, Origen SAV). Si trae otra cosa (en
  2026 hay valores como 'CA' o vacíos), se usa el último segmento válido de la cooperativa en toda la
  historia del .sav (Origen ARRASTRE). Si nunca tuvo uno válido, no se genera fila y queda el de Ifi.
- Bancos privados: `Tamaño` del mes (Grande 1, Mediano 2, Pequeño 3; otro 0).
- Mutualistas y banca pública: 0.

Además escribe db/fase5/segmentos_historicos_reporte.md con los arrastres, los cambios de segmento y
el activo de Coop. Segmento 1/2/3 por mes comparado con el JSON publicado.

Uso:
    python -P tools/etl/generar_segmentos_mensuales.py [--sav RUTA] [--desde 2024-01]
"""
from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import re
import sys
from dataclasses import dataclass

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from leer_sav import ArchivoSav, fecha_spss  # noqa: E402

RAIZ = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SAV_PREDETERMINADO = os.path.join(os.path.dirname(RAIZ), "df_sistema", "df_sistema.sav")
JSON_SISTEMA = os.path.join(RAIZ, "BackendDF", "src", "BackendDF", "Database", "base_estru_sistema.json")
SALIDA_SQL = os.path.join(RAIZ, "db", "fase5", "02_segmentos_historicos.sql")
SALIDA_MD = os.path.join(RAIZ, "db", "fase5", "segmentos_historicos_reporte.md")

FECHA_BASE = dt.date(1950, 1, 1)          # dbo.fn_fechaid: DATEDIFF(day, '19500101', fecha)
VALIDO = re.compile(r"S([1-5])")
LOTE = 1000                                # máximo de filas de un INSERT … VALUES


def fin_de_mes(mes: str) -> dt.date:
    a, m = int(mes[:4]), int(mes[5:7])
    siguiente = dt.date(a + (m == 12), m % 12 + 1, 1)
    return siguiente - dt.timedelta(days=1)


def fecha_id(mes: str) -> int:
    return (fin_de_mes(mes) - FECHA_BASE).days


def segmento_bp(tamano: str | None) -> int:
    t = (tamano or "").strip().lower()
    for prefijo, seg in (("banco privado grande", 1), ("banco privado mediano", 2), ("banco privado peque", 3)):
        if t.startswith(prefijo):
            return seg
    return 0


def segmento_tamano_coop(tamano: str | None) -> int:
    """La convención anterior (C3): 'Segmento N' de Tamaño; es lo que hoy tiene Ifi.Segmento."""
    m = re.fullmatch(r"Segmento ([1-5])", (tamano or "").strip())
    return int(m.group(1)) if m else 0


def entero(x) -> int:
    try:
        return int(float(x))
    except (TypeError, ValueError):
        return 0


@dataclass
class Fila:
    ruc: str
    mes: str
    tipo: str
    segmento_sav: str | None
    tamano: str | None
    cod_tamano: int
    nombre: str | None
    activo: float | None


@dataclass
class Salida:
    ruc: str
    mes: str
    segmento: int
    origen: str


def leer(ruta: str) -> tuple[list[Fila], int, int]:
    sav = ArchivoSav(ruta)
    tam = next(n for n in sav.variables if n.startswith("Tama"))
    codtam = next(n for n in sav.variables if n.startswith("cod_tama"))
    filas, sin_ruc = [], 0
    for f in sav.filas(["RUC", "fecha", "Tipoentidad", "segmento", tam, codtam, "Nom_Efi", "@1"]):
        ruc = (f["RUC"] or "").strip()
        if not ruc or f["fecha"] is None:
            sin_ruc += 1
            continue
        d = fecha_spss(f["fecha"])
        filas.append(Fila(ruc, f"{d.year:04d}-{d.month:02d}", (f["Tipoentidad"] or "").strip(),
                          (f["segmento"] or "").strip() or None, f[tam], entero(f[codtam]),
                          f["Nom_Efi"], f["@1"]))
    return filas, sav.casos, sin_ruc


def calcular(filas: list[Fila], desde: str):
    vistos = collections.Counter((f.ruc, f.mes) for f in filas)
    dup = [k for k, n in vistos.items() if n > 1]
    if dup:
        raise SystemExit(f"El .sav repite entidad y mes ({len(dup)} casos, p. ej. {dup[:3]}): revisar antes de generar")
    salidas: list[Salida] = []
    nunca_valido: dict[str, list[str]] = collections.defaultdict(list)   # ruc → meses sin segmento
    ultimo: dict[str, int] = {}
    for f in sorted(filas, key=lambda f: (f.ruc, f.mes)):
        if f.tipo == "Coop":
            m = VALIDO.fullmatch(f.segmento_sav or "")
            if m:
                ultimo[f.ruc] = int(m.group(1))
            if f.mes < desde:
                continue
            if m:
                salidas.append(Salida(f.ruc, f.mes, int(m.group(1)), "SAV"))
            elif f.ruc in ultimo:
                salidas.append(Salida(f.ruc, f.mes, ultimo[f.ruc], "ARRASTRE"))
            else:
                nunca_valido[f.ruc].append(f.mes)
        elif f.mes >= desde:
            salidas.append(Salida(f.ruc, f.mes, segmento_bp(f.tamano) if f.tipo == "BP" else 0, "SAV"))
    return salidas, nunca_valido


# ---- SQL --------------------------------------------------------------------------------------
def escribir_sql(salidas: list[Salida], ruta_sav: str, casos: int, desde: str, hasta: str) -> None:
    filas = sorted(salidas, key=lambda s: (fecha_id(s.mes), s.ruc))
    por_origen = collections.Counter(s.origen for s in filas)
    for s in filas:
        if not re.fullmatch(r"[0-9A-Za-z]{1,15}", s.ruc):
            raise SystemExit(f"RUC inesperado en el .sav: {s.ruc!r}")
    lineas = [
        "/* =====================================================================================",
        "   Fase 5 · 02 — Segmento histórico de cada entidad por mes, leído del .sav",
        "",
        "   GENERADO por tools/etl/generar_segmentos_mensuales.py: no editar a mano.",
        f"   Fuente: {os.path.basename(ruta_sav)} ({casos} casos), meses {desde} a {hasta}; "
        f"generado el {dt.date.today().isoformat()}.",
        f"   Filas: {len(filas)} (SAV {por_origen['SAV']}, ARRASTRE {por_origen['ARRASTRE']}).",
        "",
        "   Reglas:",
        "     - cooperativas: `segmento` del mes (S1…S5). Si el .sav trae otro valor, el último",
        "       segmento válido de la cooperativa (Origen ARRASTRE);",
        "     - bancos privados: Tamaño del mes (Grande 1, Mediano 2, Pequeño 3);",
        "     - mutualistas y banca pública: 0.",
        "",
        "   Actualiza dbo.IfiPeriodo (solo las filas que cambian) y deja en Ifi.Segmento de cada",
        "   cooperativa el segmento de su último mes. Las entidades y meses del .sav sin saldos en B11",
        "   no tienen fila en IfiPeriodo y se ignoran. Requiere 01_segmento_mensual.sql. Idempotente.",
        "   ===================================================================================== */",
        "USE idce_bco_coop;",
        "GO",
        "SET ANSI_NULLS ON;",
        "SET QUOTED_IDENTIFIER ON;",
        "SET ANSI_PADDING ON;",
        "SET ANSI_WARNINGS ON;",
        "SET ARITHABORT ON;",
        "SET CONCAT_NULL_YIELDS_NULL ON;",
        "SET NUMERIC_ROUNDABORT OFF;",
        "SET NOCOUNT ON;",
        "SET XACT_ABORT ON;",
        "GO",
        "IF OBJECT_ID(N'dbo.IfiPeriodo') IS NULL",
        "    THROW 50054, N'Falta dbo.IfiPeriodo: ejecutar antes 01_segmento_mensual.sql.', 1;",
        "IF OBJECT_ID(N'dbo.CargaCalculo') IS NOT NULL AND EXISTS (SELECT 1 FROM dbo.CargaCalculo WHERE Estado = 'EN_CURSO')",
        "    THROW 50051, N'Hay un precálculo en curso (dbo.CargaCalculo EN_CURSO): esperar a que termine y repetir.', 1;",
        "GO",
        "DROP TABLE IF EXISTS #s;",
        "CREATE TABLE #s (",
        "    Ruc      varchar(15) NOT NULL,",
        "    FechaID  int         NOT NULL,",
        "    Segmento smallint    NOT NULL,",
        "    Origen   varchar(10) NOT NULL,",
        "    PRIMARY KEY (Ruc, FechaID)",
        ");",
        "GO",
    ]
    for i in range(0, len(filas), LOTE):
        lote = filas[i:i + LOTE]
        lineas.append(f"-- {lote[0].mes} … {lote[-1].mes}")
        lineas.append("INSERT INTO #s (Ruc, FechaID, Segmento, Origen) VALUES")
        valores = [f"('{s.ruc}',{fecha_id(s.mes)},{s.segmento},'{s.origen}')" for s in lote]
        lineas.append(",\n".join(valores) + ";")
        lineas.append("GO")
    lineas += [
        f"IF (SELECT COUNT(*) FROM #s) <> {len(filas)}",
        f"    THROW 50055, N'#s no tiene las {len(filas)} filas esperadas: el script se ejecutó incompleto.', 1;",
        "GO",
        "DECLARE @cambian int, @ifi int, @sinB11 int, @quedanIfi int;",
        "",
        "-- Entidades y meses del .sav que no tienen saldos en B11 (no necesitan segmento)",
        "SELECT @sinB11 = COUNT(*)",
        "FROM #s AS s",
        "WHERE NOT EXISTS (SELECT 1 FROM dbo.Ifi AS i INNER JOIN dbo.IfiPeriodo AS p ON p.IFIID = i.IFIID",
        "                  WHERE i.Ruc = s.Ruc AND p.FechaID = s.FechaID);",
        "",
        "BEGIN TRANSACTION;",
        "",
        "UPDATE p SET Segmento = s.Segmento, Origen = s.Origen",
        "FROM dbo.IfiPeriodo AS p",
        "INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID",
        "INNER JOIN #s AS s ON s.Ruc = i.Ruc AND s.FechaID = p.FechaID",
        "WHERE p.Segmento <> s.Segmento OR p.Origen <> s.Origen;",
        "SET @cambian = @@ROWCOUNT;",
        "",
        "-- Ifi.Segmento: segmento actual (el del último mes). Informativo: los sectores usan IfiPeriodo.",
        "UPDATE i SET Segmento = u.Segmento",
        "FROM dbo.Ifi AS i",
        "CROSS APPLY (SELECT TOP (1) p.Segmento FROM dbo.IfiPeriodo AS p",
        "             WHERE p.IFIID = i.IFIID AND p.Origen <> 'IFI' ORDER BY p.FechaID DESC) AS u",
        "WHERE i.TipoEntidad = 'COOP' AND (i.Segmento IS NULL OR i.Segmento <> u.Segmento);",
        "SET @ifi = @@ROWCOUNT;",
        "",
        "COMMIT;",
        "",
        "SELECT @quedanIfi = COUNT(*) FROM dbo.IfiPeriodo AS p",
        f"WHERE p.Origen = 'IFI' AND p.FechaID BETWEEN {fecha_id(desde)} AND {fecha_id(hasta)};",
        "",
        "PRINT CONCAT(N'IfiPeriodo: ', @cambian, N' filas cambiadas; Ifi.Segmento: ', @ifi, N' cooperativas al segmento de su último mes');",
        "PRINT CONCAT(N'Entidades y meses del .sav sin saldos en B11 (ignorados): ', @sinB11);",
        "PRINT CONCAT(N'Filas que siguen con el segmento de Ifi (sin segmento válido en el .sav): ', @quedanIfi);",
        "",
        "-- Resumen: entidades por tipo, segmento y origen en el último mes de la carga",
        "SELECT i.TipoEntidad, p.Segmento, p.Origen, COUNT(*) AS Entidades",
        "FROM dbo.IfiPeriodo AS p INNER JOIN dbo.Ifi AS i ON i.IFIID = p.IFIID",
        f"WHERE p.FechaID = {fecha_id(hasta)}",
        "GROUP BY i.TipoEntidad, p.Segmento, p.Origen",
        "ORDER BY i.TipoEntidad, p.Segmento, p.Origen;",
        "",
        "DROP TABLE #s;",
        "PRINT N'==> 02_segmentos_historicos: OK';",
        "GO",
        "",
    ]
    with open(SALIDA_SQL, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lineas))


# ---- Reporte ----------------------------------------------------------------------------------
def leer_json_publicado() -> dict[str, dict[str, float]]:
    if not os.path.exists(JSON_SISTEMA):
        return {}
    with open(JSON_SISTEMA, encoding="utf-8") as f:
        datos = json.load(f)
    return {x["Filtro"]: {k: v for k, v in x.items() if re.fullmatch(r"\d{4}-\d{2}", k)}
            for x in datos if x.get("Cuadro") == "SFN01" and x.get("CUC") == "@1"
            and str(x.get("Filtro", "")).startswith("Coop. Segmento")}


def escribir_reporte(filas: list[Fila], salidas: list[Salida], nunca_valido, ruta_sav: str, casos: int,
                     sin_ruc: int, desde: str, hasta: str) -> dict:
    por_clave = {(f.ruc, f.mes): f for f in filas}
    nombre = {f.ruc: f.nombre for f in filas}
    seg = {(s.ruc, s.mes): s for s in salidas}
    meses = sorted({s.mes for s in salidas})
    tipo_de = {f.ruc: f.tipo for f in filas}
    md = [
        "# Segmento de cada entidad por mes — carga histórica (fase 5 · 02)",
        "",
        f"Generado por `tools/etl/generar_segmentos_mensuales.py` el {dt.date.today().isoformat()} desde "
        f"`{os.path.basename(ruta_sav)}` ({casos} casos; {sin_ruc} sin RUC o fecha, ignorados). "
        f"Ventana {desde} a {hasta}.",
        "",
        "## Filas generadas",
        "",
        "| Tipo | SAV | ARRASTRE | Total |",
        "|---|---:|---:|---:|",
    ]
    cuenta = collections.Counter((tipo_de[s.ruc], s.origen) for s in salidas)
    for t in sorted({tipo_de[s.ruc] for s in salidas}):
        md.append(f"| {t} | {cuenta[(t, 'SAV')]} | {cuenta[(t, 'ARRASTRE')]} | {cuenta[(t, 'SAV')] + cuenta[(t, 'ARRASTRE')]} |")
    md.append(f"| **Total** | {sum(v for (t, o), v in cuenta.items() if o == 'SAV')} | "
              f"{sum(v for (t, o), v in cuenta.items() if o == 'ARRASTRE')} | {len(salidas)} |")

    # Arrastres
    arr = [s for s in salidas if s.origen == "ARRASTRE"]
    md += ["", "## Cooperativas con segmento inválido en el .sav (arrastre)", ""]
    if arr:
        por_mes = collections.Counter(s.mes for s in arr)
        md.append("Por mes: " + ", ".join(f"{m}: {n}" for m, n in sorted(por_mes.items())) + ".")
        md.append("")
        valores = collections.Counter(por_clave[(s.ruc, s.mes)].segmento_sav or "(vacío)" for s in arr)
        md.append("Valores que trae el .sav: " + ", ".join(f"`{v}` {n}" for v, n in valores.most_common()) + ".")
        md += ["", "| RUC | Cooperativa | Meses | Segmento arrastrado |", "|---|---|---|---:|"]
        por_ruc = collections.defaultdict(list)
        for s in arr:
            por_ruc[s.ruc].append(s)
        for ruc, ss in sorted(por_ruc.items(), key=lambda kv: (kv[1][0].segmento, kv[0])):
            ms = sorted(x.mes for x in ss)
            segs = sorted({x.segmento for x in ss})
            md.append(f"| {ruc} | {nombre.get(ruc) or ''} | {ms[0]} … {ms[-1]} ({len(ms)}) | "
                      f"{', '.join('S' + str(x) for x in segs)} |")
    else:
        md.append("Ninguna.")

    md += ["", "## Cooperativas sin ningún segmento válido en el .sav", ""]
    if nunca_valido:
        md.append("Quedan con el segmento de `Ifi` (Origen IFI):")
        md.append("")
        for ruc, ms in sorted(nunca_valido.items()):
            md.append(f"- {ruc} {nombre.get(ruc) or ''}: {len(ms)} meses ({ms[0]} … {ms[-1]})")
    else:
        md.append("Ninguna.")

    # Cambios de segmento en la ventana
    md += ["", "## Cooperativas que cambian de segmento en la ventana", ""]
    trans = collections.Counter()
    cambian = set()
    por_ruc = collections.defaultdict(list)
    for s in sorted(salidas, key=lambda s: (s.ruc, s.mes)):
        if tipo_de[s.ruc] == "Coop":
            por_ruc[s.ruc].append(s)
    for ruc, ss in por_ruc.items():
        for a, b in zip(ss, ss[1:]):
            if a.segmento != b.segmento:
                trans[(a.segmento, b.segmento)] += 1
                cambian.add(ruc)
    md.append(f"{len(cambian)} de {len(por_ruc)} cooperativas cambian al menos una vez. Cambios:")
    md.append("")
    md += ["| De | A | Veces |", "|---|---|---:|"]
    for (a, b), n in sorted(trans.items()):
        md.append(f"| S{a} | S{b} | {n} |")

    # Activo de los sectores Coop. Segmento 1/2/3
    pub = leer_json_publicado()
    tot = collections.defaultdict(float)
    for f in filas:
        if f.tipo != "Coop" or f.mes < desde or f.activo is None:
            continue
        s = seg.get((f.ruc, f.mes))
        tot[("nuevo", f.mes, s.segmento if s else None)] += f.activo / 1e6
        tot[("cod_tamano", f.mes, f.cod_tamano)] += f.activo / 1e6
        tot[("tamano", f.mes, segmento_tamano_coop(f.tamano))] += f.activo / 1e6
    coincide = collections.Counter()
    for regla in ("nuevo", "cod_tamano", "tamano"):
        for m in meses:
            for k in (1, 2, 3):
                j = pub.get(f"Coop. Segmento {k}", {}).get(m)
                if isinstance(j, (int, float)) and abs(tot[(regla, m, k)] - j) < 0.01:
                    coincide[(regla, k)] += 1
    md += [
        "",
        "## Activo de Coop. Segmento 1, 2 y 3 (millones USD, cuenta 1 del .sav)",
        "",
        "Comparado con SFN01 del JSON publicado (`base_estru_sistema.json`). Meses que coinciden "
        "(diferencia < 0,01) según la regla de segmento:",
        "",
        "| Regla | S1 | S2 | S3 |",
        "|---|---:|---:|---:|",
    ]
    nombres = {"nuevo": "**segmento del mes (fase 5)**", "cod_tamano": "`cod_tamaño` del mes",
               "tamano": "`Tamaño` (convención C3, la BD hasta hoy)"}
    for regla in ("nuevo", "cod_tamano", "tamano"):
        md.append(f"| {nombres[regla]} | " + " | ".join(f"{coincide[(regla, k)]}/{len(meses)}" for k in (1, 2, 3)) + " |")
    md += [
        "",
        "| Mes | S1 fase 5 | S1 JSON | S2 fase 5 | S2 JSON | S3 fase 5 | S3 JSON |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    fmt = lambda x: "" if not isinstance(x, (int, float)) else f"{x:,.2f}"
    for m in meses:
        celdas = []
        for k in (1, 2, 3):
            celdas += [fmt(tot[("nuevo", m, k)]), fmt(pub.get(f"Coop. Segmento {k}", {}).get(m))]
        md.append(f"| {m} | " + " | ".join(celdas) + " |")
    md.append("")
    with open(SALIDA_MD, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(md))
    return {"coincide": coincide, "meses": len(meses), "tot": tot, "arrastres": len(arr),
            "nunca_valido": len(nunca_valido), "cambian": len(cambian)}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sav", default=SAV_PREDETERMINADO)
    ap.add_argument("--desde", default="2024-01", help="primer mes a cargar (AAAA-MM)")
    a = ap.parse_args()
    assert fecha_id("2024-01") == 27058, "fecha_id no coincide con dbo.fn_fechaid"
    filas, casos, sin_ruc = leer(a.sav)
    salidas, nunca_valido = calcular(filas, a.desde)
    hasta = max(s.mes for s in salidas)
    escribir_sql(salidas, a.sav, casos, a.desde, hasta)
    r = escribir_reporte(filas, salidas, nunca_valido, a.sav, casos, sin_ruc, a.desde, hasta)
    print(f"{len(salidas)} filas ({a.desde} a {hasta}); arrastres {r['arrastres']}; "
          f"cooperativas sin segmento válido {r['nunca_valido']}; cambian de segmento {r['cambian']}")
    for regla in ("nuevo", "cod_tamano", "tamano"):
        print(f"  coincide con el JSON ({regla}):", [f"S{k} {r['coincide'][(regla, k)]}/{r['meses']}" for k in (1, 2, 3)])
    for m in ("2024-01", "2025-06", "2026-06", "2026-07"):
        print(f"  {m} S1/S2/S3 fase 5:", [round(r['tot'][('nuevo', m, k)], 2) for k in (1, 2, 3)])
    print("Escrito:", os.path.relpath(SALIDA_SQL, RAIZ), "y", os.path.relpath(SALIDA_MD, RAIZ))


if __name__ == "__main__":
    main()
