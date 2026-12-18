using BackendDF.Common.Utils;
using BackendDF.Data.Interfaces;
using BackendDF.Logic.Dominio;
using BackendDF.Logic.Interfaces;
using BackendDF.Models.DTOs;

namespace BackendDF.Logic.Services
{
    /// <summary>Busca la noticia pedida en los datos vigentes y encarga su redacción.</summary>
    public class NotasService : INotasService
    {
        private const string CuentaActivo = "@1";

        private readonly INoticiasService _noticias;
        private readonly IFuenteDatos _fuente;
        private readonly RedactorNotas _redactor;

        public NotasService(INoticiasService noticias, IFuenteDatos fuente, RedactorNotas redactor)
        {
            _noticias = noticias;
            _fuente = fuente;
            _redactor = redactor;
        }

        public async Task<NotaDTO> RedactarAsync(string? clave, CancellationToken ct)
        {
            // El cliente solo manda la clave: las cifras siempre se vuelven a leer de los datos.
            var partes = (clave ?? string.Empty).Split('|', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
            if (partes.Length != 3)
                throw CustomException.Validacion("Indique la 'clave' de una noticia de /api/noticias (regla|entidad|fecha).");
            var (regla, entidad, fecha) = (partes[0], partes[1], partes[2]);

            var version = await _fuente.ObtenerVersionDatosAsync(ct);
            var deEntidad = (await _noticias.ObtenerAsync(fecha, entidad, null, null, 200, ct)).Noticias;
            // Una relacionada se cuenta dentro de su noticia principal.
            var noticia = deEntidad.FirstOrDefault(n =>
                    n.Relacionadas.Prepend(n).Any(x => string.Equals(x.Regla, regla, StringComparison.OrdinalIgnoreCase)))
                ?? throw CustomException.NoEncontrado($"No hay una noticia con la clave '{clave}'.");

            var reporte = await _fuente.ObtenerReporteAsync(noticia.EntidadId, ct);
            var activo = reporte?.BuscarCuenta(CuentaActivo) is { } cuenta ? reporte.Valor(cuenta, noticia.Fecha) : double.NaN;
            return await _redactor.RedactarAsync(noticia, double.IsFinite(activo) ? activo : null, version).WaitAsync(ct);
        }
    }
}
