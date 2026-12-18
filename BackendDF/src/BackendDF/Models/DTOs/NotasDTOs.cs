namespace BackendDF.Models.DTOs
{
    /// <summary>Cuerpo de <c>POST /api/noticias/nota</c>.</summary>
    /// <param name="Clave">La <c>clave</c> de una noticia de <c>GET /api/noticias</c>.</param>
    public sealed record PedidoNotaDTO(string? Clave);

    /// <summary>Un dato que la nota puede citar. La IA escribe el marcador y el backend pone el valor.</summary>
    public sealed record HechoDTO(string Marcador, string Descripcion, string Valor);

    /// <summary>Serie sugerida para acompañar la nota: 13 meses hasta el corte.</summary>
    /// <param name="Consulta">Ruta de la API que devuelve los datos.</param>
    public sealed record GraficoNotaDTO(string Tipo, string Titulo, string Consulta);

    /// <summary>Borrador de una nota. Siempre requiere aprobación humana antes de publicarse.</summary>
    /// <param name="Clave">Clave de la noticia principal.</param>
    /// <param name="RedactadaPorIa">false: la IA no pasó la verificación y el texto es de plantilla.</param>
    /// <param name="Modelo">Modelo que redactó; null si es de plantilla.</param>
    /// <param name="Cifras">Los datos citados en el texto, para comprobarlos.</param>
    /// <param name="Advertencias">Motivos para revisar antes de publicar.</param>
    /// <param name="Noticia">El hallazgo del detector, con su titular de plantilla.</param>
    public sealed record NotaDTO(
        string Clave,
        string Estado,
        string Titular,
        string Entradilla,
        IReadOnlyList<string> Cuerpo,
        bool RedactadaPorIa,
        string? Modelo,
        IReadOnlyList<HechoDTO> Cifras,
        GraficoNotaDTO Grafico,
        IReadOnlyList<string> Advertencias,
        NoticiaDTO Noticia);
}
