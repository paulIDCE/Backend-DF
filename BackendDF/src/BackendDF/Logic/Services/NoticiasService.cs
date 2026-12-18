using BackendDF.Common.Utils;
using BackendDF.Data.Interfaces;
using BackendDF.Logic.Dominio;
using BackendDF.Logic.Interfaces;
using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Services
{
    /// <summary>Valida la consulta y filtra lo que encuentra <see cref="DetectorNoticias"/>.</summary>
    public class NoticiasService : INoticiasService
    {
        private const int MaxLimite = 200;
        private static readonly string[] Tipos = ["banco", "cooperativa", "mutualista"];

        private readonly IFuenteDatos _fuente;

        public NoticiasService(IFuenteDatos fuente)
        {
            _fuente = fuente;
        }

        public async Task<NoticiasDTO> ObtenerAsync(string? fecha, string? entidad, string? tipo, string? tema, int limite, CancellationToken ct)
        {
            if (limite is < 1 or > MaxLimite)
                throw CustomException.Validacion($"El parámetro 'limite' debe estar entre 1 y {MaxLimite}.");
            tipo = Opcion(tipo, "tipo", Tipos);
            tema = Opcion(tema, "tema", DetectorNoticias.Temas);

            var ultimoCorte = (await _fuente.ObtenerInfoAsync(ct)).UltimoCorteComun
                ?? throw CustomException.Interno("La fuente no informa UltimoCorteComun.", "No hay un corte con datos para buscar noticias.");
            var corte = string.IsNullOrWhiteSpace(fecha) ? ultimoCorte : fecha.Trim();
            if (!Periodos.EsMensual(corte))
                throw CustomException.Validacion("El parámetro 'fecha' debe tener el formato YYYY-MM.");
            // Los JSON traen meses futuros (D5 de los hallazgos): no son hechos, no pueden ser noticia.
            if (string.CompareOrdinal(corte, ultimoCorte) > 0)
                throw CustomException.Validacion($"El último corte con datos es {ultimoCorte} (se pidió {corte}).");

            var referencia = string.IsNullOrWhiteSpace(entidad) ? null : await _fuente.ResolverEntidadAsync(entidad, ct);
            var entidades = await _fuente.ObtenerEntidadesAsync(ct);
            var reportes = await _fuente.ObtenerReportesAsync(ct);

            // Siempre se detecta sobre todo el catálogo: el puntaje depende de los pares y del tamaño relativo.
            var (noticias, cobertura) = DetectorNoticias.Detectar(entidades, reportes, corte);
            var filtradas = DetectorNoticias.Agrupar(noticias.Where(n =>
                (referencia is null || n.EntidadId == referencia.Id)
                && (tipo is null || n.TipoEntidad == tipo)
                && (tema is null || n.Tema == tema)));

            return new NoticiasDTO(
                corte,
                filtradas.Count,
                filtradas.Take(limite).ToList(),
                cobertura,
                cobertura.Where(c => c.Evaluadas == 0)
                    .Select(c => $"La regla {c.Regla} no tiene datos comparables en {corte}: no significa que no haya cambios.")
                    .ToList());
        }

        private static string? Opcion(string? valor, string parametro, IReadOnlyList<string> permitidos)
        {
            if (string.IsNullOrWhiteSpace(valor))
                return null;
            var v = valor.Trim().ToLowerInvariant();
            return permitidos.Contains(v)
                ? v
                : throw CustomException.Validacion($"El parámetro '{parametro}' no es válido. Valores permitidos: {string.Join(", ", permitidos)}.");
        }
    }
}
