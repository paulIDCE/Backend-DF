using BackendDF.Data.FuenteSql;
using BackendDF.Data.Repositorios;
using BackendDF.Models.Entities;

namespace BackendDF.Data.FuenteHibrida
{
    /// <summary>
    /// Precálculo de cuadros (<c>db/fase4</c>): "calcular al cargar, leer al servir".
    ///
    /// Ruta de una petición: memoria (<c>Calculados</c>) → valores precalculados (una búsqueda en
    /// <c>dbo.CuadroValor</c>) → cálculo en vivo (el SP de siempre) → JSON si SQL falla. Así ninguna
    /// petición calcula fórmulas cuando hay una carga precalculada vigente.
    ///
    /// Cuándo se usa: con <see cref="Configuration.PrecalculoSettings.Habilitado"/>, para los cuadros que
    /// <c>api.ObtenerEstadoCalculo</c> informa como vigentes (calculados para la firma actual de B11 y con la
    /// misma fórmula que hoy). Los demás se calculan en vivo, como antes.
    ///
    /// Cuándo se calcula: al ver una carga nueva (o cuadros cambiados) sin precálculo, la API lanza
    /// <c>api.CalcularCuadros</c> en segundo plano (una vez a la vez; minutos). Mientras tanto se sigue
    /// calculando en vivo; al terminar, la carga se adopta de una sola vez y se precargan los sectores.
    /// </summary>
    public sealed partial class FuenteDatosHibrida
    {
        /// <summary>
        /// Carga precalculada vigente: sus cuadros, el SectorID de cada filtro de sector y los cuadros de entidad
        /// que se leen juntos (<see cref="CuadrosEntidad"/>).
        /// </summary>
        /// <param name="CuadrosEntidad">
        /// Cuadros de entidad vigentes con fórmula, salvo REP01 (sale de la carga masiva de reportes): la primera
        /// petición de una entidad los lee todos en un solo viaje a la BD (<see cref="PaqueteEntidadAsync"/>).
        /// </param>
        private sealed record Precalculado(int CargaId, IReadOnlySet<string> Cuadros, IReadOnlyDictionary<string, int> Sectores, DateTime? Fin,
            IReadOnlyList<string> CuadrosEntidad);

        /// <summary>Series guardadas de todos los cuadros de una entidad (<see cref="Precalculado.CuadrosEntidad"/>), sin leer.</summary>
        private sealed record PaqueteEntidad(IReadOnlyDictionary<string, IReadOnlyList<SerieGuardadaBd>> PorCuadro);

        private readonly object _lockCalculo = new();
        private Task _calculo = Task.CompletedTask;
        private Task _precarga = Task.CompletedTask;
        private DateTime _ultimoDisparo = DateTime.MinValue;

        /// <summary>Cálculo lanzado por esta instancia (o completado). Solo para pruebas.</summary>
        internal Task CalculoEnCurso
        {
            get { lock (_lockCalculo) return _calculo; }
        }

        /// <summary>Precarga de sectores en curso (o completada). Solo para pruebas.</summary>
        internal Task PrecargaEnCurso
        {
            get { lock (_lockCalculo) return _precarga; }
        }

        private Precalculado? UsaPrecalculo(Contexto ctx, CuadroBd cuadro) =>
            _precalculo.Habilitado && ctx.Precalculo is { } p && p.Cuadros.Contains(cuadro.Id) ? p : null;

        /// <summary>
        /// Lee el estado del precálculo, adopta la carga lista y, si hace falta, lanza el cálculo. Nunca
        /// lanza: si el precálculo no está instalado o falla, se calcula en vivo (no es una caída de SQL).
        /// </summary>
        private async Task RevisarPrecalculoAsync(Contexto ctx, CancellationToken ct)
        {
            if (!_precalculo.Habilitado)
                return;

            EstadoCalculoBd estado;
            try
            {
                estado = await _repo.ObtenerEstadoCalculoAsync(ctx.Ventana.Firma, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                ctx.AvisoPrecalculo = $"Precálculo no disponible ({ex.GetBaseException().Message}); los cuadros se calculan en vivo.";
                _logger.LogWarning(ex, "No se pudo leer el estado del precálculo; los cuadros se calculan en vivo.");
                return;
            }

            ctx.EstadoCalculo = estado;
            ctx.AvisoPrecalculo = null;
            Adoptar(ctx, estado);
            if (DebeCalcular(ctx, estado))
                IniciarCalculo(ctx);
        }

        /// <summary>
        /// Usa la carga lista de la firma actual. La primera vez solo cambia de dónde salen los valores (son
        /// los mismos). Si después cambia la carga o el conjunto de cuadros vigentes (se editó una fórmula),
        /// el catálogo de este contexto ya no es el de la BD: se marca obsoleto para rearmarlo.
        /// </summary>
        private void Adoptar(Contexto ctx, EstadoCalculoBd estado)
        {
            var anterior = ctx.Precalculo;
            if (estado.CargaLista is not { } carga)
            {
                if (anterior is not null)
                    ctx.Obsoleto = true;
                return;
            }

            var cuadros = new HashSet<string>(estado.CuadrosVigentes, StringComparer.OrdinalIgnoreCase);
            if (anterior is not null)
            {
                if (anterior.CargaId != carga || !anterior.Cuadros.SetEquals(cuadros))
                    ctx.Obsoleto = true;
                return;
            }

            var deEntidad = ctx.Catalogo.Values
                .Where(c => c.EsDeEntidad && c.FilasBd != 0 && cuadros.Contains(c.Id) && !string.Equals(c.Id, "REP01", StringComparison.OrdinalIgnoreCase))
                .Select(c => c.Id).Order(StringComparer.OrdinalIgnoreCase).ToList();
            ctx.Precalculo = new Precalculado(carga, cuadros, estado.Sectores, estado.FinLista, deEntidad);
            _logger.LogInformation("Precálculo: se lee la carga {Carga} ({Cuadros} cuadros vigentes)", carga, cuadros.Count);
            IniciarPrecarga(ctx);
        }

        /// <summary>
        /// Hay que calcular si no hay carga lista para esta firma o le faltan cuadros con fórmula (nuevos o
        /// editados), salvo que ya haya un cálculo en curso, se haya calculado hace poco desde esta instancia
        /// o el último intento para esta firma haya fallado hace poco.
        /// </summary>
        private bool DebeCalcular(Contexto ctx, EstadoCalculoBd estado)
        {
            if (!_precalculo.Calcular || estado.EnCurso || SqlNoDisponible || !CalculoEnCurso.IsCompleted)
                return false;
            if (Ahora - _ultimoDisparo < TimeSpan.FromMinutes(Math.Max(1, _precalculo.MinutosEntreCalculos)))
                return false;
            if (estado.UltimoEstado == "ERROR" && estado.UltimaFirma == ctx.Ventana.Firma && estado.UltimoFin is { } fin
                && Ahora - fin < TimeSpan.FromHours(Math.Max(0, _precalculo.HorasEsperaTrasError)))
                return false;
            if (estado.CargaLista is null)
                return true;
            // Requiere los conteos del catálogo (db/fase3/08): sin ellos no se sabe qué cuadros tienen fórmula.
            var vigentes = new HashSet<string>(estado.CuadrosVigentes, StringComparer.OrdinalIgnoreCase);
            return ctx.Catalogo.Values.Any(c => c.FilasBd > 0 && !vigentes.Contains(c.Id));
        }

        /// <summary>Lanza <c>api.CalcularCuadros</c> en segundo plano para las entidades del mapa; al terminar, adopta la carga.</summary>
        private void IniciarCalculo(Contexto ctx)
        {
            lock (_lockCalculo)
            {
                if (!_calculo.IsCompleted)
                    return;
                _ultimoDisparo = Ahora;
                var ifiIds = ctx.Ids.Values.Distinct().ToList();
                var firma = ctx.Ventana.Firma;
                _calculo = Task.Run(async () =>
                {
                    var inicio = Ahora;
                    try
                    {
                        _logger.LogInformation("Precálculo: se calculan los cuadros de la firma {Firma} para {Entidades} entidades", firma, ifiIds.Count);
                        var r = await _repo.CalcularCuadrosAsync(ifiIds, Math.Max(1, _precalculo.LoteEntidades), CancellationToken.None);
                        _logger.LogInformation("Precálculo: {Estado} (carga {Carga}) en {Minutos:F1} min", r.Estado, r.CargaId, (Ahora - inicio).TotalMinutes);
                        if (_contexto is { } actual && actual.Ventana.Firma == firma)
                            await RevisarPrecalculoAsync(actual, CancellationToken.None);
                    }
                    catch (Exception ex)
                    {
                        _logger.LogWarning(ex, "Precálculo fallido tras {Minutos:F1} min; los cuadros se siguen calculando en vivo.", (Ahora - inicio).TotalMinutes);
                    }
                });
            }
        }

        /// <summary>
        /// Valores de un cuadro para una entidad o un sector desde el precálculo, con la plantilla de su
        /// variante (cacheada). Si la unidad no tiene valores precalculados (no estaba en el cálculo), se
        /// calcula en vivo: nunca se devuelve un cuadro vacío por falta de precálculo.
        ///
        /// Si el cuadro tiene varias vistas (EFI06: saldo, horizontal y vertical) y se pide una, se leen todas
        /// de una vez y las demás quedan en <c>Calculados</c> con su clave (<paramref name="clave"/>), como
        /// cuando el JSON de la entidad trae el cuadro entero: las otras vistas se suelen pedir a continuación.
        ///
        /// <paramref name="leer"/> trae las series de la unidad para una vista (null = todas): de la lectura de
        /// toda la entidad (<see cref="SeriesEntidadAsync"/>) o, en los sectores, una lectura por cuadro.
        /// </summary>
        private async Task<CuadroCalculadoBd> PrecalculadoAsync(Contexto ctx, CuadroBd cuadro, string variante, string? idSub,
            Func<string?, string> clave, Func<string?, Task<IReadOnlyList<SeriePrecalculadaBd>>> leer, Func<Task<CuadroCalculadoBd>> enVivo)
        {
            if (idSub is not null)
            {
                var completa = await ctx.Plantillas.ObtenerAsync($"{cuadro.Id}|{variante}|",
                    () => _repo.ObtenerPlantillaAsync(cuadro.Id, variante, null, CancellationToken.None));
                var vistas = completa.Filas.Where(f => f.IdSub.Length > 0)
                    .GroupBy(f => f.IdSub, StringComparer.OrdinalIgnoreCase).ToList();
                if (vistas.Count > 1 && vistas.Any(v => string.Equals(v.Key, idSub, StringComparison.OrdinalIgnoreCase)))
                    return await TodasLasVistasAsync(ctx, idSub, vistas, clave, leer, enVivo);
            }

            var plantilla = ctx.Plantillas.ObtenerAsync($"{cuadro.Id}|{variante}|{idSub}",
                () => _repo.ObtenerPlantillaAsync(cuadro.Id, variante, idSub, CancellationToken.None));
            var series = await leer(idSub);
            if (series.Count == 0)
                return await enVivo();
            return new CuadroCalculadoBd((await plantilla).Filas, SeriesBd.DesdePrecalculo(series));
        }

        /// <summary>
        /// Todas las vistas de la unidad de una vez; devuelve la pedida y deja las demás en memoria. Cada vista
        /// queda igual que si se hubiera leído sola: sus filas de la plantilla y sus series.
        /// </summary>
        private async Task<CuadroCalculadoBd> TodasLasVistasAsync(Contexto ctx, string idSub,
            IReadOnlyList<IGrouping<string, FilaCatalogoBd>> vistas, Func<string?, string> clave,
            Func<string?, Task<IReadOnlyList<SeriePrecalculadaBd>>> leer, Func<Task<CuadroCalculadoBd>> enVivo)
        {
            var series = await leer(null);
            if (series.Count == 0)
                return await enVivo();

            CuadroCalculadoBd? pedida = null;
            foreach (var vista in vistas)
            {
                var filas = vista.ToList();
                var ids = filas.Select(f => f.FilaId).ToHashSet();
                var calculado = new CuadroCalculadoBd(filas, SeriesBd.DesdePrecalculo(series.Where(s => ids.Contains(s.FilaId)).ToList()));
                if (string.Equals(vista.Key, idSub, StringComparison.OrdinalIgnoreCase))
                    pedida = calculado;
                else
                    ctx.Calculados.Guardar(clave(vista.Key), calculado);
            }
            return pedida!;
        }

        /// <summary>
        /// Series precalculadas de un cuadro de una entidad para una vista (null = todas).
        ///
        /// Los cuadros de <see cref="Precalculado.CuadrosEntidad"/> salen de una sola lectura de toda la entidad,
        /// como la ruta JSON lee un archivo por entidad: en frío lo que cuesta es el viaje a la BD (≈ 10 ms en el
        /// servidor más el envío), no los bytes, y cada cuadro de una entidad pagaba el suyo. Los demás (REP01),
        /// una lectura por cuadro, como antes.
        /// </summary>
        private async Task<IReadOnlyList<SeriePrecalculadaBd>> SeriesEntidadAsync(Contexto ctx, Precalculado p, string cuadro, int ifiId, string? idSub)
        {
            if (!p.CuadrosEntidad.Contains(cuadro, StringComparer.OrdinalIgnoreCase))
                return await _repo.ObtenerValoresPrecalculadosAsync(p.CargaId, cuadro, [ifiId], idSub, CancellationToken.None);

            var paquete = await PaqueteEntidadAsync(ctx, p, ifiId);
            if (!paquete.PorCuadro.TryGetValue(cuadro, out var guardadas))
                return [];
            return guardadas
                .Where(s => idSub is null || string.Equals(s.IdSub, idSub, StringComparison.OrdinalIgnoreCase))
                .Select(s => s.Leer())
                .ToList();
        }

        /// <summary>
        /// Lectura de toda la entidad, compartida por las peticiones que llegan a la vez y guardada con las series
        /// sin leer (≈ 0,4 MB por entidad) en una caché del tamaño de la del JSON (<c>MaxEntidadesEnCache</c>).
        /// Cada cuadro, al pedirse, lee las suyas y queda en <c>Calculados</c>. Una lectura fallida no se guarda.
        /// </summary>
        private Task<PaqueteEntidad> PaqueteEntidadAsync(Contexto ctx, Precalculado p, int ifiId) =>
            ctx.Paquetes.ObtenerAsync(ifiId.ToString(System.Globalization.CultureInfo.InvariantCulture), async () =>
                new PaqueteEntidad(await _repo.ObtenerSeriesGuardadasAsync(p.CargaId, p.CuadrosEntidad, ifiId, CancellationToken.None)));

        private volatile Task _precargaJson = Task.CompletedTask;

        /// <summary>Última carga de un archivo JSON de entidad lanzada en segundo plano. Solo para pruebas.</summary>
        internal Task PrecargaJsonEnCurso => _precargaJson;

        /// <summary>
        /// Si el cuadro pedido no lee el JSON pero a la entidad le quedan cuadros mixtos, su archivo se manda a
        /// cargar ya, en segundo plano y una vez por entidad. Así lo paga la primera petición de la entidad, a la
        /// vez que su lectura de la BD, como en la ruta JSON, y no el primer cuadro mixto que se pida después. La
        /// fuente JSON comparte la carga: si un cuadro mixto llega antes de que termine, la espera en vez de repetirla.
        /// </summary>
        private async Task PrecargarJsonEntidadAsync(Contexto ctx, string entidadId, CancellationToken ct)
        {
            if (ctx.JsonPrecargado.ContainsKey(entidadId))
                return;
            var pendientes = ctx.JsonPendienteEntidad ??= await JsonPendienteEntidadAsync(ctx, ct);
            if (pendientes.Count == 0 || !ctx.JsonPrecargado.TryAdd(entidadId, 0))
                return;
            foreach (var (tipo, cuadro) in pendientes)
            {
                var consulta = new ConsultaFilas(tipo, cuadro, null, entidadId, null);
                var carga = Task.Run(() => _json.ObtenerFilasAsync(consulta, CancellationToken.None));
                Observar(carga);   // sin archivo de la entidad: el error saldrá, igual que antes, si se pide un cuadro mixto
                _precargaJson = carga;
            }
        }

        /// <summary>
        /// Un cuadro mixto de entidad por cada archivo JSON que hay que leer (entidades/ para entidad y cartera,
        /// balances/ para balances): pedir cualquiera de sus filas carga el archivo entero.
        /// </summary>
        private async Task<IReadOnlyList<(TipoCuadro Tipo, string Cuadro)>> JsonPendienteEntidadAsync(Contexto ctx, CancellationToken ct)
        {
            var tipos = new Dictionary<string, TipoCuadro>(StringComparer.OrdinalIgnoreCase);
            foreach (var c in await _json.ObtenerCuadrosAsync(ct))
                tipos.TryAdd(c.Id, c.Tipo);
            return ctx.Catalogo.Values
                .Where(c => c.EsDeEntidad && (c.FilasJson != 0 || c.FechasJson)
                            && tipos.TryGetValue(c.Id, out var t) && t is TipoCuadro.Entidad or TipoCuadro.CarteraEntidad or TipoCuadro.BalancesEntidad)
                .GroupBy(c => tipos[c.Id] == TipoCuadro.BalancesEntidad)
                .Select(g => g.OrderBy(c => c.Id, StringComparer.Ordinal).First())
                .Select(c => (tipos[c.Id], c.Id))
                .ToList();
        }

        /// <summary>Un cuadro de entidad para todas las unidades (REP01 masivo), agrupado por IFIID.</summary>
        private async Task<IReadOnlyDictionary<int, SeriesBd>> ValoresPrecalculadosPorUnidadAsync(Precalculado p, string cuadro)
        {
            var series = await _repo.ObtenerValoresPrecalculadosAsync(p.CargaId, cuadro, null, null, CancellationToken.None);
            return series.GroupBy(s => s.Unidad).ToDictionary(g => g.Key, g => SeriesBd.DesdePrecalculo(g.ToList()));
        }

        private void IniciarPrecarga(Contexto ctx)
        {
            lock (_lockCalculo)
            {
                var anterior = _precarga;
                _precarga = Task.Run(async () =>
                {
                    await anterior.ContinueWith(_ => { }, TaskScheduler.Default);
                    await PrecargarSectoresAsync(ctx);
                });
            }
        }

        /// <summary>
        /// Deja en memoria los cuadros de sector de los 10 sectores, como el JSON de sector: una lectura por
        /// cuadro (todas las unidades y vistas) y una plantilla por variante. Las claves son las mismas que usa
        /// <see cref="CuadroCalculadoAsync"/>, así que la primera petición ya no va a la BD.
        /// </summary>
        private async Task PrecargarSectoresAsync(Contexto ctx)
        {
            if (ctx.Precalculo is not { } p)
                return;
            var inicio = Ahora;
            var entradas = 0;
            foreach (var cuadro in ctx.Catalogo.Values.Where(c => !c.EsDeEntidad && p.Cuadros.Contains(c.Id)))
            {
                if (!ReferenceEquals(_contexto, ctx))
                    return;   // contexto reemplazado: lo precarga el nuevo
                try
                {
                    var series = await _repo.ObtenerValoresPrecalculadosAsync(p.CargaId, cuadro.Id, null, null, CancellationToken.None);
                    var porSector = series.GroupBy(s => s.Unidad).ToDictionary(g => g.Key, g => g.ToList());
                    foreach (var (filtro, sectorId) in p.Sectores)
                    {
                        if (!FiltrosSistema.TryObtener(filtro, out var regla) || !porSector.TryGetValue(sectorId, out var delSector))
                            continue;   // sin valores: si se pide, se calcula en vivo
                        var variante = cuadro.ResolverVariante(ClaveSector(regla));
                        var plantilla = await ctx.Plantillas.ObtenerAsync($"{cuadro.Id}|{variante}|",
                            () => _repo.ObtenerPlantillaAsync(cuadro.Id, variante, null, CancellationToken.None));
                        foreach (var vista in plantilla.Filas.GroupBy(f => f.IdSub))
                        {
                            var filas = vista.ToList();
                            var ids = filas.Select(f => f.FilaId).ToHashSet();
                            var valores = SeriesBd.DesdePrecalculo(delSector.Where(s => ids.Contains(s.FilaId)).ToList());
                            var idSub = vista.Key.Length == 0 ? null : vista.Key;
                            ctx.Calculados.Guardar($"{cuadro.Id}|S{filtro}|{idSub}", new CuadroCalculadoBd(filas, valores));
                            entradas++;
                        }
                    }
                }
                catch (Exception ex) when (EsFallaSql(ex))
                {
                    _logger.LogWarning(ex, "Precarga de {Cuadro} no completada; se leerá al pedirlo.", cuadro.Id);
                }
            }
            _logger.LogInformation("Precálculo: {Entradas} cuadros de sector precargados en {Segundos:F1} s", entradas, (Ahora - inicio).TotalSeconds);
        }

        /// <summary>Estado del precálculo para <c>/api/meta</c>; null si está deshabilitado.</summary>
        private string? DescribirPrecalculo(Contexto ctx)
        {
            if (!_precalculo.Habilitado)
                return null;
            if (ctx.AvisoPrecalculo is { } aviso)
                return aviso;
            var estado = ctx.EstadoCalculo;
            var enCurso = estado?.EnCurso == true || !CalculoEnCurso.IsCompleted;
            if (ctx.Precalculo is { } p)
                return $"Precálculo: carga {p.CargaId} con {p.Cuadros.Count} cuadros ya calculados ({p.Fin:yyyy-MM-dd HH:mm} UTC)."
                       + (enCurso ? " Hay un cálculo en curso." : string.Empty);
            if (enCurso)
                return "Precálculo en curso para la carga actual: mientras tanto los cuadros se calculan en vivo.";
            if (estado?.UltimoEstado == "ERROR" && estado.UltimaFirma == ctx.Ventana.Firma)
                return $"Precálculo con error ({estado.UltimoMensaje}): los cuadros se calculan en vivo.";
            return "Sin precálculo para la carga actual: los cuadros se calculan en vivo.";
        }
    }
}
