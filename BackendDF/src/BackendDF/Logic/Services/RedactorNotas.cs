using BackendDF.Common.Utils;
using BackendDF.Configuration;
using BackendDF.Data.Interfaces;
using BackendDF.Logic.Dominio;
using BackendDF.Models.DTOs;
using Microsoft.Extensions.Options;

namespace BackendDF.Logic.Services
{
    /// <summary>
    /// Pide el borrador a la IA, lo verifica y, si no pasa, lo reintenta una vez; después usa la plantilla.
    /// Singleton: guarda las notas ya pagadas y lleva la cuenta del tope diario.
    /// </summary>
    public class RedactorNotas
    {
        public const string EstadoBorrador = "borrador";
        private const int Intentos = 2;

        private readonly IClienteIa _ia;
        private readonly RedaccionSettings _settings;
        private readonly ILogger<RedactorNotas> _logger;
        private readonly CacheLru<NotaDTO> _cache;

        private readonly object _lock = new();
        private DateOnly _dia;
        private int _llamadas;

        public RedactorNotas(IClienteIa ia, IOptions<RedaccionSettings> settings, ILogger<RedactorNotas> logger)
        {
            _ia = ia;
            _settings = settings.Value;
            _logger = logger;
            _cache = new CacheLru<NotaDTO>(_settings.MaxNotasEnCache);
        }

        public async Task<NotaDTO> RedactarAsync(NoticiaDTO noticia, double? activo, DateTime version)
        {
            try
            {
                // La tarea se comparte entre peticiones iguales: no se cancela si una de ellas se va.
                return await _cache.ObtenerAsync($"{version.Ticks:x}|{noticia.Clave}", () => GenerarAsync(noticia, activo));
            }
            catch (SinVerificarException ex)
            {
                return ex.Nota;
            }
        }

        private async Task<NotaDTO> GenerarAsync(NoticiaDTO noticia, double? activo)
        {
            var hechos = HechosNota.De(noticia, activo);
            var mensajes = TextoNota.Mensajes(noticia, hechos).ToList();

            for (var intento = 1; intento <= Intentos; intento++)
            {
                if (!ConsumirLlamada())
                {
                    if (intento > 1)
                        break;
                    throw new CustomException($"Se alcanzó Redaccion:MaxLlamadasPorDia ({_settings.MaxLlamadasPorDia}).",
                        "Se alcanzó el límite diario de notas con IA. Intente mañana.", StatusCodes.Status429TooManyRequests);
                }

                var respuesta = await _ia.CompletarAsync(mensajes, CancellationToken.None);
                var (borrador, errores) = TextoNota.Verificar(respuesta, noticia, hechos);
                if (borrador is not null && errores.Count == 0)
                    return Armar(noticia, hechos, borrador, _settings.Modelo);

                _logger.LogWarning("Nota {Clave}: borrador {Intento} rechazado: {Errores}", noticia.Clave, intento, string.Join(" ", errores));
                mensajes.Add(new("assistant", string.IsNullOrWhiteSpace(respuesta) ? "{}" : respuesta));
                mensajes.Add(TextoNota.Correccion(errores));
            }

            // Como excepción no queda en la caché: el siguiente pedido vuelve a intentar con la IA.
            throw new SinVerificarException(Armar(noticia, hechos, TextoNota.Plantilla(noticia), null));
        }

        private static NotaDTO Armar(NoticiaDTO noticia, IReadOnlyList<HechoDTO> hechos, BorradorNota borrador, string? modelo)
        {
            var usados = TextoNota.Marcadores(borrador);
            var texto = TextoNota.Completar(borrador, hechos);
            var advertencias = noticia.Relacionadas.Prepend(noticia).SelectMany(n => n.Advertencias).Distinct().ToList();
            if (modelo is null)
                advertencias.Add("La IA no logró un texto que pasara la verificación: esta versión es de plantilla.");

            return new NotaDTO(noticia.Clave, EstadoBorrador, texto.Titular, texto.Entradilla, texto.Cuerpo,
                modelo is not null, modelo, hechos.Where(h => usados.Contains(h.Marcador)).ToList(),
                Grafico(noticia), advertencias, noticia);
        }

        private static GraficoNotaDTO Grafico(NoticiaDTO n)
        {
            // En el ranking la serie es el activo, no el puesto.
            var que = n.Tema == DetectorNoticias.TemaRanking ? "activo total" : HechosNota.Indicador(n.Tema);
            return new GraficoNotaDTO("linea", $"Evolución en un año: {que}",
                $"/api/entidades/{Uri.EscapeDataString(n.EntidadId)}/reporte?codigos={Uri.EscapeDataString(n.Codigo)}" +
                $"&desde={Periodos.RestarMeses(n.Fecha, 12)}&hasta={n.Fecha}");
        }

        private bool ConsumirLlamada()
        {
            var hoy = DateOnly.FromDateTime(DateTime.UtcNow);
            lock (_lock)
            {
                if (_dia != hoy)
                    (_dia, _llamadas) = (hoy, 0);
                if (_llamadas >= _settings.MaxLlamadasPorDia)
                    return false;
                _llamadas++;
                return true;
            }
        }

        private sealed class SinVerificarException(NotaDTO nota) : Exception("La nota no pasó la verificación.")
        {
            public NotaDTO Nota { get; } = nota;
        }
    }
}
