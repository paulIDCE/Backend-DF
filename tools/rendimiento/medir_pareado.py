"""Medición pareada: las dos instancias a la vez, cada petición a una y a otra seguidas.

Con el equipo cargado (otros programas usando la CPU), dos corridas secuenciales caen en momentos distintos y la
diferencia entre ellas es ruido. Aquí cada petición se mide en las dos instancias con segundos de diferencia y
alternando cuál va primero, así que las dos comparten la misma carga del equipo.

Escribe un CSV por instancia con el formato de `medir_api.py medir`, para usarlos con `medir_api.py comparar`.

Uso:
    python -P tools/rendimiento/medir_pareado.py \
        --json http://localhost:5101 --salida-json docs/rendimiento/<etapa>-json-pareado.csv \
        --bd http://localhost:5102 --salida-bd docs/rendimiento/<etapa>-precalculo-pareado.csv \
        [--esperar-meta "cuadros ya calculados"]
"""
from __future__ import annotations

import argparse
import csv
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import medir_api as m  # noqa: E402


def main() -> None:
    a = argparse.ArgumentParser()
    a.add_argument("--json", required=True, help="URL de la instancia solo JSON")
    a.add_argument("--bd", required=True, help="URL de la instancia con BD")
    a.add_argument("--salida-json", required=True)
    a.add_argument("--salida-bd", required=True)
    a.add_argument("--ruta-bd", default="precalculo", help="Etiqueta de la ruta con BD en el CSV")
    a.add_argument("--entidades", type=int, default=30)
    a.add_argument("--esperar-meta", help="Texto que /api/meta de la instancia con BD debe informar antes de medir")
    args = a.parse_args()

    inst = [("json", args.json, args.salida_json), (args.ruta_bd, args.bd, args.salida_bd)]
    for _, base, _ in inst:
        m.esperar_lista(base)
    if args.esperar_meta:
        m.esperar_meta(args.bd, args.esperar_meta)
        time.sleep(10)   # la precarga de sectores corre en segundo plano después de adoptar la carga

    # Cada instancia arma su lista, igual que en `medir`. Solo pueden diferir los parámetros de los rankings: cada una
    # usa su propio último corte común (la ruta con BD lo toma de la ventana de la BD).
    listas = {r: m.armar_peticiones(base, args.entidades) for r, base, _ in inst}
    a, b = (listas[r] for r, _, _ in inst)
    if len(a) != len(b) or any((x["grupo"], x["cuadro"], x["unidad"], x["vista"]) != (y["grupo"], y["cuadro"], y["unidad"], y["vista"])
                               or (x["grupo"] != "ranking" and x["params"] != y["params"]) for x, y in zip(a, b)):
        sys.exit("Las dos instancias arman listas de peticiones distintas: no se pueden parear.")
    print(f"{len(a)} peticiones por vuelta, en las dos instancias", file=sys.stderr, flush=True)

    for r, base, _ in inst:
        primera = next((p for p in listas[r] if p["grupo"] == "reporte"), None)
        if primera:
            m.pedir(base, primera["ruta"], primera["params"])

    filas: dict[str, list[dict]] = {r: [] for r, _, _ in inst}
    for fase in ("frio", "caliente"):
        for orden in range(len(a)):
            turno = inst if orden % 2 == 0 else inst[::-1]
            for ruta, base, _ in turno:
                p = listas[ruta][orden]
                estado, ms, tam, cuerpo = m.pedir(base, p["ruta"], p["params"])
                d = m.datos(cuerpo) if isinstance(cuerpo, dict) else None
                fuente = d.get("fuenteDatos") if isinstance(d, dict) else None
                n = len(d.get("filas") or d.get("cuentas") or []) if isinstance(d, dict) else ""
                filas[ruta].append(dict(ruta=ruta, fase=fase, orden=orden, grupo=p["grupo"], cuadro=p["cuadro"],
                                        tipo=p["tipo"], unidad=p["unidad"], vista=p["vista"], estado=estado,
                                        ms=f"{ms:.2f}", bytes=tam, fuente=fuente or "", filas=n))
            if (orden + 1) % 100 == 0:
                print(f"  {fase}: {orden + 1}/{len(a)}", file=sys.stderr, flush=True)

    for ruta, _, salida in inst:
        with open(salida, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=m.CAMPOS)
            w.writeheader()
            w.writerows(filas[ruta])
        errores = sum(1 for x in filas[ruta] if str(x["estado"]) != "200")
        print(f"Listo: {len(filas[ruta])} mediciones en {salida} ({errores} con estado distinto de 200)", file=sys.stderr)


if __name__ == "__main__":
    main()
