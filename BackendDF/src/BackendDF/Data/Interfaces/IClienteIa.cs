namespace BackendDF.Data.Interfaces
{
    /// <param name="Rol">"system" | "user" | "assistant".</param>
    public sealed record MensajeIa(string Rol, string Contenido);

    /// <summary>Modelo de lenguaje que redacta. No decide ni calcula: solo recibe hechos y devuelve texto.</summary>
    public interface IClienteIa
    {
        /// <summary>Respuesta del modelo en modo JSON; puede venir vacía o mal formada.</summary>
        Task<string> CompletarAsync(IReadOnlyList<MensajeIa> mensajes, CancellationToken ct);
    }
}
