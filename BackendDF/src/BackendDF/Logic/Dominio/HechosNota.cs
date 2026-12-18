using System.Globalization;
using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Dominio
{
    /// <summary>
    /// Los hechos que una nota puede citar, ya formateados. Cada uno tiene un marcador
    /// (<c>{{morosidad_mes.actual}}</c>): la IA solo escribe marcadores, así que no puede inventar,
    /// redondear ni calcular una cifra.
    /// </summary>
    public static class HechosNota
    {
        private static readonly string[] Meses =
        [
            "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio",
            "agosto", "septiembre", "octubre", "noviembre", "diciembre"
        ];

        private static readonly NumberFormatInfo Formato = new() { NumberDecimalSeparator = ",", NumberGroupSeparator = "." };

        /// <param name="activo">Activo de la entidad en el corte, en USD millones.</param>
        public static IReadOnlyList<HechoDTO> De(NoticiaDTO noticia, double? activo)
        {
            var hechos = new List<HechoDTO>
            {
                new("entidad", "Nombre de la entidad", Nombre(noticia)),
                new("fecha", "Corte de los datos", MesTexto(noticia.Fecha))
            };
            if (activo is > 0)
                hechos.Add(new("activo", "Activo total de la entidad en el corte (su tamaño)", Millones(activo.Value, 2)));

            foreach (var n in noticia.Relacionadas.Prepend(noticia))
            {
                var p = Prefijo(n);
                var que = Indicador(n.Tema);
                hechos.Add(new($"{p}.fecha_anterior", $"Corte con el que se compara: {que}", MesTexto(n.FechaComparacion)));
                hechos.Add(new($"{p}.anterior", $"{que}: valor en el corte anterior", Valor(n, n.ValorAnterior)));
                hechos.Add(new($"{p}.actual", $"{que}: valor en el corte actual", Valor(n, n.ValorActual)));
                // En el resultado la noticia es el cambio de signo: la diferencia no aporta.
                if (n.Tema != DetectorNoticias.TemaResultado)
                    hechos.Add(new($"{p}.cambio", $"{que}: cuánto {(n.Cambio > 0 ? "SUBIÓ" : "BAJÓ")}, sin signo", Magnitud(n, Math.Abs(n.Cambio))));
                if (n.MedianaPares is { } mediana && n.Tema != DetectorNoticias.TemaResultado)
                    hechos.Add(new($"{p}.pares", $"{que}: cambio típico (mediana) de {Grupo(n)} en el mismo plazo", CambioPares(n, mediana)));
            }
            return hechos;
        }

        /// <summary>Prefijo de los marcadores de una regla: <c>morosidad_mes</c>.</summary>
        public static string Prefijo(NoticiaDTO n) => n.Regla.ToLowerInvariant();

        /// <summary>El grupo de pares con su artículo: "los bancos", "las cooperativas".</summary>
        public static string Grupo(NoticiaDTO n) => $"{(n.GrupoPares == "bancos" ? "los" : "las")} {n.GrupoPares}";

        public static string Indicador(string tema) => tema switch
        {
            "morosidad" => "morosidad de la cartera",
            "depositos" => "depósitos del público",
            "cartera" => "cartera neta de créditos",
            "roa" => "ROA (rentabilidad sobre el activo)",
            "roe" => "ROE (rentabilidad sobre el patrimonio)",
            DetectorNoticias.TemaResultado => "resultado acumulado del año",
            _ => "puesto por activos entre las entidades del catálogo"
        };

        /// <summary><c>2026-07</c> → "julio de 2026".</summary>
        public static string MesTexto(string periodo) =>
            $"{Meses[int.Parse(periodo.AsSpan(5, 2), CultureInfo.InvariantCulture) - 1]} de {periodo[..4]}";

        /// <summary>El catálogo trae nombres con espacios dobles.</summary>
        private static string Nombre(NoticiaDTO n) => string.Join(' ', n.Nombre.Split(' ', StringSplitOptions.RemoveEmptyEntries));

        private static string Valor(NoticiaDTO n, double valor) => n.UnidadCambio switch
        {
            "pp" => $"{Numero(valor, 2)} %",
            "puestos" => $"puesto {Numero(valor, 0)}",
            "USD millones" => $"una {(valor < 0 ? "pérdida" : "ganancia")} de {Millones(Math.Abs(valor), 3)}",
            _ => Millones(valor, 2)
        };

        private static string Magnitud(NoticiaDTO n, double valor) => n.UnidadCambio switch
        {
            "pp" => $"{Numero(valor, 2)} puntos porcentuales",
            "puestos" => valor == 1 ? "un puesto" : $"{Numero(valor, 0)} puestos",
            _ => $"{Numero(valor, 2)} %"
        };

        private static string CambioPares(NoticiaDTO n, double mediana) =>
            Math.Round(Math.Abs(mediana), 2) == 0
                ? "prácticamente ningún cambio"
                : $"{(mediana > 0 ? "un alza" : "una baja")} de {Magnitud(n, Math.Abs(mediana))}";

        private static string Millones(double valor, int decimales) => $"USD {Numero(valor, decimales)} millones";

        private static string Numero(double valor, int decimales) => valor.ToString("N" + decimales, Formato);
    }
}
