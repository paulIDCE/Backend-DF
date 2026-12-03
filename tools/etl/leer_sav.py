"""Lector mínimo de archivos SPSS (.sav), sin dependencias.

Lee el diccionario y, de los datos, solo las columnas pedidas. Cubre lo que usa `df_sistema.sav`:
- formato `$FL2` sin comprimir o con compresión por códigos (bytecode);
- variables numéricas y de texto de hasta 255 caracteres;
- nombres largos (registro 7.13) y codificación de caracteres (registro 7.20).
No cubre `$FL3` (zlib) ni textos de más de 255 caracteres (registro 7.14), que se rechazan si se piden.

Uso como módulo:
    from leer_sav import ArchivoSav
    sav = ArchivoSav(ruta)
    for fila in sav.filas(["RUC", "fecha", "segmento"]):
        ...

Las fechas de SPSS son segundos desde el 14‑10‑1582; `fecha_spss()` las convierte.
"""
from __future__ import annotations

import datetime as dt
import struct
from dataclasses import dataclass

_ORIGEN_SPSS = dt.datetime(1582, 10, 14)


def fecha_spss(segundos: float | None) -> dt.date | None:
    return None if segundos is None else (_ORIGEN_SPSS + dt.timedelta(seconds=segundos)).date()


@dataclass
class Variable:
    nombre_corto: str
    nombre: str
    ancho: int          # 0 = numérica; 1..255 = texto
    posicion: int       # primera casilla de 8 bytes del caso
    casillas: int


class ArchivoSav:
    def __init__(self, ruta: str):
        self.ruta = ruta
        with open(ruta, "rb") as f:
            self._buf = f.read()
        b = self._buf
        if b[:4] == b"$FL3":
            raise ValueError("Formato $FL3 (zlib): no soportado")
        if b[:4] != b"$FL2":
            raise ValueError("No es un archivo SPSS (.sav)")
        (self.layout, self.casillas_por_caso, self.compresion, _peso, self.casos) = struct.unpack_from("<5i", b, 64)
        if self.layout != 2:
            raise ValueError("Solo se soportan archivos little-endian (layout 2)")
        (self.sesgo,) = struct.unpack_from("<d", b, 84)
        self.codificacion = "latin-1"
        self._leer_diccionario()

    # ---- Diccionario -------------------------------------------------------------------------
    def _leer_diccionario(self) -> None:
        b, p = self._buf, 176
        registros: list[tuple[int, bytes]] = []        # (tipo, nombre corto sin decodificar) por casilla
        nombres_largos: dict[str, str] = {}
        muy_largos: set[str] = set()
        while True:
            (tipo_reg,) = struct.unpack_from("<i", b, p)
            p += 4
            if tipo_reg == 2:
                tipo, tiene_etiqueta, n_faltantes, _imp, _esc = struct.unpack_from("<5i", b, p)
                nombre = b[p + 20:p + 28]
                p += 28
                if tiene_etiqueta:
                    (largo,) = struct.unpack_from("<i", b, p)
                    p += 4 + ((largo + 3) // 4) * 4
                p += abs(n_faltantes) * 8
                registros.append((tipo, nombre.rstrip(b" ")))   # se decodifica al conocer la codificación (7.20)
            elif tipo_reg == 3:
                (n,) = struct.unpack_from("<i", b, p)
                p += 4
                for _ in range(n):
                    largo = b[p + 8]
                    p += 8 + ((largo + 1 + 7) // 8) * 8
                (tipo4, n_vars) = struct.unpack_from("<2i", b, p)
                if tipo4 != 4:
                    raise ValueError("Registro de etiquetas de valor sin su registro 4")
                p += 8 + 4 * n_vars
            elif tipo_reg == 6:
                (n,) = struct.unpack_from("<i", b, p)
                p += 4 + 80 * n
            elif tipo_reg == 7:
                sub, tam, cuenta = struct.unpack_from("<3i", b, p)
                p += 12
                datos = b[p:p + tam * cuenta]
                p += tam * cuenta
                if sub == 20:
                    self.codificacion = datos.decode("ascii").strip() or self.codificacion
                elif sub == 13:
                    self._nombres_largos_crudos = datos
                elif sub == 14:
                    self._muy_largos_crudos = datos
            elif tipo_reg == 999:
                p += 4
                break
            else:
                raise ValueError(f"Registro de diccionario desconocido: {tipo_reg} en {p - 4}")
        self._inicio_datos = p

        cod = self._codificacion_python()
        if hasattr(self, "_nombres_largos_crudos"):
            for par in self._nombres_largos_crudos.decode(cod).split("\t"):
                if "=" in par:
                    corto, largo = par.split("=", 1)
                    nombres_largos[corto.upper()] = largo
        if hasattr(self, "_muy_largos_crudos"):
            for par in self._muy_largos_crudos.decode(cod).split("\t"):
                if "=" in par:
                    muy_largos.add(par.split("=", 1)[0].upper())

        self.variables: dict[str, Variable] = {}
        self._muy_largos = muy_largos
        i = 0
        while i < len(registros):
            tipo, corto_crudo = registros[i]
            corto = corto_crudo.decode(cod, errors="replace")
            if tipo < 0:
                raise ValueError(f"Casilla de continuación sin variable en {i}")
            casillas = 1 if tipo == 0 else (tipo + 7) // 8
            nombre = nombres_largos.get(corto.upper(), corto)
            self.variables[nombre] = Variable(corto, nombre, tipo, i, casillas)
            i += casillas
        if i != self.casillas_por_caso:
            raise ValueError(f"El diccionario suma {i} casillas y el encabezado dice {self.casillas_por_caso}")

    def _codificacion_python(self) -> str:
        c = self.codificacion.lower()
        return {"windows-1252": "cp1252", "utf-8": "utf-8"}.get(c, c)

    # ---- Datos -------------------------------------------------------------------------------
    def filas(self, columnas: list[str]):
        """Genera un dict por caso con las columnas pedidas (texto sin espacios finales; None = faltante)."""
        vars_ = [self.variables[c] for c in columnas]
        for v in vars_:
            if v.nombre_corto.upper() in self._muy_largos:
                raise ValueError(f"{v.nombre}: texto de más de 255 caracteres, no soportado")
        # casilla → (columna, índice dentro de la variable)
        pedidas = {}
        for v in vars_:
            for k in range(v.casillas):
                pedidas[v.posicion + k] = (v.nombre, k)
        cod = self._codificacion_python()
        n = self.casillas_por_caso
        crudo = {v.nombre: [b""] * v.casillas for v in vars_ if v.ancho > 0}

        def armar(valores):
            fila = {}
            for v in vars_:
                if v.ancho == 0:
                    fila[v.nombre] = valores.get(v.nombre)
                else:
                    t = b"".join(crudo[v.nombre])[:v.ancho].decode(cod, errors="replace").rstrip()
                    fila[v.nombre] = t or None
            return fila

        b, p = self._buf, self._inicio_datos
        unpack_d = struct.Struct("<d").unpack_from
        if self.compresion == 0:
            for _ in range(self.casos):
                valores = {}
                for casilla, (nombre, k) in pedidas.items():
                    off = p + casilla * 8
                    var = self.variables[nombre]
                    if var.ancho == 0:
                        (x,) = unpack_d(b, off)
                        valores[nombre] = None if x == -1.7976931348623157e308 else x
                    else:
                        crudo[nombre][k] = b[off:off + 8]
                p += n * 8
                yield armar(valores)
            return

        sesgo = self.sesgo
        casilla, valores = 0, {}
        fin = len(b)
        while p < fin:
            bloque = b[p:p + 8]
            p += 8
            for c in bloque:
                if c == 0:
                    continue
                if c == 252:
                    return
                pedida = pedidas.get(casilla)
                if c == 253:
                    if pedida is not None:
                        nombre, k = pedida
                        if self.variables[nombre].ancho == 0:
                            (x,) = unpack_d(b, p)
                            valores[nombre] = None if x == -1.7976931348623157e308 else x
                        else:
                            crudo[nombre][k] = b[p:p + 8]
                    p += 8
                elif pedida is not None:
                    nombre, k = pedida
                    if c == 254:
                        crudo[nombre][k] = b"        "
                    elif c == 255:
                        valores[nombre] = None
                    else:
                        valores[nombre] = c - sesgo
                casilla += 1
                if casilla == n:
                    yield armar(valores)
                    casilla, valores = 0, {}
