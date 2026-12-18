using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Interfaces
{
    /// <summary>Noticias detectadas en los datos de un corte (Modo Reportero).</summary>
    public interface INoticiasService
    {
        Task<NoticiasDTO> ObtenerAsync(string? fecha, string? entidad, string? tipo, string? tema, int limite, CancellationToken ct);
    }
}
