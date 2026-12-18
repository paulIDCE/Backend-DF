using System.Net;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using BackendDF.Common.Utils;
using BackendDF.Configuration;
using BackendDF.Data.Ia;
using BackendDF.Data.Interfaces;
using BackendDF.Logic.Dominio;
using BackendDF.Logic.Services;
using BackendDF.Models.DTOs;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;

namespace BackendDF.Tests
{
    /// <summary>IA de mentira: responde lo que se le indique y cuenta las llamadas.</summary>
    public sealed class IaFalsa : IClienteIa
    {
        public Func<IReadOnlyList<MensajeIa>, string> Responder { get; set; } = Correcta;
        public int Llamadas { get; private set; }

        public async Task<string> CompletarAsync(IReadOnlyList<MensajeIa> mensajes, CancellationToken ct)
        {
            Llamadas++;
            await Task.Yield();
            return Responder(mensajes);
        }

        /// <summary>Nota válida que cita todos los marcadores que recibió.</summary>
        public static string Correcta(IReadOnlyList<MensajeIa> mensajes)
        {
            var marcadores = Regex.Matches(mensajes[1].Contenido, @"^- (\{\{[a-z_.]+\}\})", RegexOptions.Multiline).Select(m => m.Groups[1].Value);
            return JsonSerializer.Serialize(new
            {
                titular = "Cambio relevante en {{entidad}}",
                entradilla = "Datos al corte de {{fecha}}.",
                cuerpo = new[] { string.Join(", ", marcadores) + "." }
            });
        }
    }

    /// <summary>Verificación y redacción con noticias sintéticas (sin levantar la API).</summary>
    public class RedaccionTests
    {
        private static NoticiaDTO Noticia(string regla = "MOROSIDAD_MES", string tema = "morosidad", double anterior = 11.4664,
            double actual = 15.8398, string unidad = "pp") =>
            new($"{regla}|X|2026-07", regla, tema, "alerta", "COAC. X: la morosidad sube 4,37 puntos en un mes, de 11,47 % a 15,84 %",
                "X", "COAC.  X", "cooperativa", "IF012", "mes", "2026-07", "2026-06", anterior, actual, actual - anterior, unidad,
                -0.08, "cooperativas", 77.4, "json", [], []);

        private static string Json(string titular = "La morosidad de {{entidad}} sube {{morosidad_mes.cambio}}",
            string entradilla = "En {{fecha}} llegó a {{morosidad_mes.actual}}.", string cuerpo = "Antes era de {{morosidad_mes.anterior}}.") =>
            JsonSerializer.Serialize(new { titular, entradilla, cuerpo = new[] { cuerpo } });

        private static IReadOnlyList<string> Errores(string json) =>
            TextoNota.Verificar(json, Noticia(), HechosNota.De(Noticia(), 25)).Errores;

        private static (RedactorNotas Redactor, IaFalsa Ia) Redactor(Func<IReadOnlyList<MensajeIa>, string> responder, int maximo = 10)
        {
            var ia = new IaFalsa { Responder = responder };
            return (new RedactorNotas(ia, Options.Create(new RedaccionSettings { MaxLlamadasPorDia = maximo }), NullLogger<RedactorNotas>.Instance), ia);
        }

        [Fact(DisplayName = "Los marcadores se reemplazan por los valores del detector")]
        public async Task Completa()
        {
            var (redactor, _) = Redactor(_ => Json(cuerpo: "{{morosidad_mes.pares}} fue lo típico. {{morosidad_mes.anterior}} era el dato previo."));
            var nota = await redactor.RedactarAsync(Noticia(), 25, default);
            Assert.True(nota.RedactadaPorIa);
            Assert.Equal("borrador", nota.Estado);
            Assert.Equal("La morosidad de COAC. X sube 4,37 puntos porcentuales", nota.Titular);
            Assert.Equal("En julio de 2026 llegó a 15,84 %.", nota.Entradilla);
            Assert.Equal("Una baja de 0,08 puntos porcentuales fue lo típico. 11,47 % era el dato previo.", Assert.Single(nota.Cuerpo));
            Assert.Equal(6, nota.Cifras.Count);
            Assert.Equal("/api/entidades/X/reporte?codigos=IF012&desde=2025-07&hasta=2026-07", nota.Grafico.Consulta);
        }

        [Theory(DisplayName = "Se rechaza lo que los datos no respaldan")]
        [InlineData("Subió 4 puntos.", "dígitos")]
        [InlineData("Es casi el doble.", "doble")]
        [InlineData("Es el tercer mes consecutivo.", "consecutivo")]
        [InlineData("Alcanza un nivel histórico.", "historico")]
        [InlineData("Se debe a la crisis.", "se debe a")]
        [InlineData("El alza fue provocada por los créditos.", "provocada")]
        [InlineData("Se recomienda cautela.", "recomienda")]
        [InlineData("Llegó a {{liquidez.actual}}.", "liquidez.actual")]
        [InlineData("Llegó a {{morosidad_mes}.", "llaves")]
        [InlineData("Pasó de {{morosidad_mes.actual}} a {{morosidad_mes.anterior}}.", "al revés")]
        public void Rechaza(string cuerpo, string motivo) => Assert.Contains(motivo, Assert.Single(Errores(Json(cuerpo: cuerpo))));

        [Fact(DisplayName = "Se rechaza un titular en sentido contrario o una nota sin entidad, fecha o dato principal")]
        public void RechazaEstructura()
        {
            Assert.Empty(Errores(Json()));
            Assert.Contains("contrario", Assert.Single(Errores(Json(titular: "Cae la morosidad de {{entidad}}"))));
            Assert.Contains("{{entidad}}", Assert.Single(Errores(Json(titular: "Sube la morosidad"))));
            Assert.Contains("{{fecha}}", Assert.Single(Errores(Json(entradilla: "Llegó a {{morosidad_mes.actual}}."))));
            Assert.Contains("dato principal", Assert.Single(Errores(Json(entradilla: "Datos de {{fecha}}."))));
            foreach (var roto in new[] { "", "   ", "hola", "[]", "{\"titular\":\"x\"}", "{\"titular\":\"x\",\"entradilla\":\"y\",\"cuerpo\":\"z\"}" })
                Assert.Contains("JSON", Assert.Single(Errores(roto)));
        }

        [Fact(DisplayName = "Un borrador rechazado se reintenta con los motivos, y la nota buena queda en caché")]
        public async Task Reintenta()
        {
            var (redactor, ia) = Redactor(m => m.Count == 2 ? Json(cuerpo: "Subió 4 puntos.") : Json());
            Assert.True((await redactor.RedactarAsync(Noticia(), 25, default)).RedactadaPorIa);
            Assert.Equal(2, ia.Llamadas);
            await redactor.RedactarAsync(Noticia(), 25, default);
            Assert.Equal(2, ia.Llamadas);
            // Datos nuevos, nota nueva.
            await redactor.RedactarAsync(Noticia(), 25, DateTime.UnixEpoch);
            Assert.Equal(4, ia.Llamadas);
        }

        [Fact(DisplayName = "Dos rechazos: nota de plantilla, avisada y sin guardar en caché")]
        public async Task Respaldo()
        {
            var (redactor, ia) = Redactor(_ => Json(cuerpo: "Subió 4 puntos."));
            var nota = await redactor.RedactarAsync(Noticia(), 25, default);
            Assert.False(nota.RedactadaPorIa);
            Assert.Null(nota.Modelo);
            Assert.Equal(Noticia().Titular, nota.Titular);
            Assert.Contains("plantilla", Assert.Single(nota.Advertencias));
            Assert.DoesNotContain("{{", string.Join(" ", nota.Cuerpo));
            await redactor.RedactarAsync(Noticia(), 25, default);
            Assert.Equal(4, ia.Llamadas);
        }

        [Fact(DisplayName = "Tope diario: 429 sin llamar a la IA, y lo ya redactado sigue disponible")]
        public async Task TopeDiario()
        {
            var (redactor, ia) = Redactor(_ => Json(), maximo: 1);
            await redactor.RedactarAsync(Noticia(), 25, default);
            var ex = await Assert.ThrowsAsync<CustomException>(() => redactor.RedactarAsync(Noticia(), 25, DateTime.UnixEpoch));
            Assert.Equal((429, ApiErrorCodes.LimitExceeded, 1), (ex.StatusCode, ex.ErrorCode, ia.Llamadas));
            Assert.True((await redactor.RedactarAsync(Noticia(), 25, default)).RedactadaPorIa);
        }
    }

    /// <summary>Cliente HTTP contra un proveedor simulado.</summary>
    public class ClienteIaHttpTests
    {
        private sealed class Proveedor(HttpStatusCode estado, string cuerpo) : HttpMessageHandler, IHttpClientFactory
        {
            public string? Pedido { get; private set; }
            public long? Longitud { get; private set; }
            public HttpRequestMessage? Mensaje { get; private set; }

            public HttpClient CreateClient(string name) => new(this, disposeHandler: false);

            protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
            {
                // Se busca la cabecera ya escrita: pedir ContentLength la calcularía.
                Longitud = request.Content is StringContent ? request.Content.Headers.ContentLength : null;
                (Mensaje, Pedido) = (request, await request.Content!.ReadAsStringAsync(ct));
                return new HttpResponseMessage(estado) { Content = new StringContent(cuerpo, Encoding.UTF8, "application/json") };
            }
        }

        private static Task<string> Llamar(Proveedor p, string clave = "clave-de-prueba", bool? razonar = false) =>
            new ClienteIaHttp(p, Options.Create(new RedaccionSettings { ApiKey = clave, Razonamiento = razonar }), NullLogger<ClienteIaHttp>.Instance)
                .CompletarAsync([new("user", "hola")], CancellationToken.None);

        [Fact(DisplayName = "Pide JSON, sin razonamiento, con la clave en la cabecera")]
        public async Task Pedido()
        {
            var p = new Proveedor(HttpStatusCode.OK, """{"choices":[{"finish_reason":"stop","message":{"content":"{}"}}],"usage":{"prompt_tokens":1}}""");
            Assert.Equal("{}", await Llamar(p));
            Assert.True(p.Longitud > 0, "El cuerpo debe ir con Content-Length.");
            var json = JsonDocument.Parse(p.Pedido!).RootElement;
            Assert.Equal("https://api.deepseek.com/chat/completions", p.Mensaje!.RequestUri!.ToString());
            Assert.Equal("Bearer clave-de-prueba", p.Mensaje.Headers.Authorization!.ToString());
            Assert.Equal("deepseek-flash", json.GetProperty("model").GetString());
            Assert.Equal("json_object", json.GetProperty("response_format").GetProperty("type").GetString());
            Assert.Equal("disabled", json.GetProperty("thinking").GetProperty("type").GetString());
            await Llamar(p, razonar: null);
            Assert.False(JsonDocument.Parse(p.Pedido!).RootElement.TryGetProperty("thinking", out _));
        }

        [Theory(DisplayName = "Todo fallo del proveedor es 503 y no filtra la clave")]
        [InlineData(HttpStatusCode.Unauthorized, "{}", "clave no válida")]
        [InlineData(HttpStatusCode.PaymentRequired, "{}", "sin saldo")]
        [InlineData(HttpStatusCode.OK, "<html>", "formato")]
        [InlineData(HttpStatusCode.OK, """{"choices":[]}""", "formato")]
        public async Task Fallos(HttpStatusCode estado, string cuerpo, string detalle)
        {
            var ex = await Assert.ThrowsAsync<CustomException>(() => Llamar(new Proveedor(estado, cuerpo)));
            Assert.Equal((503, ApiErrorCodes.ServiceUnavailable), (ex.StatusCode, ex.ErrorCode));
            Assert.Contains(detalle, ex.Message);
            Assert.DoesNotContain("clave-de-prueba", ex.ToString());
        }

        [Fact(DisplayName = "Sin clave configurada: 503 sin salir a la red")]
        public async Task SinClave()
        {
            var p = new Proveedor(HttpStatusCode.OK, "{}");
            Assert.Equal(503, (await Assert.ThrowsAsync<CustomException>(() => Llamar(p, clave: ""))).StatusCode);
            Assert.Null(p.Mensaje);
        }
    }

    /// <summary><c>POST /api/noticias/nota</c> sobre los datos reales, con la IA simulada.</summary>
    [Collection(ColeccionApi.Nombre)]
    public class NotasApiTests
    {
        private readonly ApiFactory _factory;
        private readonly HttpClient _cliente;

        public NotasApiTests(ApiFactory factory)
        {
            _factory = factory;
            _cliente = factory.ClienteAutenticado();
        }

        private async Task<(HttpStatusCode Status, JsonElement Json)> Post(string? clave)
        {
            var respuesta = await _cliente.PostAsJsonAsync("/api/noticias/nota", new { clave });
            return (respuesta.StatusCode, JsonDocument.Parse(await respuesta.Content.ReadAsStringAsync()).RootElement.Clone());
        }

        [Fact(DisplayName = "Notas: cada regla, en cada sentido, produce una nota completa")]
        public async Task TodasLasReglas()
        {
            var lista = JsonDocument.Parse(await _cliente.GetStringAsync("/api/noticias?fecha=2026-07&limite=200")).RootElement;
            var claves = lista.GetProperty("noticias").EnumerateArray()
                .GroupBy(n => (n.GetProperty("regla").GetString(), n.GetProperty("cambio").GetDouble() > 0))
                .Select(g => g.First().GetProperty("clave").GetString()!).ToList();
            Assert.True(claves.Count >= 10);
            foreach (var clave in claves)
            {
                var (status, nota) = await Post(clave);
                Assert.Equal(HttpStatusCode.OK, status);
                Assert.True(nota.GetProperty("redactadaPorIa").GetBoolean());
                Assert.Equal(clave, nota.GetProperty("clave").GetString());
                Assert.DoesNotContain("{{", nota.ToString());
                var serie = JsonDocument.Parse(await _cliente.GetStringAsync(nota.GetProperty("grafico").GetProperty("consulta").GetString())).RootElement;
                Assert.Equal(13, serie.GetProperty("periodos").GetArrayLength());
                Assert.Equal(1, serie.GetProperty("cuentas").GetArrayLength());
            }
        }

        [Fact(DisplayName = "Notas: una relacionada devuelve la nota de su noticia principal")]
        public async Task Relacionada()
        {
            var (_, nota) = await Post("MOROSIDAD_ANIO|COAC___CHUNCHI_LTDA|2026-07");
            Assert.Equal("MOROSIDAD_MES|COAC___CHUNCHI_LTDA|2026-07", nota.GetProperty("clave").GetString());
            Assert.Contains("11,47 %", nota.GetProperty("cuerpo")[0].GetString());
        }

        [Fact(DisplayName = "Notas: clave inválida, inexistente, y sin token")]
        public async Task Errores()
        {
            Assert.Equal(HttpStatusCode.BadRequest, (await Post(null)).Status);
            Assert.Equal(HttpStatusCode.BadRequest, (await Post("MOROSIDAD_MES")).Status);
            Assert.Equal(HttpStatusCode.NotFound, (await Post("DEPOSITOS_MES|COAC___CHUNCHI_LTDA|2026-07")).Status);
            Assert.Equal(HttpStatusCode.NotFound, (await Post("MOROSIDAD_MES|NO_EXISTE|2026-07")).Status);
            var anonimo = await _factory.CreateClient().PostAsJsonAsync("/api/noticias/nota", new { clave = "x" });
            Assert.Equal(HttpStatusCode.Unauthorized, anonimo.StatusCode);
        }
    }
}
