namespace BackendDF.Models.DTOs
{
    /// <summary>Un cambio que es noticia, con todo lo necesario para redactarlo y verificarlo.</summary>
    /// <param name="Clave">Estable entre consultas: <c>regla|entidad|fecha</c>.</param>
    /// <param name="Tono">"alerta" | "favorable" | "neutral".</param>
    /// <param name="Titular">Armado por plantilla con las cifras de esta misma noticia.</param>
    /// <param name="Codigo">CUC del reporte de donde salen los valores.</param>
    /// <param name="Comparacion">"mes" | "anio".</param>
    /// <param name="ValorAnterior">Valor en <paramref name="FechaComparacion"/> (en el ranking, el puesto).</param>
    /// <param name="ValorActual">Valor en <paramref name="Fecha"/> (en el ranking, el puesto).</param>
    /// <param name="UnidadCambio">"pp" | "%" | "USD millones" | "puestos".</param>
    /// <param name="MedianaPares">Cambio mediano del <paramref name="GrupoPares"/>; null en el ranking.</param>
    /// <param name="GrupoPares">Con quién se comparó: "bancos", "cooperativas" o "entidades del catálogo" si hay pocos pares.</param>
    /// <param name="Puntaje">0 a 100: magnitud, tamaño de la entidad y rareza frente a sus pares.</param>
    /// <param name="FuenteDatos">"bd" | "json".</param>
    /// <param name="Advertencias">Motivos para revisar el dato antes de publicar.</param>
    /// <param name="Relacionadas">Otras reglas que cuentan el mismo hecho de la entidad, de mayor a menor puntaje.</param>
    public sealed record NoticiaDTO(
        string Clave,
        string Regla,
        string Tema,
        string Tono,
        string Titular,
        string EntidadId,
        string Nombre,
        string TipoEntidad,
        string Codigo,
        string Comparacion,
        string Fecha,
        string FechaComparacion,
        double ValorAnterior,
        double ValorActual,
        double Cambio,
        string UnidadCambio,
        double? MedianaPares,
        string? GrupoPares,
        double Puntaje,
        string? FuenteDatos,
        IReadOnlyList<string> Advertencias,
        IReadOnlyList<NoticiaDTO> Relacionadas);

    /// <summary>Qué alcanzó a revisar cada regla: sin esto, "no hay noticias" y "no hay datos" se confunden.</summary>
    /// <param name="Evaluadas">Entidades con dato en los dos cortes.</param>
    /// <param name="SinDato">Entidades del catálogo sin dato comparable.</param>
    /// <param name="Noticias">Noticias de la regla en todo el catálogo, antes de filtrar y agrupar.</param>
    public sealed record CoberturaReglaDTO(
        string Regla,
        string Tema,
        string Codigo,
        string Comparacion,
        double? UmbralSube,
        double? UmbralBaja,
        string Unidad,
        int Evaluadas,
        int SinDato,
        int Noticias);

    /// <summary><c>GET /api/noticias</c>.</summary>
    /// <param name="Total">Noticias que cumplen los filtros, ya agrupadas y antes de aplicar el límite.</param>
    public sealed record NoticiasDTO(
        string Fecha,
        int Total,
        IReadOnlyList<NoticiaDTO> Noticias,
        IReadOnlyList<CoberturaReglaDTO> Cobertura,
        IReadOnlyList<string> Advertencias);
}
