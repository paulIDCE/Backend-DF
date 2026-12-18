using System.Globalization;
using BackendDF.Models.DTOs;
using BackendDF.Models.Entities;

namespace BackendDF.Logic.Dominio
{
    /// <summary>
    /// Detector del Modo Reportero: recorre los reportes de las entidades en un corte y devuelve los
    /// cambios que son noticia, con sus cifras y un titular armado por plantilla. Reglas fijas, sin IA:
    /// los mismos datos dan siempre el mismo resultado.
    ///
    /// Un valor ausente o exactamente 0 no genera noticia: en el origen el 0 puede significar "sin dato"
    /// (docs/reunion-hallazgos-datos-origen.md, D2). Esas entidades se cuentan en la cobertura.
    /// </summary>
    public static class DetectorNoticias
    {
        public const string Mes = "mes";
        public const string Anio = "anio";

        public const string Alerta = "alerta";
        public const string Favorable = "favorable";
        public const string Neutral = "neutral";

        public const string TemaResultado = "resultado";
        public const string TemaRanking = "ranking";

        private const string Activo = "@1";
        private const string Patrimonio = "@3";
        private const string Resultado = "Gan_Eje";
        private const string Roa = "IF002";
        private const string Roe = "IF004";

        /// <summary>El ranking solo es noticia en los primeros puestos.</summary>
        private const int TopRanking = 20;

        /// <summary>Con menos pares que estos (mutualistas) se compara contra todas las entidades.</summary>
        private const int MinimoPares = 5;

        /// <summary>Resultado mínimo en USD millones para hablar de ganancia o pérdida (mil dólares).</summary>
        private const double ResultadoMinimo = 0.001;

        /// <summary>Pérdida o ganancia sobre el activo (%) que equivale a "un umbral" en el puntaje.</summary>
        private const double UmbralResultadoActivo = 0.5;

        /// <summary>Base en USD millones por debajo de la cual un cambio porcentual engaña.</summary>
        private const double BasePequena = 1;

        /// <summary>Cambio mensual del activo (%) que sugiere una fusión o un error de carga.</summary>
        private const double SaltoActivo = 25;

        /// <param name="EsPuntos">true: cambio en puntos porcentuales; false: cambio relativo en %.</param>
        /// <param name="Sube">Umbral positivo del alza.</param>
        /// <param name="Baja">Umbral positivo de la baja.</param>
        private sealed record Regla(string Id, string Tema, string Codigo, string Comparacion, bool EsPuntos,
            double Sube, double Baja, string TonoSube, string TonoBaja, string Sujeto, bool Plural);

        private static readonly Regla[] Reglas =
        [
            new("MOROSIDAD_MES", "morosidad", "IF012", Mes, true, 1, 1, Alerta, Favorable, "la morosidad", false),
            new("MOROSIDAD_ANIO", "morosidad", "IF012", Anio, true, 3, 3, Alerta, Favorable, "la morosidad", false),
            new("DEPOSITOS_MES", "depositos", "@21", Mes, false, 5, 5, Favorable, Alerta, "los depósitos", true),
            new("DEPOSITOS_ANIO", "depositos", "@21", Anio, false, 50, 10, Favorable, Alerta, "los depósitos", true),
            new("CARTERA_MES", "cartera", "@14", Mes, false, 5, 5, Neutral, Neutral, "la cartera neta", false),
            new("CARTERA_ANIO", "cartera", "@14", Anio, false, 50, 10, Neutral, Neutral, "la cartera neta", false),
            new("ROA_ANIO", "roa", Roa, Anio, true, 1, 1, Favorable, Alerta, "el ROA", false),
            new("ROE_ANIO", "roe", Roe, Anio, true, 10, 10, Favorable, Alerta, "el ROE", false)
        ];

        /// <summary>Temas por los que se puede filtrar.</summary>
        public static readonly IReadOnlyList<string> Temas =
            [.. Reglas.Select(r => r.Tema).Distinct(), TemaResultado, TemaRanking];

        private sealed record Caso(EntidadCatalogo Entidad, ReporteEntidad Reporte, double Activo, double Tamano);

        private sealed record Medicion(Caso Caso, CuentaReporte Cuenta, double Anterior, double Actual, double Cambio);

        /// <summary>Todas las noticias del corte, de mayor a menor puntaje, y la cobertura de cada regla.</summary>
        public static (IReadOnlyList<NoticiaDTO> Noticias, IReadOnlyList<CoberturaReglaDTO> Cobertura) Detectar(
            IReadOnlyList<EntidadCatalogo> entidades, IReadOnlyDictionary<string, ReporteEntidad> reportes, string fecha)
        {
            var casos = Casos(entidades, reportes, fecha);
            var noticias = new List<NoticiaDTO>();
            var cobertura = new List<CoberturaReglaDTO>();

            foreach (var regla in Reglas)
                PorCambio(regla, casos, entidades.Count, fecha, noticias, cobertura);
            PorResultado(casos, entidades.Count, fecha, noticias, cobertura);
            PorRanking(casos, entidades, reportes, fecha, noticias, cobertura);

            return (
                noticias.OrderByDescending(n => n.Puntaje).ThenBy(n => n.Clave, StringComparer.Ordinal).ToList(),
                cobertura);
        }

        // ---- Reglas ----

        private static void PorCambio(Regla regla, IReadOnlyList<Caso> casos, int total, string fecha,
            List<NoticiaDTO> noticias, List<CoberturaReglaDTO> cobertura)
        {
            var antes = FechaComparacion(fecha, regla.Comparacion);
            var mediciones = new List<Medicion>();
            foreach (var caso in casos)
            {
                if (Medir(caso, regla.Codigo, antes, fecha) is not { } m)
                    continue;
                // Un saldo negativo no admite cambio porcentual con sentido.
                if (!regla.EsPuntos && (m.Anterior < 0 || m.Actual < 0))
                    continue;
                // Se redondea para que un cambio justo en el umbral no dependa del ruido binario.
                var cambio = regla.EsPuntos ? m.Actual - m.Anterior : (m.Actual / m.Anterior - 1) * 100;
                mediciones.Add(m with { Cambio = Math.Round(cambio, 6) });
            }

            var encontradas = 0;
            foreach (var m in mediciones)
            {
                var sube = m.Cambio >= regla.Sube;
                if (!sube && m.Cambio > -regla.Baja)
                    continue;

                var grupo = Pares(m.Caso, mediciones);
                var pares = grupo.Select(x => x.Cambio).ToList();
                var mediana = Mediana(pares);
                var umbral = sube ? regla.Sube : regla.Baja;
                noticias.Add(Crear(regla.Id, regla.Tema, m, regla.Comparacion, fecha, antes,
                    sube ? regla.TonoSube : regla.TonoBaja,
                    Titular(regla, m, sube),
                    regla.EsPuntos ? "pp" : "%",
                    mediana, NombreGrupo(grupo),
                    Puntaje(Math.Abs(m.Cambio) / umbral, m.Caso.Tamano, Rareza(m.Cambio, mediana, pares)),
                    esPorcentual: !regla.EsPuntos));
                encontradas++;
            }
            cobertura.Add(new CoberturaReglaDTO(regla.Id, regla.Tema, regla.Codigo, regla.Comparacion,
                regla.Sube, regla.Baja, regla.EsPuntos ? "pp" : "%", mediciones.Count, total - mediciones.Count, encontradas));
        }

        /// <summary>
        /// Paso de ganancia a pérdida o al revés. El resultado es acumulado del año, así que solo se
        /// compara con el mismo mes del año anterior.
        /// </summary>
        private static void PorResultado(IReadOnlyList<Caso> casos, int total, string fecha,
            List<NoticiaDTO> noticias, List<CoberturaReglaDTO> cobertura)
        {
            const string id = "RESULTADO_ANIO";
            var antes = FechaComparacion(fecha, Anio);
            var mediciones = casos
                .Select(c => Medir(c, Resultado, antes, fecha))
                .OfType<Medicion>()
                .Select(m => m with { Cambio = m.Actual - m.Anterior })
                .ToList();

            static int Cruce(Medicion m) =>
                Math.Abs(m.Anterior) < ResultadoMinimo || Math.Abs(m.Actual) < ResultadoMinimo ? 0
                : m.Anterior > 0 && m.Actual < 0 ? -1
                : m.Anterior < 0 && m.Actual > 0 ? 1
                : 0;

            var encontradas = 0;
            foreach (var m in mediciones)
            {
                var cruce = Cruce(m);
                if (cruce == 0)
                    continue;

                var pares = Pares(m.Caso, mediciones);
                var rareza = 1 - pares.Count(x => Cruce(x) == cruce) / (double)pares.Count;
                var titular = cruce < 0
                    ? $"{Nombre(m)}: pasa de ganancia a pérdida en un año, con un resultado acumulado de USD {Numero(m.Actual, 3)} millones"
                    : $"{Nombre(m)}: pasa de pérdida a ganancia en un año, con un resultado acumulado de USD {Numero(m.Actual, 3)} millones";
                noticias.Add(Crear(id, TemaResultado, m, Anio, fecha, antes, cruce < 0 ? Alerta : Favorable, titular,
                    "USD millones", Mediana(pares.Select(x => x.Cambio).ToList()), NombreGrupo(pares),
                    Puntaje(Math.Abs(m.Actual) / m.Caso.Activo * 100 / UmbralResultadoActivo, m.Caso.Tamano, rareza)));
                encontradas++;
            }
            cobertura.Add(new CoberturaReglaDTO(id, TemaResultado, Resultado, Anio, null, null, "USD millones",
                mediciones.Count, total - mediciones.Count, encontradas));
        }

        /// <summary>
        /// Cambios de puesto por activo en los primeros lugares. Se publica el puesto real de cada corte,
        /// pero solo si el cambio también ocurre entre las entidades con dato en los dos cortes: que falte
        /// el reporte de otra entidad no es un ascenso.
        /// </summary>
        private static void PorRanking(IReadOnlyList<Caso> casos, IReadOnlyList<EntidadCatalogo> entidades,
            IReadOnlyDictionary<string, ReporteEntidad> reportes, string fecha, List<NoticiaDTO> noticias, List<CoberturaReglaDTO> cobertura)
        {
            const string id = "RANKING_ANIO";
            var antes = FechaComparacion(fecha, Anio);
            var mediciones = casos.Select(c => Medir(c, Activo, antes, fecha)).OfType<Medicion>().ToList();

            // El puesto anterior incluye a las entidades que ya no reportan en el corte actual.
            var puestoAntes = Puestos(Casos(entidades, reportes, antes).Select(c => (c.Entidad.Id, c.Activo)));
            var puestoAhora = Puestos(casos.Select(c => (c.Entidad.Id, c.Activo)));
            var comparableAntes = Puestos(mediciones.Select(m => (m.Caso.Entidad.Id, m.Anterior)));
            var comparableAhora = Puestos(mediciones.Select(m => (m.Caso.Entidad.Id, m.Actual)));

            var encontradas = 0;
            foreach (var m in mediciones)
            {
                var entidad = m.Caso.Entidad.Id;
                // Con un activo negativo en el corte anterior no había puesto.
                if (!puestoAntes.TryGetValue(entidad, out var de))
                    continue;
                var a = puestoAhora[entidad];
                var puestos = de - a;
                var comparable = comparableAntes[entidad] - comparableAhora[entidad];
                if (Math.Min(de, a) > TopRanking || puestos == 0 || Math.Sign(puestos) != Math.Sign(comparable))
                    continue;

                var sube = puestos > 0;
                var titular = $"{Nombre(m)}: {(sube ? "sube" : "baja")} del puesto {de} al {a} por activos en un año";
                // Anterior y actual son los puestos: es lo que cambia.
                var medicion = m with { Anterior = de, Actual = a, Cambio = puestos };
                noticias.Add(Crear(id, TemaRanking, medicion, Anio, fecha, antes, Neutral, titular, "puestos", null, null,
                    Puntaje(Math.Abs(puestos), m.Caso.Tamano, 0.5)));
                encontradas++;
            }
            cobertura.Add(new CoberturaReglaDTO(id, TemaRanking, Activo, Anio, 1, 1, "puestos",
                mediciones.Count, entidades.Count - mediciones.Count, encontradas));
        }

        // ---- Agrupación ----

        /// <summary>
        /// Una sola noticia por entidad, familia de indicadores y sentido: queda la de mayor puntaje y las
        /// demás pasan a <see cref="NoticiaDTO.Relacionadas"/>. El ROA, el ROE y el resultado, o el cambio
        /// del mes y el del año, suelen contar el mismo hecho.
        /// </summary>
        public static IReadOnlyList<NoticiaDTO> Agrupar(IEnumerable<NoticiaDTO> ordenadas) =>
            ordenadas
                .GroupBy(n => (n.EntidadId, Familia(n.Tema), Math.Sign(n.Cambio)))
                .Select(g => g.First() with { Relacionadas = g.Skip(1).ToList() })
                .ToList();

        private static string Familia(string tema) => tema is "roa" or "roe" or TemaResultado ? "rentabilidad" : tema;

        // ---- Armado ----

        private static NoticiaDTO Crear(string regla, string tema, Medicion m, string comparacion, string fecha, string antes,
            string tono, string titular, string unidadCambio, double? mediana, string? grupoPares, double puntaje, bool esPorcentual = false) =>
            new($"{regla}|{m.Caso.Entidad.Id}|{fecha}", regla, tema, tono, titular,
                m.Caso.Entidad.Id, m.Caso.Entidad.Nombre, m.Caso.Entidad.Tipo, m.Cuenta.Cuc,
                comparacion, fecha, antes, m.Anterior, m.Actual, Math.Round(m.Cambio, 6), unidadCambio,
                mediana is { } med ? Math.Round(med, 6) : null, grupoPares, puntaje,
                m.Cuenta.Origen, Advertencias(m, tema, fecha, antes, esPorcentual), []);

        /// <summary>El catálogo trae nombres con espacios dobles ("COAC.  CHUNCHI LTDA").</summary>
        private static string Nombre(Medicion m) =>
            string.Join(' ', m.Caso.Entidad.Nombre.Split(' ', StringSplitOptions.RemoveEmptyEntries));

        private static string Titular(Regla r, Medicion m, bool sube)
        {
            var verbo = (sube, r.Plural) switch
            {
                (true, false) => "sube",
                (true, true) => "suben",
                (false, false) => "baja",
                (false, true) => "bajan"
            };
            var plazo = r.Comparacion == Mes ? "en un mes" : "en un año";
            var cambio = Numero(Math.Abs(m.Cambio), 2);
            return r.EsPuntos
                ? $"{Nombre(m)}: {r.Sujeto} {verbo} {cambio} puntos {plazo}, de {Numero(m.Anterior, 2)} % a {Numero(m.Actual, 2)} %"
                : $"{Nombre(m)}: {r.Sujeto} {verbo} {cambio} % {plazo}, a USD {Numero(m.Actual, 2)} millones";
        }

        /// <summary>Motivos para revisar el dato antes de publicar. No descartan la noticia.</summary>
        private static List<string> Advertencias(Medicion m, string tema, string fecha, string antes, bool esPorcentual)
        {
            var avisos = new List<string>();
            var activoPrevio = Valor(m.Caso, Activo, Periodos.RestarMeses(fecha, 1));
            if (activoPrevio is > 0)
            {
                var salto = (m.Caso.Activo / activoPrevio.Value - 1) * 100;
                if (salto == 0)
                    avisos.Add("El activo es idéntico al del mes anterior: puede ser un balance repetido.");
                else if (Math.Abs(salto) >= SaltoActivo)
                    avisos.Add($"El activo cambió {Numero(salto, 1)} % en un mes: puede ser una fusión o un error de carga.");
            }
            if (esPorcentual && m.Anterior < BasePequena)
                avisos.Add("La base de comparación es menor a USD 1 millón: el porcentaje exagera el cambio.");
            if (tema is "roa" or "roe" or TemaResultado)
                foreach (var periodo in new[] { antes, fecha })
                    if (Valor(m.Caso, Roa, periodo) is { } roa && Valor(m.Caso, Roe, periodo) is { } roe
                        && Valor(m.Caso, Patrimonio, periodo) is > 0 && roa * roe < 0)
                        avisos.Add($"ROA y ROE tienen signos opuestos en {periodo}: uno de los dos es erróneo.");
            return avisos;
        }

        // ---- Datos ----

        private static List<Caso> Casos(IReadOnlyList<EntidadCatalogo> entidades,
            IReadOnlyDictionary<string, ReporteEntidad> reportes, string fecha)
        {
            var conActivo = new List<(EntidadCatalogo Entidad, ReporteEntidad Reporte, double Activo)>();
            foreach (var entidad in entidades)
                if (reportes.TryGetValue(entidad.Id, out var reporte) && reporte.BuscarCuenta(Activo) is { } cuenta
                    && reporte.Valor(cuenta, fecha) is > 0 and var activo)
                    conActivo.Add((entidad, reporte, activo));

            // Tamaño = percentil del activo (0 la menor, 1 la mayor).
            var orden = conActivo.OrderBy(c => c.Activo).ToList();
            return orden
                .Select((c, i) => new Caso(c.Entidad, c.Reporte, c.Activo, orden.Count > 1 ? i / (double)(orden.Count - 1) : 1))
                .ToList();
        }

        private static Medicion? Medir(Caso caso, string codigo, string antes, string fecha) =>
            caso.Reporte.BuscarCuenta(codigo) is { } cuenta
            && Valor(caso, codigo, antes) is { } anterior
            && Valor(caso, codigo, fecha) is { } actual
                ? new Medicion(caso, cuenta, anterior, actual, 0)
                : null;

        /// <summary>Valor de la cuenta; null si falta o es 0 (que puede ser "sin dato").</summary>
        private static double? Valor(Caso caso, string codigo, string periodo)
        {
            if (caso.Reporte.BuscarCuenta(codigo) is not { } cuenta)
                return null;
            var valor = caso.Reporte.Valor(cuenta, periodo);
            return double.IsFinite(valor) && valor != 0 ? valor : null;
        }

        private static Dictionary<string, int> Puestos(IEnumerable<(string Id, double Valor)> valores) =>
            valores.OrderByDescending(v => v.Valor)
                .ThenBy(v => v.Id, StringComparer.Ordinal)
                .Select((v, i) => (v.Id, Puesto: i + 1))
                .ToDictionary(v => v.Id, v => v.Puesto);

        // ---- Puntaje ----

        /// <summary>Pares: las entidades del mismo tipo (banco, cooperativa, mutualista), o todas si son muy pocas.</summary>
        private static List<Medicion> Pares(Caso caso, List<Medicion> todos)
        {
            var mismoTipo = todos.Where(x => x.Caso.Entidad.Tipo == caso.Entidad.Tipo).ToList();
            return mismoTipo.Count >= MinimoPares ? mismoTipo : todos;
        }

        private static string NombreGrupo(List<Medicion> pares)
        {
            var tipos = pares.Select(p => p.Caso.Entidad.Tipo).Distinct().ToList();
            return tipos.Count == 1 ? tipos[0] + "s" : "entidades del catálogo";
        }

        /// <summary>
        /// 0 a 100: 40 % magnitud (veces el umbral, hasta 3), 30 % tamaño de la entidad y 30 % rareza
        /// frente a sus pares.
        /// </summary>
        private static double Puntaje(double vecesUmbral, double tamano, double rareza) =>
            Math.Round(100 * (0.4 * Math.Min(vecesUmbral, 3) / 3 + 0.3 * tamano + 0.3 * rareza), 1);

        /// <summary>Distancia a la mediana de los pares en desviaciones robustas (MAD), de 0 a 1 (9 o más).</summary>
        private static double Rareza(double cambio, double mediana, List<double> pares)
        {
            var desviacion = 1.4826 * Mediana(pares.Select(p => Math.Abs(p - mediana)).ToList());
            return desviacion > 0 ? Math.Min(Math.Abs(cambio - mediana) / desviacion / 9, 1) : 0.5;
        }

        private static double Mediana(List<double> valores)
        {
            var orden = valores.Order().ToList();
            var medio = orden.Count / 2;
            return orden.Count % 2 == 1 ? orden[medio] : (orden[medio - 1] + orden[medio]) / 2;
        }

        private static string FechaComparacion(string fecha, string comparacion) =>
            Periodos.RestarMeses(fecha, comparacion == Mes ? 1 : 12);

        private static readonly NumberFormatInfo Formato = new()
        {
            NumberDecimalSeparator = ",",
            NumberGroupSeparator = "."
        };

        private static string Numero(double valor, int decimales) => valor.ToString("N" + decimales, Formato);
    }
}
