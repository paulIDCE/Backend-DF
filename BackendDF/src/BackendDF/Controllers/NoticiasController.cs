using BackendDF.Common.Utils;
using BackendDF.Logic.Interfaces;
using BackendDF.Models.DTOs;
using Microsoft.AspNetCore.Mvc;

namespace BackendDF.Controllers
{
    /// <summary>Noticias detectadas en los datos (Modo Reportero).</summary>
    [ApiController]
    [Route("api/noticias")]
    [Produces("application/json")]
    public class NoticiasController : ControllerBase
    {
        private readonly INoticiasService _service;
        private readonly INotasService _notas;

        public NoticiasController(INoticiasService service, INotasService notas)
        {
            _service = service;
            _notas = notas;
        }

        /// <summary>Cambios relevantes de las entidades en un corte, de mayor a menor importancia.</summary>
        /// <param name="fecha">Corte YYYY-MM (por defecto, el último con datos).</param>
        /// <param name="entidad">Solo las noticias de una entidad.</param>
        /// <param name="tipo">banco | cooperativa | mutualista.</param>
        /// <param name="tema">morosidad | depositos | cartera | roa | roe | resultado | ranking.</param>
        /// <param name="limite">Máximo de noticias (1 a 200).</param>
        [HttpGet]
        [ProducesResponseType(typeof(NoticiasDTO), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status404NotFound)]
        public async Task<IActionResult> Obtener(
            [FromQuery] string? fecha,
            [FromQuery] string? entidad,
            [FromQuery] string? tipo,
            [FromQuery] string? tema,
            CancellationToken ct,
            [FromQuery] int limite = 20) =>
            Ok(await _service.ObtenerAsync(fecha, entidad, tipo, tema, limite, ct));

        /// <summary>Borrador de nota redactado con IA. Cuesta dinero la primera vez; después sale de la caché.</summary>
        /// <param name="pedido">La <c>clave</c> de una noticia de <c>GET /api/noticias</c>.</param>
        [HttpPost("nota")]
        [ProducesResponseType(typeof(NotaDTO), StatusCodes.Status200OK)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status400BadRequest)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status404NotFound)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status429TooManyRequests)]
        [ProducesResponseType(typeof(ResponseHandler), StatusCodes.Status503ServiceUnavailable)]
        public async Task<IActionResult> Redactar([FromBody] PedidoNotaDTO pedido, CancellationToken ct) =>
            Ok(await _notas.RedactarAsync(pedido.Clave, ct));
    }
}
