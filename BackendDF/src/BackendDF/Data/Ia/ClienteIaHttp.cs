using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using BackendDF.Common.Utils;
using BackendDF.Configuration;
using BackendDF.Data.Interfaces;
using Microsoft.Extensions.Options;

namespace BackendDF.Data.Ia
{
    /// <summary>
    /// Cliente de la API de chat (<c>POST /chat/completions</c>). Cualquier fallo del proveedor llega al
    /// usuario como 503; la causa queda en el log, sin el cuerpo de la respuesta ni la clave.
    /// </summary>
    public class ClienteIaHttp : IClienteIa
    {
        public const string NombreHttp = "redaccion-ia";

        private readonly IHttpClientFactory _http;
        private readonly RedaccionSettings _settings;
        private readonly ILogger<ClienteIaHttp> _logger;

        public ClienteIaHttp(IHttpClientFactory http, IOptions<RedaccionSettings> settings, ILogger<ClienteIaHttp> logger)
        {
            _http = http;
            _settings = settings.Value;
            _logger = logger;
        }

        public async Task<string> CompletarAsync(IReadOnlyList<MensajeIa> mensajes, CancellationToken ct)
        {
            if (string.IsNullOrWhiteSpace(_settings.ApiKey))
                throw NoDisponible("Falta Redaccion:ApiKey.", "La redacción con IA no está configurada.");

            var cuerpo = new JsonObject
            {
                ["model"] = _settings.Modelo,
                ["messages"] = new JsonArray([.. mensajes.Select(m => new JsonObject { ["role"] = m.Rol, ["content"] = m.Contenido })]),
                ["response_format"] = new JsonObject { ["type"] = "json_object" },
                ["max_tokens"] = _settings.MaxTokens,
                ["stream"] = false
            };
            if (_settings.Razonamiento is { } razonar)
                cuerpo["thinking"] = new JsonObject { ["type"] = razonar ? "enabled" : "disabled" };

            using var pedido = new HttpRequestMessage(HttpMethod.Post, _settings.UrlBase.TrimEnd('/') + "/chat/completions");
            pedido.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _settings.ApiKey.Trim());
            // StringContent y no JsonContent: este envía el cuerpo por partes, sin Content-Length.
            pedido.Content = new StringContent(cuerpo.ToJsonString(), Encoding.UTF8, "application/json");

            try
            {
                using var respuesta = await _http.CreateClient(NombreHttp).SendAsync(pedido, ct);
                if (!respuesta.IsSuccessStatusCode)
                    throw NoDisponible($"El proveedor de IA respondió {(int)respuesta.StatusCode}{Motivo((int)respuesta.StatusCode)}.");

                using var json = await JsonDocument.ParseAsync(await respuesta.Content.ReadAsStreamAsync(ct), cancellationToken: ct);
                var opcion = json.RootElement.GetProperty("choices")[0];
                RegistrarUso(json.RootElement, opcion);
                return opcion.GetProperty("message").GetProperty("content").GetString() ?? string.Empty;
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                throw NoDisponible($"El proveedor de IA no respondió en {_settings.TimeoutSegundos} s.");
            }
            catch (HttpRequestException ex)
            {
                throw NoDisponible($"No se pudo conectar con el proveedor de IA: {ex.Message}");
            }
            catch (Exception ex) when (ex is JsonException or KeyNotFoundException or InvalidOperationException or IndexOutOfRangeException)
            {
                throw NoDisponible("La respuesta del proveedor de IA no tiene el formato esperado.");
            }
        }

        private void RegistrarUso(JsonElement raiz, JsonElement opcion)
        {
            var fin = opcion.TryGetProperty("finish_reason", out var f) ? f.ToString() : null;
            if (raiz.TryGetProperty("usage", out var uso) && uso.ValueKind == JsonValueKind.Object)
                _logger.LogInformation("IA {Modelo}: {Entrada} tokens de entrada, {Salida} de salida, fin {Fin}", _settings.Modelo,
                    uso.TryGetProperty("prompt_tokens", out var e) ? e.ToString() : "?",
                    uso.TryGetProperty("completion_tokens", out var s) ? s.ToString() : "?", fin);
        }

        private static string Motivo(int estado) => estado switch
        {
            401 => " (clave no válida)",
            402 => " (sin saldo)",
            429 => " (demasiadas peticiones)",
            _ => string.Empty
        };

        private static CustomException NoDisponible(string detalle,
            string mensaje = "La redacción con IA no está disponible en este momento. Intente más tarde.") =>
            new(detalle, mensaje, StatusCodes.Status503ServiceUnavailable);
    }
}
