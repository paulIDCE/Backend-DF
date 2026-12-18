using System.Text.Json;
using System.Text.RegularExpressions;
using BackendDF.Data.Interfaces;
using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Dominio
{
    /// <summary>Texto de una nota: con marcadores al salir de la IA, con valores al devolverse.</summary>
    public sealed record BorradorNota(string Titular, string Entradilla, IReadOnlyList<string> Cuerpo)
    {
        public IEnumerable<string> Partes => Cuerpo.Prepend(Entradilla).Prepend(Titular);
    }

    /// <summary>
    /// Instrucciones para la IA, verificación de lo que devuelve y plantilla de respaldo. Un borrador solo
    /// pasa si todas sus cifras son marcadores conocidos y no afirma causas, consejos ni récords, que los
    /// datos no demuestran.
    /// </summary>
    public static partial class TextoNota
    {
        private const int MaxTitular = 180;
        private const int MaxParrafos = 5;
        private const int MaxCaracteres = 4000;

        [GeneratedRegex(@"\{\{\s*([a-z_]+(?:\.[a-z_]+)?)\s*\}\}")]
        private static partial Regex ReMarcador();

        /// <summary>Marcador al inicio del texto o después de un punto: su valor va con mayúscula.</summary>
        [GeneratedRegex(@"(?<inicio>^\s*|[.!?]\s+)?\{\{\s*(?<marcador>[a-z_]+(?:\.[a-z_]+)?)\s*\}\}")]
        private static partial Regex ReSustituir();

        [GeneratedRegex(@"\bdel?\s+\{\{\s*([a-z_]+)\.actual\s*\}\}\s+al?\s+\{\{\s*\1\.anterior\s*\}\}", RegexOptions.IgnoreCase)]
        private static partial Regex ReInvertido();

        // Sobre texto normalizado: mayúsculas y sin tildes.
        [GeneratedRegex(@"\b(DEBIDO A|A CAUSA DE|POR CULPA DE|GRACIAS A|PRODUCTO DE|COMO CONSECUENCIA|A RAIZ DE|SE DEB(E|IO) A|PROVOC\w+|OCASION\w+|ATRIBU\w+)\b")]
        private static partial Regex ReCausa();

        [GeneratedRegex(@"\b(RECOMI?END\w+|ACONSEJ\w+|INVERTIR|RETIRAR|QUIEBRA|INSOLVEN\w+|COLAPSO|FRAUDE|CORRALITO)\b")]
        private static partial Regex ReConsejo();

        [GeneratedRegex(@"\b(DOBLE|TRIPLE|MITAD|(DUPLIC|TRIPLIC|CUADRUPLIC)\w+|TERCIO|CUARTA PARTE|DECENAS?|CIENTOS?|CIEN|MIL|MILES|MILLON(ES)?|DOS|TRES|CUATRO|CINCO|SEIS|SIETE|OCHO|NUEVE|DIEZ|ONCE|DOCE|VEINTE|TREINTA|CONSECUTIV\w+|RECORD|HISTORIC\w+)\b")]
        private static partial Regex ReCantidad();

        [GeneratedRegex(@"\b(SUBE\w*|SUBI\w+|AUMENT\w+|CREC\w+|INCREMENT\w+|ALZA|ASCI?END\w+|ESCAL\w+|REPUNT\w+)\b")]
        private static partial Regex ReAlza();

        // "bajo" sin tilde es una preposición: por eso no está.
        [GeneratedRegex(@"\b(BAJAN?|BAJARON|REDU\w+|DISMINU\w+|CAEN?|CAYO|CAYERON|CAIDA|DESCI?END\w+|DESCENSO|RETROCED\w+)\b")]
        private static partial Regex ReBaja();

        private const string Sistema = """
            Eres redactor de noticias financieras de Ecuador. Escribes en español claro, sobrio y neutral, para lectores no expertos.
            Redactas una nota breve usando SOLO los hechos que te dan. Respondes solo con un objeto JSON.

            Reglas obligatorias:
            1. Nunca escribas una cifra, fecha ni el nombre de la entidad: escribe su marcador, tal cual, con las dobles llaves. El sistema pone el valor.
            2. No escribas ningún dígito ni número en palabras ("dos", "el doble", "la mitad", "millones"). El valor del marcador ya trae su unidad: no la repitas.
            3. No calcules ni deduzcas datos que no estén en la lista.
            4. No expliques causas ("debido a", "gracias a"): los datos no las muestran.
            5. No des consejos, no anticipes el futuro, no uses tono alarmista y no hables de récords ni de rachas.
            6. Respeta el sentido de cada cambio: la lista dice si SUBIÓ o BAJÓ.
            7. Explica en pocas palabras qué mide el indicador principal.

            Estructura: "titular" (una frase, con {{entidad}}), "entradilla" (una o dos frases, con {{fecha}} y el dato principal) y "cuerpo" (de dos a tres párrafos cortos, con el contexto y la comparación con sus pares si está en la lista).

            Ejemplo de forma (los marcadores dependen de la lista que recibas):
            {"titular": "La morosidad de {{entidad}} sube {{morosidad_mes.cambio}} en un mes", "entradilla": "Al corte de {{fecha}}, la morosidad llegó a {{morosidad_mes.actual}}.", "cuerpo": ["La morosidad mide qué parte de los créditos no se paga a tiempo. En {{morosidad_mes.fecha_anterior}} era de {{morosidad_mes.anterior}}.", "Entre las entidades del mismo tipo, el cambio típico fue {{morosidad_mes.pares}}."]}
            """;

        public static IReadOnlyList<MensajeIa> Mensajes(NoticiaDTO noticia, IReadOnlyList<HechoDTO> hechos) =>
        [
            new("system", Sistema),
            new("user", $"Hecho principal: {HechosNota.Indicador(noticia.Tema)} (marcadores {HechosNota.Prefijo(noticia)}.*).\n" +
                        "Hechos disponibles:\n" +
                        string.Join("\n", hechos.Select(h => $"- {{{{{h.Marcador}}}}} = {h.Valor} — {h.Descripcion}")) +
                        "\n\nEscribe la nota en JSON.")
        ];

        /// <summary>Pide corregir un borrador rechazado.</summary>
        public static MensajeIa Correccion(IReadOnlyList<string> errores) =>
            new("user", "El borrador no cumple las reglas:\n" + string.Join("\n", errores.Select(e => "- " + e)) +
                        "\nDevuelve el JSON completo corregido.");

        /// <summary>Lee y verifica la respuesta de la IA. Sin errores, el borrador se puede publicar como propuesta.</summary>
        public static (BorradorNota? Borrador, IReadOnlyList<string> Errores) Verificar(
            string respuesta, NoticiaDTO noticia, IReadOnlyList<HechoDTO> hechos)
        {
            if (Leer(respuesta) is not { } borrador)
                return (null, ["La respuesta no es un JSON con \"titular\", \"entradilla\" y \"cuerpo\" (lista de párrafos)."]);

            var errores = new List<string>();
            var conocidos = hechos.Select(h => h.Marcador).ToHashSet(StringComparer.Ordinal);
            var usados = Marcadores(borrador);
            var sueltos = string.Join("\n", borrador.Partes.Select(p => ReMarcador().Replace(p, " ")));
            var normal = Texto.Normalizar(sueltos);

            if (usados.Where(u => !conocidos.Contains(u)).ToList() is { Count: > 0 } desconocidos)
                errores.Add($"Marcadores que no existen: {string.Join(", ", desconocidos)}.");
            if (sueltos.Any(char.IsDigit))
                errores.Add("Hay dígitos escritos a mano: usa los marcadores.");
            if (sueltos.IndexOfAny(['{', '}', '<', '>']) >= 0)
                errores.Add("Hay llaves o etiquetas sueltas en el texto.");
            Prohibido(ReCantidad(), normal, "cantidades, rachas o récords en palabras", errores);
            Prohibido(ReCausa(), normal, "causas que los datos no muestran", errores);
            Prohibido(ReConsejo(), normal, "consejos o expresiones alarmistas", errores);

            if (!borrador.Titular.Contains("{{entidad}}", StringComparison.Ordinal))
                errores.Add("El titular debe llevar {{entidad}}.");
            if (!usados.Contains("fecha"))
                errores.Add("La nota debe decir el corte de los datos con {{fecha}}.");
            if (!usados.Contains(HechosNota.Prefijo(noticia) + ".actual"))
                errores.Add($"Falta el dato principal: {{{{{HechosNota.Prefijo(noticia)}.actual}}}}.");
            if (borrador.Partes.Any(p => ReInvertido().IsMatch(p)))
                errores.Add("Un cambio está al revés: va del valor anterior al actual.");
            if (SentidoContrario(borrador.Titular, noticia))
                errores.Add($"El titular dice lo contrario: el indicador {(noticia.Cambio > 0 ? "SUBIÓ" : "BAJÓ")}.");
            if (borrador.Cuerpo.Count > MaxParrafos || borrador.Partes.Sum(p => p.Length) > MaxCaracteres)
                errores.Add($"La nota es demasiado larga: máximo {MaxParrafos} párrafos cortos.");
            if (errores.Count == 0 && Sustituir(borrador.Titular, Valores(hechos)).Length > MaxTitular)
                errores.Add("El titular es demasiado largo.");

            return (borrador, errores);
        }

        /// <summary>Reemplaza los marcadores por sus valores.</summary>
        public static BorradorNota Completar(BorradorNota borrador, IReadOnlyList<HechoDTO> hechos)
        {
            var valores = Valores(hechos);
            return new BorradorNota(
                Sustituir(borrador.Titular, valores),
                Sustituir(borrador.Entradilla, valores),
                borrador.Cuerpo.Select(p => Sustituir(p, valores)).ToList());
        }

        /// <summary>Marcadores usados, sin repetir.</summary>
        public static IReadOnlySet<string> Marcadores(BorradorNota borrador) =>
            borrador.Partes.SelectMany(p => ReMarcador().Matches(p)).Select(m => m.Groups[1].Value).ToHashSet(StringComparer.Ordinal);

        /// <summary>Nota sin IA, con los titulares del detector: siempre correcta, aunque menos fluida.</summary>
        public static BorradorNota Plantilla(NoticiaDTO noticia)
        {
            var p = HechosNota.Prefijo(noticia);
            var cuerpo = new List<string>
            {
                $"En {{{{{p}.fecha_anterior}}}}, el dato era: {{{{{p}.anterior}}}}. En {{{{fecha}}}}: {{{{{p}.actual}}}}."
            };
            if (noticia.MedianaPares is not null && noticia.Tema != DetectorNoticias.TemaResultado)
                cuerpo.Add($"El cambio típico de {HechosNota.Grupo(noticia)} en el mismo plazo fue {{{{{p}.pares}}}}.");
            cuerpo.AddRange(noticia.Relacionadas.Select(r => $"Además, {HechosNota.Indicador(r.Tema)}: " +
                $"{{{{{HechosNota.Prefijo(r)}.anterior}}}} en {{{{{HechosNota.Prefijo(r)}.fecha_anterior}}}} y {{{{{HechosNota.Prefijo(r)}.actual}}}} en {{{{fecha}}}}."));
            return new BorradorNota(noticia.Titular,
                $"Los datos de {{{{entidad}}}} al corte de {{{{fecha}}}} muestran un cambio relevante en este indicador: {HechosNota.Indicador(noticia.Tema)}.",
                cuerpo);
        }

        private static BorradorNota? Leer(string respuesta)
        {
            try
            {
                using var json = JsonDocument.Parse(respuesta);
                var raiz = json.RootElement;
                if (raiz.ValueKind != JsonValueKind.Object
                    || !raiz.TryGetProperty("titular", out var t) || t.ValueKind != JsonValueKind.String
                    || !raiz.TryGetProperty("entradilla", out var e) || e.ValueKind != JsonValueKind.String
                    || !raiz.TryGetProperty("cuerpo", out var c) || c.ValueKind != JsonValueKind.Array
                    || c.EnumerateArray().Any(p => p.ValueKind != JsonValueKind.String))
                    return null;

                var borrador = new BorradorNota(t.GetString()!.Trim(), e.GetString()!.Trim(),
                    c.EnumerateArray().Select(p => p.GetString()!.Trim()).ToList());
                return borrador.Cuerpo.Count == 0 || borrador.Partes.Any(p => p.Length == 0) ? null : borrador;
            }
            catch (JsonException)
            {
                return null;
            }
        }

        private static void Prohibido(Regex regla, string texto, string que, List<string> errores)
        {
            var palabras = regla.Matches(texto).Select(m => m.Value.ToLowerInvariant()).Distinct().ToList();
            if (palabras.Count > 0)
                errores.Add($"No se permiten {que}: {string.Join(", ", palabras)}.");
        }

        /// <summary>El titular solo habla de alzas cuando hubo una baja, o al revés.</summary>
        private static bool SentidoContrario(string titular, NoticiaDTO noticia)
        {
            // El resultado es un paso de ganancia a pérdida: no sube ni baja.
            if (noticia.Tema == DetectorNoticias.TemaResultado)
                return false;
            var texto = Texto.Normalizar(ReMarcador().Replace(titular, " "));
            bool alza = ReAlza().IsMatch(texto), baja = ReBaja().IsMatch(texto);
            return noticia.Cambio > 0 ? baja && !alza : alza && !baja;
        }

        private static Dictionary<string, string> Valores(IReadOnlyList<HechoDTO> hechos) =>
            hechos.ToDictionary(h => h.Marcador, h => h.Valor, StringComparer.Ordinal);

        private static string Sustituir(string texto, Dictionary<string, string> valores) =>
            ReSustituir().Replace(texto, m =>
            {
                var valor = valores[m.Groups["marcador"].Value];
                return m.Groups["inicio"].Success
                    ? m.Groups["inicio"].Value + char.ToUpperInvariant(valor[0]) + valor[1..]
                    : valor;
            });
    }
}
