using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Interfaces
{
    /// <summary>Borradores de notas sobre las noticias detectadas (Modo Reportero).</summary>
    public interface INotasService
    {
        Task<NotaDTO> RedactarAsync(string? clave, CancellationToken ct);
    }
}
