namespace BackendDF.Data.Repositorios
{
    /// <summary>Resultado de <c>api.ObtenerVentana</c>: rango de meses de la BD y firma de la carga.</summary>
    /// <param name="Desde">Primer mes con datos (<c>yyyy-MM</c>).</param>
    /// <param name="Hasta">Último mes con datos (<c>yyyy-MM</c>).</param>
    /// <param name="Firma">Cambia con cada recarga del ETL (mes nuevo, filas o saldos distintos).</param>
    public sealed record VentanaBd(string Desde, string Hasta, int Meses, int MesesConDatos, long FilasB11, string Firma);

    /// <summary>Fila de <c>api.ListarIfi</c>.</summary>
    public sealed record IfiBd(int IfiId, string Ruc, string? Nombre, string? TipoEntidad, int? Segmento);

    /// <summary>Fila de <c>api.ListarCuadros</c>: un cuadro del catálogo (Fase 2).</summary>
    /// <param name="Ambito">"ENTIDAD" | "SECTOR".</param>
    /// <param name="FechasJson">true = no sale del .sav: conserva las fechas del JSON (convención C1).</param>
    /// <param name="Variantes">Variantes de plantilla del cuadro ('*', 'BP', 'COOP:2'…).</param>
    /// <param name="FilasBd">Filas con fórmula (SUMA/RATIO), todas las variantes; null si la BD no lo informa (antes de db/fase3/08).</param>
    /// <param name="FilasJson">Filas pendientes (Calculo = JSON); ídem.</param>
    public sealed record CuadroBd(string Id, string Titulo, string? Unidad, string Ambito, string Tipo, string Frecuencia,
        bool FechasJson, int Orden, string[] Variantes, int? FilasBd = null, int? FilasJson = null)
    {
        public bool EsDeEntidad => string.Equals(Ambito, "ENTIDAD", StringComparison.OrdinalIgnoreCase);

        /// <summary>"bd" | "json" | "mixto" según sus filas; null si la BD no informa los conteos.</summary>
        public string? Origen => (FilasBd, FilasJson) switch
        {
            (null, _) or (_, null) => null,
            (_, 0) => Logic.Dominio.OrigenDatos.Bd,
            (0, _) => Logic.Dominio.OrigenDatos.Json,
            _ => Logic.Dominio.OrigenDatos.Mixto
        };

        /// <summary>Variante a usar: exacta, luego solo tipos (antes de ':'), luego '*' (igual que <c>api.fnResolverVariante</c>).</summary>
        public string ResolverVariante(string? clave)
        {
            if (clave is not null && Variantes.Contains(clave, StringComparer.Ordinal))
                return clave;
            var tipos = clave?.Split(':')[0];
            return tipos is not null && Variantes.Contains(tipos, StringComparer.Ordinal) ? tipos : "*";
        }
    }

    /// <summary>Fila de una plantilla del catálogo (<c>api.ObtenerPlantilla</c>), con su texto ya resuelto.</summary>
    /// <param name="Calculo">"SUMA" | "RATIO" (valor calculado por el SP) | "JSON" (valor pendiente: lo aporta el JSON).</param>
    /// <param name="OperacionN">Operación en el tiempo sobre ΣN (<c>db/fase3/03_operaciones_tiempo.sql</c>); "NIVEL" = ninguna.</param>
    /// <param name="OperacionD">Ídem sobre ΣD (solo RATIO).</param>
    /// <param name="OperacionTermino">
    /// Operación de los términos de la fila (<c>CuadroFilaTermino.Operacion</c>: VARIACION_1, ALZA_1 o BAJA_1, que se
    /// aplica a cada cuenta antes de sumar, p. ej. fuentes y usos de EFI04); null si no hay.
    /// </param>
    public sealed record FilaCatalogoBd(int FilaId, string Variante, string IdSub, int Orden, string? Codigo, string? CodigoBase,
        string? Grupo, string? Variable, int Nivel, string? SegmentoCredito, string? Unidad, string Calculo,
        string OperacionN = OperacionTiempo.Nivel, string OperacionD = OperacionTiempo.Nivel, string? OperacionTermino = null)
    {
        public bool EsCalculada => Calculo is "SUMA" or "RATIO";

        /// <summary>Clave de los valores en <see cref="CuadroCalculadoBd.Valores"/>.</summary>
        public string ClaveValor => FilaId.ToString(System.Globalization.CultureInfo.InvariantCulture);

        /// <summary>
        /// Último mes que queda sin valor porque la BD no tiene los meses anteriores que pide la
        /// operación, si la BD empieza en <paramref name="desde"/>; null si la fila no los necesita.
        /// </summary>
        public string? SinHistoriaHasta(string desde)
        {
            if (!EsCalculada)
                return null;
            var n = OperacionTiempo.SinHistoriaHasta(OperacionN, desde);
            var d = Calculo == "RATIO" ? OperacionTiempo.SinHistoriaHasta(OperacionD, desde) : null;
            var t = OperacionTiempo.SinHistoriaHasta(OperacionTermino, desde);
            var max = string.CompareOrdinal(n, d) >= 0 ? n : d;
            return string.CompareOrdinal(max, t) >= 0 ? max : t;
        }
    }

    /// <summary>Operaciones en el tiempo del catálogo (columnas <c>OperacionN</c> / <c>OperacionD</c>).</summary>
    public static class OperacionTiempo
    {
        public const string Nivel = "NIVEL";

        /// <summary>
        /// Último mes sin valor por falta de historia si la BD empieza en <paramref name="desde"/> (<c>yyyy-MM</c>):
        /// t−1 → el primer mes; t−12 → los primeros 12; promedio desde diciembre del año anterior → hasta
        /// diciembre del primer año (en ROA, diciembre igual tiene valor: la marca solo explica los vacíos).
        /// </summary>
        public static string? SinHistoriaHasta(string? operacion, string desde) => operacion switch
        {
            "VARIACION_1" or "RETARDO_1" or "ALZA_1" or "BAJA_1" => desde,
            "VARIACION_12" or "RETARDO_12" => Logic.Dominio.Periodos.RestarMeses(desde, -11),
            "PROMEDIO_DIC" or "PROMEDIO_DIC_ROA" or "BASE_ROE_DIC" => desde[..4] + "-12",
            _ => null   // NIVEL, ANUALIZADO: no usan meses anteriores
        };
    }

    /// <summary>
    /// Resultado de <c>api.ObtenerCuadroEntidad</c> / <c>api.ObtenerCuadroSector</c>: la plantilla en
    /// orden y los valores de las filas calculadas (por <see cref="FilaCatalogoBd.ClaveValor"/>), ya
    /// escalados a las unidades publicadas.
    /// </summary>
    public sealed record CuadroCalculadoBd(IReadOnlyList<FilaCatalogoBd> Filas, SeriesBd Valores);

    /// <summary>Plantilla de un cuadro para una variante (para la carga masiva de REP01).</summary>
    public sealed record PlantillaBd(IReadOnlyList<FilaCatalogoBd> Filas);

    /// <summary>
    /// Estado del precálculo para una firma de B11 (<c>api.ObtenerEstadoCalculo</c>, <c>db/fase4</c>).
    /// </summary>
    /// <param name="CargaLista">Última carga LISTA de esa firma; null si no hay.</param>
    /// <param name="CuadrosVigentes">Cuadros de esa carga cuya fórmula no cambió desde que se calcularon.</param>
    /// <param name="EnCurso">Hay un cálculo corriendo (en esta u otra instancia).</param>
    /// <param name="Sectores">Filtro del sector → SectorID con que se guardaron sus valores.</param>
    public sealed record EstadoCalculoBd(int? CargaLista, DateTime? FinLista, int? UltimaCarga, string? UltimaFirma, string? UltimoEstado,
        DateTime? UltimoInicio, DateTime? UltimoFin, string? UltimoMensaje, bool EnCurso,
        IReadOnlyList<string> CuadrosVigentes, IReadOnlyDictionary<string, int> Sectores);

    /// <summary>Resultado de <c>api.CalcularCuadros</c>: LISTA u OCUPADO (otra ejecución en curso).</summary>
    public sealed record ResultadoCalculoBd(int? CargaId, string Estado, string? Mensaje);

    /// <summary>
    /// Serie guardada por el precálculo (<c>dbo.CuadroValor</c>): valores mes a mes desde <see cref="Desde"/>;
    /// NaN = mes sin valor.
    /// </summary>
    public sealed record SeriePrecalculadaBd(int Unidad, string IdSub, int FilaId, string Desde, double[] Valores)
    {
        private static ReadOnlySpan<byte> Blancos => " \t\r\n"u8;

        /// <summary>
        /// Lee la serie que guarda <c>dbo.EmpaquetarSeries</c>: <c>COMPRESS</c> (gzip) del arreglo JSON
        /// <c>[1.2000000000000000e+002,0,null,…]</c>. Viaja comprimida porque en una lectura lo que más tarda
        /// es el envío desde la BD: la mitad de los valores son ceros.
        /// </summary>
        public static double[] LeerSerieComprimida(byte[] gzip)
        {
            using var origen = new MemoryStream(gzip, writable: false);
            using var descompresor = new System.IO.Compression.GZipStream(origen, System.IO.Compression.CompressionMode.Decompress);
            var buffer = System.Buffers.ArrayPool<byte>.Shared.Rent(Math.Max(1024, gzip.Length * 8));
            try
            {
                var largo = 0;
                while (true)
                {
                    if (largo == buffer.Length)
                    {
                        var mayor = System.Buffers.ArrayPool<byte>.Shared.Rent(buffer.Length * 2);
                        buffer.AsSpan(0, largo).CopyTo(mayor);
                        System.Buffers.ArrayPool<byte>.Shared.Return(buffer);
                        buffer = mayor;
                    }
                    var leidos = descompresor.Read(buffer, largo, buffer.Length - largo);
                    if (leidos == 0)
                        break;
                    largo += leidos;
                }
                return LeerSerie(buffer.AsSpan(0, largo));
            }
            finally
            {
                System.Buffers.ArrayPool<byte>.Shared.Return(buffer);
            }
        }

        /// <summary>Lee el arreglo JSON sin comprimir, en texto (primera versión de <c>dbo.CuadroValor</c>).</summary>
        public static double[] LeerSerie(string serie) => LeerSerie(System.Text.Encoding.UTF8.GetBytes(serie));

        /// <summary>Lee el arreglo JSON en UTF-8: <c>[1.2e+002,0,null,…]</c>; null = mes sin valor (NaN).</summary>
        public static double[] LeerSerie(ReadOnlySpan<byte> utf8)
        {
            var texto = utf8.Trim(Blancos);
            if (texto.Length < 2 || texto[0] != (byte)'[' || texto[^1] != (byte)']')
                throw new FormatException($"Serie precalculada mal formada: {System.Text.Encoding.UTF8.GetString(texto[..Math.Min(texto.Length, 40)])}");
            texto = texto[1..^1].Trim(Blancos);
            if (texto.IsEmpty)
                return [];

            var valores = new List<double>(48);
            while (true)
            {
                var coma = texto.IndexOf((byte)',');
                var parte = (coma < 0 ? texto : texto[..coma]).Trim(Blancos);
                valores.Add(parte.SequenceEqual("null"u8)
                    ? double.NaN
                    : double.Parse(parte, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture));
                if (coma < 0)
                    break;
                texto = texto[(coma + 1)..];
            }
            return [.. valores];
        }
    }

    /// <summary>
    /// Serie del precálculo tal como llega de la BD, todavía sin leer: <c>COMPRESS</c> del arreglo o, en la
    /// primera versión de <c>dbo.CuadroValor</c>, el texto en UTF-8. Así se guardan las series de toda una
    /// entidad (pocos bytes por serie) y cada cuadro lee solo las suyas cuando se pide.
    /// </summary>
    public sealed record SerieGuardadaBd(int Unidad, string IdSub, int FilaId, string Desde, byte[] Datos, bool Comprimida)
    {
        public SeriePrecalculadaBd Leer() => new(Unidad, IdSub, FilaId, Desde,
            Comprimida ? SeriePrecalculadaBd.LeerSerieComprimida(Datos) : SeriePrecalculadaBd.LeerSerie(Datos.AsSpan()));
    }

    /// <summary>
    /// Series por código (cuenta o indicador) sobre un eje ordenado de meses. Los valores van en
    /// las unidades de la BD (USD, fracciones); <see cref="double.NaN"/> = sin fila en la BD.
    /// </summary>
    public sealed class SeriesBd
    {
        public static readonly SeriesBd Vacia = new([], new Dictionary<string, double[]>(StringComparer.OrdinalIgnoreCase));

        private readonly Dictionary<string, double[]> _valores;

        public SeriesBd(string[] periodos, Dictionary<string, double[]> valores)
        {
            Periodos = periodos;
            _valores = valores;
        }

        /// <summary>Eje de meses ordenado (orden ordinal = cronológico).</summary>
        public string[] Periodos { get; }

        public int Cantidad => _valores.Count;

        /// <summary>Códigos con serie (cuentas, indicadores o ids de fila).</summary>
        public IEnumerable<string> Codigos => _valores.Keys;

        public bool TryObtener(string codigo, out double[] valores) => _valores.TryGetValue(codigo, out valores!);

        /// <summary>
        /// Arma las series de un cuadro precalculado: clave = fila del catálogo, eje = todos los meses que
        /// cubren las series. Un mes sin valor queda NaN, igual que en el cálculo en vivo.
        /// </summary>
        public static SeriesBd DesdePrecalculo(IReadOnlyCollection<SeriePrecalculadaBd> series)
        {
            if (series.Count == 0)
                return Vacia;

            string? desde = null, hasta = null;
            foreach (var s in series)
            {
                if (s.Valores.Length == 0)
                    continue;
                var fin = Logic.Dominio.Periodos.SumarMeses(s.Desde, s.Valores.Length - 1);
                if (desde is null || string.CompareOrdinal(s.Desde, desde) < 0)
                    desde = s.Desde;
                if (hasta is null || string.CompareOrdinal(fin, hasta) > 0)
                    hasta = fin;
            }
            if (desde is null || hasta is null)
                return Vacia;

            var periodos = Logic.Dominio.Periodos.Meses(desde, hasta);
            var indice = new Dictionary<string, int>(periodos.Length, StringComparer.Ordinal);
            for (var i = 0; i < periodos.Length; i++)
                indice[periodos[i]] = i;

            var valores = new Dictionary<string, double[]>(series.Count, StringComparer.OrdinalIgnoreCase);
            foreach (var s in series)
            {
                if (s.Valores.Length == 0)
                    continue;
                var serie = new double[periodos.Length];
                Array.Fill(serie, double.NaN);
                Array.Copy(s.Valores, 0, serie, indice[s.Desde], s.Valores.Length);
                valores[s.FilaId.ToString(System.Globalization.CultureInfo.InvariantCulture)] = serie;
            }
            return new SeriesBd(periodos, valores);
        }

        /// <summary>Arma las series a partir de filas (código, período, valor) en cualquier orden.</summary>
        public static SeriesBd Construir(IReadOnlyCollection<(string Codigo, string Periodo, double Valor)> filas)
        {
            if (filas.Count == 0)
                return Vacia;

            var periodos = filas.Select(f => f.Periodo).Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray();
            var indice = new Dictionary<string, int>(periodos.Length, StringComparer.Ordinal);
            for (var i = 0; i < periodos.Length; i++)
                indice[periodos[i]] = i;

            var valores = new Dictionary<string, double[]>(StringComparer.OrdinalIgnoreCase);
            foreach (var (codigo, periodo, valor) in filas)
            {
                if (!valores.TryGetValue(codigo, out var serie))
                {
                    serie = new double[periodos.Length];
                    Array.Fill(serie, double.NaN);
                    valores[codigo] = serie;
                }
                serie[indice[periodo]] = valor;
            }
            return new SeriesBd(periodos, valores);
        }
    }
}
