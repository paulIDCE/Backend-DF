using System.Data;
using Microsoft.Data.SqlClient;

namespace BackendDF.Data.Repositorios
{
    /// <summary>
    /// <see cref="IBcoCoopRepositorio"/> con ADO.NET (Microsoft.Data.SqlClient). Cada llamada abre
    /// su conexión (el pool de SqlClient las reutiliza). Las fallas se propagan: la decisión de
    /// caer a los JSON la toma <see cref="FuenteHibrida.FuenteDatosHibrida"/>.
    /// </summary>
    public sealed class BcoCoopRepositorioSql : IBcoCoopRepositorio
    {
        private readonly string _cadena;
        private readonly int _timeoutSegundos;

        public BcoCoopRepositorioSql(string cadenaConexion, int timeoutSegundos)
        {
            _cadena = cadenaConexion;
            _timeoutSegundos = timeoutSegundos;
        }

        public async Task<VentanaBd> ObtenerVentanaAsync(CancellationToken ct)
        {
            VentanaBd? ventana = null;
            await EjecutarAsync("api.ObtenerVentana", null, r => ventana = new VentanaBd(
                r.GetString(r.GetOrdinal("Desde")).Trim(),
                r.GetString(r.GetOrdinal("Hasta")).Trim(),
                Convert.ToInt32(r["Meses"]),
                Convert.ToInt32(r["MesesConDatos"]),
                Convert.ToInt64(r["FilasB11"]),
                Convert.ToString(r["Firma"]) ?? string.Empty), ct);
            return ventana ?? throw new InvalidOperationException("api.ObtenerVentana no devolvió filas (¿B11 vacía?).");
        }

        public async Task<IReadOnlyList<IfiBd>> ListarIfiAsync(CancellationToken ct)
        {
            var lista = new List<IfiBd>();
            await EjecutarAsync("api.ListarIfi", null, r => lista.Add(new IfiBd(
                r.GetInt32(0),
                r.GetString(1).Trim(),
                r.IsDBNull(2) ? null : r.GetString(2),
                r.IsDBNull(3) ? null : r.GetString(3),
                r.IsDBNull(4) ? null : r.GetInt16(4))), ct);
            return lista;
        }

        public async Task<SeriesBd> ObtenerSaldosEntidadAsync(int ifiId, IEnumerable<string>? cuentas, CancellationToken ct)
        {
            var filas = new List<(string, string, double)>();
            await EjecutarAsync("api.ObtenerSaldosEntidad", p =>
            {
                p.Add("@IFIID", SqlDbType.Int).Value = ifiId;
                AgregarLista(p, "@Cuentas", cuentas);
            }, r => filas.Add((r.GetString(0), r.GetString(1), Monto(r, 2))), ct);
            return SeriesBd.Construir(filas);
        }

        public async Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerSaldosEntidadesAsync(IEnumerable<int> ifiIds, IEnumerable<string>? cuentas, CancellationToken ct)
        {
            var ids = ifiIds.Distinct().ToList();
            if (ids.Count == 0)
                return new Dictionary<int, SeriesBd>();

            var porEntidad = new Dictionary<int, List<(string, string, double)>>();
            await EjecutarAsync("api.ObtenerSaldosEntidades", p =>
            {
                AgregarLista(p, "@IFIIDs", ids.Select(i => i.ToString(System.Globalization.CultureInfo.InvariantCulture)));
                AgregarLista(p, "@Cuentas", cuentas);
            }, r =>
            {
                var id = r.GetInt32(0);
                if (!porEntidad.TryGetValue(id, out var filas))
                    porEntidad[id] = filas = [];
                filas.Add((r.GetString(1), r.GetString(2), Monto(r, 3)));
            }, ct);

            return porEntidad.ToDictionary(e => e.Key, e => SeriesBd.Construir(e.Value));
        }

        public async Task<SeriesBd> ObtenerSaldosAgregadoAsync(IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, IEnumerable<string>? cuentas, CancellationToken ct)
        {
            var filas = new List<(string, string, double)>();
            await EjecutarAsync("api.ObtenerSaldosAgregado", p =>
            {
                AgregarLista(p, "@TiposEntidad", tiposEntidad, 100);
                AgregarLista(p, "@Segmentos", segmentos?.Select(s => s.ToString(System.Globalization.CultureInfo.InvariantCulture)), 100);
                AgregarLista(p, "@Cuentas", cuentas);
            }, r => filas.Add((r.GetString(0), r.GetString(1), Monto(r, 2))), ct);
            return SeriesBd.Construir(filas);
        }

        public async Task<SeriesBd> ObtenerIndicadoresEntidadAsync(int ifiId, IEnumerable<string>? codigos, CancellationToken ct)
        {
            var filas = new List<(string, string, double)>();
            await EjecutarAsync("api.ObtenerIndicadoresEntidad", p =>
            {
                p.Add("@IFIID", SqlDbType.Int).Value = ifiId;
                AgregarLista(p, "@Codigos", codigos);
            }, r => filas.Add((r.GetString(0), r.GetString(1), r.IsDBNull(2) ? double.NaN : r.GetDouble(2))), ct);
            return SeriesBd.Construir(filas);
        }

        // ---- Catálogo de cuadros (Fase 2) ----

        public async Task<IReadOnlyList<CuadroBd>> ListarCuadrosAsync(CancellationToken ct)
        {
            var lista = new List<CuadroBd>();
            await EjecutarAsync("api.ListarCuadros", null, r => lista.Add(new CuadroBd(
                r.GetString(r.GetOrdinal("CuadroID")),
                r.GetString(r.GetOrdinal("Titulo")),
                Texto(r, "Unidad"),
                r.GetString(r.GetOrdinal("Ambito")),
                r.GetString(r.GetOrdinal("Tipo")),
                r.GetString(r.GetOrdinal("Frecuencia")),
                r.GetBoolean(r.GetOrdinal("FechasJson")),
                r.GetInt32(r.GetOrdinal("Orden")),
                (Texto(r, "Variantes") ?? "*").Split('|', StringSplitOptions.RemoveEmptyEntries),
                EnteroOpcional(r, "FilasBd"),
                EnteroOpcional(r, "FilasJson"))), ct);
            return lista;
        }

        public async Task<PlantillaBd> ObtenerPlantillaAsync(string cuadro, string? variante, string? idSub, CancellationToken ct)
        {
            var filas = new List<FilaCatalogoBd>();
            await EjecutarAsync("api.ObtenerPlantilla", p =>
            {
                p.Add("@CuadroID", SqlDbType.VarChar, 16).Value = cuadro;
                p.Add("@Variante", SqlDbType.VarChar, 20).Value = (object?)variante ?? DBNull.Value;
                p.Add("@IdSub", SqlDbType.NVarChar, 80).Value = (object?)idSub ?? DBNull.Value;
            }, r => filas.Add(LeerFilaCatalogo(r)), ct);
            return new PlantillaBd(filas);
        }

        public async Task<CuadroCalculadoBd> ObtenerCuadroEntidadAsync(string cuadro, int ifiId, string? idSub, CancellationToken ct)
        {
            var filas = new List<FilaCatalogoBd>();
            var valores = new List<(string, string, double)>();
            await EjecutarVariosAsync("api.ObtenerCuadroEntidad", p =>
            {
                p.Add("@CuadroID", SqlDbType.VarChar, 16).Value = cuadro;
                p.Add("@IFIID", SqlDbType.Int).Value = ifiId;
                p.Add("@IdSub", SqlDbType.NVarChar, 80).Value = (object?)idSub ?? DBNull.Value;
            }, ct,
                r => filas.Add(LeerFilaCatalogo(r)),
                r => valores.Add((Clave(r.GetInt32(1)), r.GetString(2), Flotante(r, 3))));   // IFIID, CuadroFilaID, Periodo, Valor
            return new CuadroCalculadoBd(filas, SeriesBd.Construir(valores));
        }

        public async Task<CuadroCalculadoBd> ObtenerCuadroSectorAsync(string cuadro, IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, string? idSub, CancellationToken ct)
        {
            var filas = new List<FilaCatalogoBd>();
            var valores = new List<(string, string, double)>();
            await EjecutarVariosAsync("api.ObtenerCuadroSector", p =>
            {
                p.Add("@CuadroID", SqlDbType.VarChar, 16).Value = cuadro;
                AgregarLista(p, "@TiposEntidad", tiposEntidad, 100);
                AgregarLista(p, "@Segmentos", segmentos?.Select(s => s.ToString(System.Globalization.CultureInfo.InvariantCulture)), 100);
                p.Add("@IdSub", SqlDbType.NVarChar, 80).Value = (object?)idSub ?? DBNull.Value;
            }, ct,
                r => filas.Add(LeerFilaCatalogo(r)),
                r => valores.Add((Clave(r.GetInt32(0)), r.GetString(1), Flotante(r, 2))));   // CuadroFilaID, Periodo, Valor
            return new CuadroCalculadoBd(filas, SeriesBd.Construir(valores));
        }

        public async Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerValoresCuadroEntidadesAsync(string cuadro, IEnumerable<int> ifiIds, string? idSub, CancellationToken ct)
        {
            var ids = ifiIds.Distinct().ToList();
            if (ids.Count == 0)
                return new Dictionary<int, SeriesBd>();

            var porEntidad = new Dictionary<int, List<(string, string, double)>>();
            await EjecutarAsync("api.ObtenerValoresCuadroEntidades", p =>
            {
                p.Add("@CuadroID", SqlDbType.VarChar, 16).Value = cuadro;
                AgregarLista(p, "@IFIIDs", ids.Select(i => i.ToString(System.Globalization.CultureInfo.InvariantCulture)));
                p.Add("@IdSub", SqlDbType.NVarChar, 80).Value = (object?)idSub ?? DBNull.Value;
            }, r =>
            {
                var id = r.GetInt32(0);
                if (!porEntidad.TryGetValue(id, out var filas))
                    porEntidad[id] = filas = [];
                filas.Add((Clave(r.GetInt32(1)), r.GetString(2), Flotante(r, 3)));
            }, ct);
            return porEntidad.ToDictionary(e => e.Key, e => SeriesBd.Construir(e.Value));
        }

        // ---- Precálculo (Fase 4) ----

        public async Task<EstadoCalculoBd> ObtenerEstadoCalculoAsync(string firmaB11, CancellationToken ct)
        {
            EstadoCalculoBd? estado = null;
            var vigentes = new List<string>();
            var sectores = new Dictionary<string, int>(StringComparer.Ordinal);
            await EjecutarVariosAsync("api.ObtenerEstadoCalculo", p => p.Add("@FirmaB11", SqlDbType.VarChar, 100).Value = firmaB11, ct,
                r => estado = new EstadoCalculoBd(
                    EnteroNulo(r, "CargaLista"), FechaNula(r, "FinLista"), EnteroNulo(r, "UltimaCarga"), Texto(r, "UltimaFirma"),
                    Texto(r, "UltimoEstado"), FechaNula(r, "UltimoInicio"), FechaNula(r, "UltimoFin"), Texto(r, "UltimoMensaje"),
                    r.GetBoolean(r.GetOrdinal("EnCurso")), vigentes, sectores),
                r => vigentes.Add(r.GetString(0)),
                r => sectores[r.GetString(1)] = r.GetByte(0));
            return estado ?? throw new InvalidOperationException("api.ObtenerEstadoCalculo no devolvió el estado.");
        }

        public async Task<ResultadoCalculoBd> CalcularCuadrosAsync(IEnumerable<int> ifiIds, int lote, CancellationToken ct)
        {
            ResultadoCalculoBd? resultado = null;
            await EjecutarConTimeoutAsync("api.CalcularCuadros", p =>
            {
                AgregarLista(p, "@IFIIDs", ifiIds.Distinct().Select(i => i.ToString(System.Globalization.CultureInfo.InvariantCulture)));
                p.Add("@Lote", SqlDbType.Int).Value = lote;
            }, 0, ct,
                [r => resultado = new ResultadoCalculoBd(EnteroNulo(r, "CargaID"), r.GetString(r.GetOrdinal("Estado")), Texto(r, "Mensaje"))]);
            return resultado ?? throw new InvalidOperationException("api.CalcularCuadros no devolvió resultado.");
        }

        public async Task<IReadOnlyList<SeriePrecalculadaBd>> ObtenerValoresPrecalculadosAsync(int cargaId, string cuadro,
            IEnumerable<int>? unidades, string? idSub, CancellationToken ct)
        {
            var series = new List<SeriePrecalculadaBd>();
            await EjecutarAsync("api.ObtenerValoresPrecalculados", p =>
            {
                p.Add("@CargaID", SqlDbType.Int).Value = cargaId;
                p.Add("@CuadroID", SqlDbType.VarChar, 16).Value = cuadro;
                AgregarLista(p, "@Unidades", unidades?.Select(u => u.ToString(System.Globalization.CultureInfo.InvariantCulture)));
                p.Add("@IdSub", SqlDbType.NVarChar, 80).Value = (object?)idSub ?? DBNull.Value;
            }, r => series.Add(new SeriePrecalculadaBd(r.GetInt32(0), r.GetString(1), r.GetInt32(2), r.GetString(3).Trim(),
                // Comprimida (db/fase4 desde el 2026-11-16) o en texto (primera versión, antes de volver a ejecutar 01).
                r.GetFieldType(4) == typeof(byte[])
                    ? SeriePrecalculadaBd.LeerSerieComprimida(r.GetFieldValue<byte[]>(4))
                    : SeriePrecalculadaBd.LeerSerie(r.GetString(4)))), ct);
            return series;
        }

        public async Task<IReadOnlyDictionary<string, IReadOnlyList<SerieGuardadaBd>>> ObtenerSeriesGuardadasAsync(int cargaId,
            IReadOnlyList<string> cuadros, int unidad, CancellationToken ct)
        {
            var salida = new Dictionary<string, IReadOnlyList<SerieGuardadaBd>>(StringComparer.OrdinalIgnoreCase);
            if (cuadros.Count == 0)
                return salida;

            // Un EXEC del procedimiento de siempre por cuadro, en un mismo lote: un solo viaje a la BD y ningún
            // cambio en ella. Los identificadores van como parámetros, nunca en el texto.
            var texto = new System.Text.StringBuilder();
            for (var i = 0; i < cuadros.Count; i++)
                texto.Append("EXEC api.ObtenerValoresPrecalculados @CargaID = @CargaID, @CuadroID = @C")
                    .Append(i.ToString(System.Globalization.CultureInfo.InvariantCulture)).Append(", @Unidades = @Unidades;\n");

            await using var conexion = new SqlConnection(_cadena);
            await conexion.OpenAsync(ct);
            await using var comando = new SqlCommand(texto.ToString(), conexion) { CommandTimeout = _timeoutSegundos };
            comando.Parameters.Add("@CargaID", SqlDbType.Int).Value = cargaId;
            comando.Parameters.Add("@Unidades", SqlDbType.VarChar, -1).Value = unidad.ToString(System.Globalization.CultureInfo.InvariantCulture);
            for (var i = 0; i < cuadros.Count; i++)
                comando.Parameters.Add($"@C{i.ToString(System.Globalization.CultureInfo.InvariantCulture)}", SqlDbType.VarChar, 16).Value = cuadros[i];

            await using var lector = await comando.ExecuteReaderAsync(ct);
            var leidos = 0;
            do
            {
                if (leidos == cuadros.Count)
                    break;
                // Comprimida (db/fase4 desde el 2026-11-16) o en texto (primera versión, antes de volver a ejecutar 01).
                var comprimida = lector.GetFieldType(4) == typeof(byte[]);
                var series = new List<SerieGuardadaBd>();
                while (await lector.ReadAsync(ct))
                    series.Add(new SerieGuardadaBd(lector.GetInt32(0), lector.GetString(1), lector.GetInt32(2), lector.GetString(3).Trim(),
                        comprimida ? lector.GetFieldValue<byte[]>(4) : System.Text.Encoding.UTF8.GetBytes(lector.GetString(4)), comprimida));
                salida[cuadros[leidos++]] = series;
            }
            while (await lector.NextResultAsync(ct));

            if (leidos != cuadros.Count)
                throw new InvalidOperationException($"api.ObtenerValoresPrecalculados devolvió {leidos} resultsets para {cuadros.Count} cuadros.");
            return salida;
        }

        private static int? EnteroNulo(SqlDataReader r, string columna)
        {
            var i = r.GetOrdinal(columna);
            return r.IsDBNull(i) ? null : Convert.ToInt32(r.GetValue(i), System.Globalization.CultureInfo.InvariantCulture);
        }

        private static DateTime? FechaNula(SqlDataReader r, string columna)
        {
            var i = r.GetOrdinal(columna);
            return r.IsDBNull(i) ? null : DateTime.SpecifyKind(r.GetDateTime(i), DateTimeKind.Utc);
        }

        private static FilaCatalogoBd LeerFilaCatalogo(SqlDataReader r) => new(
            r.GetInt32(r.GetOrdinal("CuadroFilaID")),
            r.GetString(r.GetOrdinal("Variante")),
            r.GetString(r.GetOrdinal("IdSub")),
            r.GetInt32(r.GetOrdinal("Orden")),
            Texto(r, "Codigo"),
            Texto(r, "CodigoBase"),
            Texto(r, "Grupo"),
            Texto(r, "Variable"),
            r.GetByte(r.GetOrdinal("Nivel")),
            Texto(r, "SegmentoCredito"),
            Texto(r, "Unidad"),
            r.GetString(r.GetOrdinal("Calculo")),
            Operacion(r, "OperacionN"),
            Operacion(r, "OperacionD"),
            // Operación por término (db/fase3/03 desde el 2026-11-18); null si no hay o la BD aún no la tiene.
            Opcional(r, "OperacionTermino") is { } ot && !r.IsDBNull(ot) ? r.GetString(ot) : null);

        /// <summary>Columna de operación en el tiempo; "NIVEL" si la BD aún no la tiene (antes de db/fase3/03).</summary>
        private static string Operacion(SqlDataReader r, string columna) =>
            Opcional(r, columna) is { } i && !r.IsDBNull(i) ? r.GetString(i) : OperacionTiempo.Nivel;

        /// <summary>Entero de una columna que la BD puede no tener todavía (antes de db/fase3/08); null si falta.</summary>
        private static int? EnteroOpcional(SqlDataReader r, string columna) =>
            Opcional(r, columna) is { } i && !r.IsDBNull(i) ? r.GetInt32(i) : null;

        /// <summary>Índice de una columna que agrega un script de fase 3, o null si la BD aún no la tiene.</summary>
        private static int? Opcional(SqlDataReader r, string columna)
        {
            for (var i = 0; i < r.FieldCount; i++)
                if (string.Equals(r.GetName(i), columna, StringComparison.OrdinalIgnoreCase))
                    return i;
            return null;
        }

        private static string Clave(int filaId) => filaId.ToString(System.Globalization.CultureInfo.InvariantCulture);

        private static string? Texto(SqlDataReader r, string columna)
        {
            var i = r.GetOrdinal(columna);
            return r.IsDBNull(i) ? null : r.GetString(i);
        }

        /// <summary>float NULL → NaN (sin valor, nunca 0).</summary>
        private static double Flotante(SqlDataReader r, int columna) =>
            r.IsDBNull(columna) ? double.NaN : r.GetDouble(columna);

        private Task EjecutarAsync(string procedimiento, Action<SqlParameterCollection>? parametros, Action<SqlDataReader> leerFila, CancellationToken ct) =>
            EjecutarConTimeoutAsync(procedimiento, parametros, _timeoutSegundos, ct, [leerFila]);

        /// <summary>Ejecuta el procedimiento y lee cada resultset con su lector, en orden.</summary>
        private Task EjecutarVariosAsync(string procedimiento, Action<SqlParameterCollection>? parametros, CancellationToken ct, params Action<SqlDataReader>[] lectores) =>
            EjecutarConTimeoutAsync(procedimiento, parametros, _timeoutSegundos, ct, lectores);

        /// <summary>Igual que <see cref="EjecutarVariosAsync"/> con un límite de tiempo propio (0 = sin límite).</summary>
        private async Task EjecutarConTimeoutAsync(string procedimiento, Action<SqlParameterCollection>? parametros, int timeoutSegundos,
            CancellationToken ct, Action<SqlDataReader>[] lectores)
        {
            await using var conexion = new SqlConnection(_cadena);
            await conexion.OpenAsync(ct);
            await using var comando = new SqlCommand(procedimiento, conexion)
            {
                CommandType = CommandType.StoredProcedure,
                CommandTimeout = timeoutSegundos
            };
            parametros?.Invoke(comando.Parameters);

            await using var lector = await comando.ExecuteReaderAsync(ct);
            for (var i = 0; i < lectores.Length; i++)
            {
                if (i > 0 && !await lector.NextResultAsync(ct))
                    throw new InvalidOperationException($"{procedimiento} devolvió menos resultsets de los esperados ({lectores.Length}).");
                while (await lector.ReadAsync(ct))
                    lectores[i](lector);
            }
        }

        /// <summary>Lista como texto separado por comas; null (sin filtro) si no se indica.</summary>
        private static void AgregarLista(SqlParameterCollection p, string nombre, IEnumerable<string>? valores, int largo = -1)
        {
            var texto = valores is null ? null : string.Join(',', valores);
            p.Add(nombre, SqlDbType.VarChar, largo).Value = (object?)texto ?? DBNull.Value;
        }

        /// <summary>money → double; NULL → NaN (sin dato, nunca 0).</summary>
        private static double Monto(SqlDataReader r, int columna) =>
            r.IsDBNull(columna) ? double.NaN : (double)r.GetDecimal(columna);
    }
}
