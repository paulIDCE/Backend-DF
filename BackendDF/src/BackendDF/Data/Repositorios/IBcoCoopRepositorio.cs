namespace BackendDF.Data.Repositorios
{
    /// <summary>
    /// Acceso a <c>idce_bco_coop</c> a través de los procedimientos del esquema <c>api</c>
    /// (<c>db/fase0/03_procedimientos.sql</c>): un método por procedimiento, sin lógica de negocio.
    /// Las cuentas se pasan como texto ("1101"); los montos vuelven en USD.
    /// </summary>
    public interface IBcoCoopRepositorio
    {
        /// <summary><c>api.ObtenerVentana</c></summary>
        Task<VentanaBd> ObtenerVentanaAsync(CancellationToken ct);

        /// <summary><c>api.ListarIfi</c></summary>
        Task<IReadOnlyList<IfiBd>> ListarIfiAsync(CancellationToken ct);

        /// <summary><c>api.ObtenerSaldosEntidad</c>. <paramref name="cuentas"/> null = todas.</summary>
        Task<SeriesBd> ObtenerSaldosEntidadAsync(int ifiId, IEnumerable<string>? cuentas, CancellationToken ct);

        /// <summary><c>api.ObtenerSaldosEntidades</c>: series por IFIID (las entidades sin filas no aparecen).</summary>
        Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerSaldosEntidadesAsync(IEnumerable<int> ifiIds, IEnumerable<string>? cuentas, CancellationToken ct);

        /// <summary><c>api.ObtenerSaldosAgregado</c>. <paramref name="segmentos"/> null = todos.</summary>
        Task<SeriesBd> ObtenerSaldosAgregadoAsync(IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, IEnumerable<string>? cuentas, CancellationToken ct);

        /// <summary><c>api.ObtenerIndicadoresEntidad</c>. <paramref name="codigos"/> null = todos.</summary>
        Task<SeriesBd> ObtenerIndicadoresEntidadAsync(int ifiId, IEnumerable<string>? codigos, CancellationToken ct);

        // ---- Catálogo de cuadros (Fase 2, db/fase2/02_procedimientos_cuadros.sql) ----

        /// <summary><c>api.ListarCuadros</c></summary>
        Task<IReadOnlyList<CuadroBd>> ListarCuadrosAsync(CancellationToken ct);

        /// <summary><c>api.ObtenerPlantilla</c>. <paramref name="idSub"/> null = todas las sub-vistas.</summary>
        Task<PlantillaBd> ObtenerPlantillaAsync(string cuadro, string? variante, string? idSub, CancellationToken ct);

        /// <summary><c>api.ObtenerCuadroEntidad</c>: plantilla según el tipo de la entidad + valores calculados.</summary>
        Task<CuadroCalculadoBd> ObtenerCuadroEntidadAsync(string cuadro, int ifiId, string? idSub, CancellationToken ct);

        /// <summary><c>api.ObtenerCuadroSector</c>: plantilla según tipos/segmentos + valores calculados.</summary>
        Task<CuadroCalculadoBd> ObtenerCuadroSectorAsync(string cuadro, IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, string? idSub, CancellationToken ct);

        /// <summary><c>api.ObtenerValoresCuadroEntidades</c>: valores calculados por IFIID (claves = id de fila).</summary>
        Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerValoresCuadroEntidadesAsync(string cuadro, IEnumerable<int> ifiIds, string? idSub, CancellationToken ct);

        // ---- Precálculo (Fase 4, db/fase4/02_precalculo_procedimientos.sql) ----

        /// <summary><c>api.ObtenerEstadoCalculo</c>: carga lista para la firma, cuadros vigentes y sectores.</summary>
        Task<EstadoCalculoBd> ObtenerEstadoCalculoAsync(string firmaB11, CancellationToken ct);

        /// <summary><c>api.CalcularCuadros</c> (minutos; sin límite de tiempo). Devuelve LISTA u OCUPADO.</summary>
        Task<ResultadoCalculoBd> CalcularCuadrosAsync(IEnumerable<int> ifiIds, int lote, CancellationToken ct);

        /// <summary><c>api.ObtenerValoresPrecalculados</c>. <paramref name="unidades"/> o <paramref name="idSub"/> null = todas.</summary>
        Task<IReadOnlyList<SeriePrecalculadaBd>> ObtenerValoresPrecalculadosAsync(int cargaId, string cuadro, IEnumerable<int>? unidades,
            string? idSub, CancellationToken ct);

        /// <summary>
        /// Varios cuadros precalculados de una unidad en un solo viaje a la BD: un
        /// <c>api.ObtenerValoresPrecalculados</c> por cuadro en el mismo lote, todas las vistas. Las series
        /// vuelven sin leer (<see cref="SerieGuardadaBd"/>); un cuadro sin valores queda con la lista vacía.
        /// </summary>
        Task<IReadOnlyDictionary<string, IReadOnlyList<SerieGuardadaBd>>> ObtenerSeriesGuardadasAsync(int cargaId,
            IReadOnlyList<string> cuadros, int unidad, CancellationToken ct);
    }
}
