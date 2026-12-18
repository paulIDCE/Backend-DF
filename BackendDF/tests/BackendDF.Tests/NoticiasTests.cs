using System.Net;
using System.Text.Json;
using BackendDF.Logic.Dominio;
using BackendDF.Models.DTOs;
using BackendDF.Models.Entities;

namespace BackendDF.Tests
{
    /// <summary>Reglas del detector de noticias con datos sintéticos (sin levantar la API).</summary>
    public class DetectorNoticiasTests
    {
        private const string Corte = "2026-07";
        private static readonly string[] Ejes = ["2025-07", "2026-06", "2026-07"];

        /// <summary>Entidad con valores en 2025-07, 2026-06 y 2026-07; lo que no se indica es estable.</summary>
        private static (EntidadCatalogo, ReporteEntidad) Entidad(string id, double activo = 100, string tipo = "cooperativa",
            params (string Cuc, double[] Valores)[] cuentas)
        {
            var valores = new Dictionary<string, double[]>
            {
                ["@1"] = [activo * 0.9, activo * 0.99, activo],
                ["@3"] = [10, 10, 10],
                ["@14"] = [50, 50, 50],
                ["@21"] = [80, 80, 80],
                ["Gan_Eje"] = [1, 1, 1],
                ["IF012"] = [5, 5, 5],
                ["IF002"] = [1, 1, 1],
                ["IF004"] = [8, 8, 8]
            };
            foreach (var (cuc, v) in cuentas)
                valores[cuc] = v;
            return (new EntidadCatalogo { Id = id, Nombre = id, Tipo = tipo },
                new ReporteEntidad(id, Ejes, valores.Select(v => new CuentaReporte(v.Key, null, v.Value)).ToList()));
        }

        private static (IReadOnlyList<NoticiaDTO> Noticias, IReadOnlyList<CoberturaReglaDTO> Cobertura) Detectar(
            params (EntidadCatalogo Entidad, ReporteEntidad Reporte)[] casos) =>
            DetectorNoticias.Detectar(casos.Select(c => c.Entidad).ToList(),
                casos.ToDictionary(c => c.Entidad.Id, c => c.Reporte), Corte);

        /// <summary>Seis entidades estables, de activos 1000 a 6000, para que haya pares.</summary>
        private static (EntidadCatalogo, ReporteEntidad)[] Estables() =>
            [.. Enumerable.Range(1, 6).Select(i => Entidad($"E{i}", i * 1000))];

        [Fact(DisplayName = "Sin cambios no hay noticias, y la cobertura cuenta a todas")]
        public void SinCambios()
        {
            var (noticias, cobertura) = Detectar(Estables());
            Assert.Empty(noticias);
            Assert.All(cobertura, c => Assert.Equal((6, 0), (c.Evaluadas, c.SinDato)));
        }

        [Theory(DisplayName = "Morosidad mensual: el umbral es de 1 punto, inclusivo")]
        [InlineData(5.99, null)]
        [InlineData(6.0, "alerta")]
        [InlineData(4.0, "favorable")]
        [InlineData(4.01, null)]
        public void UmbralMorosidad(double actual, string? tono)
        {
            var (noticias, _) = Detectar([.. Estables(), Entidad("X", cuentas: ("IF012", [5, 5, actual]))]);
            Assert.Equal(tono, noticias.SingleOrDefault(n => n.Regla == "MOROSIDAD_MES")?.Tono);
        }

        [Fact(DisplayName = "El titular lleva las mismas cifras que la noticia, con coma decimal")]
        public void Titular()
        {
            var (noticias, _) = Detectar([.. Estables(), Entidad("X", cuentas: ("IF012", [15, 11.4664, 15.8398]))]);
            var n = Assert.Single(noticias);
            Assert.Equal("X: la morosidad sube 4,37 puntos en un mes, de 11,47 % a 15,84 %", n.Titular);
            Assert.Equal((11.4664, 15.8398, "2026-06"), (n.ValorAnterior, n.ValorActual, n.FechaComparacion));
            Assert.Equal(0, n.MedianaPares);
        }

        [Theory(DisplayName = "Cero o vacío es 'sin dato': no genera noticia y resta cobertura")]
        [InlineData(0.0)]
        [InlineData(double.NaN)]
        public void CeroNoEsNoticia(double vacio)
        {
            var (noticias, cobertura) = Detectar([.. Estables(), Entidad("X", cuentas: [("IF012", [5, 5, vacio]), ("@21", [80, 80, vacio])])]);
            Assert.Empty(noticias);
            Assert.Equal((6, 1), cobertura.Where(c => c.Regla == "MOROSIDAD_MES").Select(c => (c.Evaluadas, c.SinDato)).Single());
        }

        [Fact(DisplayName = "Resultado: solo cuenta el cambio de signo contra el mismo mes del año anterior")]
        public void PasoAPerdida()
        {
            var (noticias, _) = Detectar([.. Estables(),
                Entidad("X", cuentas: ("Gan_Eje", [2, 1, -0.5])),
                Entidad("Y", cuentas: ("Gan_Eje", [-2, 1, -0.5]))]);
            var n = Assert.Single(noticias);
            Assert.Equal(("X", "RESULTADO_ANIO", "alerta"), (n.EntidadId, n.Regla, n.Tono));
        }

        [Fact(DisplayName = "Ranking: se publican los dos lados del cambio de puesto")]
        public void CambioDePuesto()
        {
            var (noticias, _) = Detectar([.. Estables(), Entidad("X", cuentas: ("@1", [1500, 2400, 2500]))]);
            Assert.Equal(["E2", "X"], noticias.Where(n => n.Tema == "ranking").Select(n => n.EntidadId).Order());
            var x = noticias.Single(n => n.Tema == "ranking" && n.EntidadId == "X");
            Assert.Equal((6, 5, 1), (x.ValorAnterior, x.ValorActual, x.Cambio));
        }

        [Fact(DisplayName = "Ranking: que otra entidad no tuviera dato no es un cambio de puesto")]
        public void RankingSinDatoPrevio()
        {
            var (noticias, _) = Detectar([.. Estables(), Entidad("Nueva", cuentas: ("@1", [double.NaN, 8900, 9000]))]);
            Assert.DoesNotContain(noticias, n => n.Tema == "ranking");
        }

        [Fact(DisplayName = "Ranking: el puesto anterior cuenta a las entidades que dejaron de reportar")]
        public void RankingConSalida()
        {
            var (noticias, _) = Detectar([.. Estables(),
                Entidad("Salio", cuentas: ("@1", [9000, 9000, double.NaN])),
                Entidad("X", cuentas: ("@1", [1500, 2400, 2500]))]);
            var x = noticias.Single(n => n.Tema == "ranking" && n.EntidadId == "X");
            Assert.Equal((7, 5), (x.ValorAnterior, x.ValorActual));
            // E6 pasa de 2.º a 1.º solo porque la otra salió: no es un ascenso.
            Assert.DoesNotContain(noticias, n => n.Tema == "ranking" && n.EntidadId == "E6");
        }

        [Fact(DisplayName = "Agrupar: una noticia por entidad, familia y sentido; el resto queda relacionado")]
        public void Agrupar()
        {
            var (noticias, _) = Detectar([.. Estables(),
                Entidad("X", cuentas: [("IF002", [1, 1, -3]), ("IF004", [8, 8, -20]), ("Gan_Eje", [1, 1, -2]), ("IF012", [10, 5, 6.5])])]);
            Assert.Equal(5, noticias.Count);
            var grupos = DetectorNoticias.Agrupar(noticias);
            // Rentabilidad (3 reglas), morosidad que sube en el mes y morosidad que baja en el año.
            Assert.Equal([0, 0, 2], grupos.Select(g => g.Relacionadas.Count).Order());
            Assert.All(grupos, g => Assert.All(g.Relacionadas, r => Assert.True(r.Puntaje <= g.Puntaje)));
        }

        [Fact(DisplayName = "A igual cambio, la entidad más grande va primero")]
        public void TamanoPrioriza()
        {
            var (noticias, _) = Detectar([.. Estables(),
                Entidad("Chica", 10, cuentas: ("IF012", [8, 5, 8])),
                Entidad("Grande", 9000, cuentas: ("IF012", [8, 5, 8]))]);
            Assert.Equal(["Grande", "Chica"], noticias.Select(n => n.EntidadId));
            Assert.All(noticias, n => Assert.InRange(n.Puntaje, 0, 100));
        }

        [Fact(DisplayName = "Advertencias: balance repetido, base pequeña y ROA contra ROE")]
        public void Advertencias()
        {
            var (noticias, _) = Detectar([.. Estables(),
                Entidad("Repetido", cuentas: [("@1", [90, 100, 100]), ("IF012", [8, 5, 8])]),
                Entidad("Base", cuentas: ("@21", [0.4, 0.4, 0.6])),
                Entidad("Signos", cuentas: [("IF002", [1, 1, 6]), ("IF004", [8, 8, -20])])]);
            string[] De(string id, string regla) => [.. noticias.Single(n => n.EntidadId == id && n.Regla == regla).Advertencias];
            Assert.Contains("idéntico", Assert.Single(De("Repetido", "MOROSIDAD_MES")));
            Assert.Contains("base", Assert.Single(De("Base", "DEPOSITOS_MES")));
            Assert.Contains("signos opuestos", Assert.Single(De("Signos", "ROE_ANIO")));
        }
    }

    /// <summary><c>GET /api/noticias</c> sobre los datos reales.</summary>
    [Collection(ColeccionApi.Nombre)]
    public class NoticiasApiTests
    {
        private readonly HttpClient _cliente;
        private readonly ApiFactory _factory;

        public NoticiasApiTests(ApiFactory factory)
        {
            _factory = factory;
            _cliente = factory.ClienteAutenticado();
        }

        private async Task<(HttpStatusCode Status, JsonElement Json)> Get(string url)
        {
            var respuesta = await _cliente.GetAsync(url);
            return (respuesta.StatusCode, JsonDocument.Parse(await respuesta.Content.ReadAsStringAsync()).RootElement.Clone());
        }

        [Fact(DisplayName = "Noticias: por defecto el último corte, ordenadas y con el límite pedido")]
        public async Task PorDefecto()
        {
            var (status, json) = await Get("/api/noticias?limite=10");
            var (_, meta) = await Get("/api/meta");
            Assert.Equal(HttpStatusCode.OK, status);
            Assert.Equal(meta.GetProperty("ultimoCorteComun").GetString(), json.GetProperty("fecha").GetString());
            var puntajes = json.GetProperty("noticias").EnumerateArray().Select(n => n.GetProperty("puntaje").GetDouble()).ToArray();
            Assert.Equal(10, puntajes.Length);
            Assert.Equal(puntajes.OrderDescending(), puntajes);
            Assert.True(json.GetProperty("total").GetInt32() > 10);
        }

        [Fact(DisplayName = "Noticias: cada cifra coincide con el reporte de la entidad")]
        public async Task CifrasVerificables()
        {
            var (_, json) = await Get("/api/noticias?fecha=2026-07&limite=200");
            var noticias = json.GetProperty("noticias").EnumerateArray()
                .SelectMany(n => n.GetProperty("relacionadas").EnumerateArray().Prepend(n)).Where(n => n.GetProperty("tema").GetString() != "ranking").ToArray();
            Assert.NotEmpty(noticias);
            foreach (var n in noticias)
            {
                string Texto(string campo) => n.GetProperty(campo).GetString()!;
                var (_, reporte) = await Get($"/api/entidades/{Texto("entidadId")}/reporte?codigos={Uri.EscapeDataString(Texto("codigo"))}" +
                                             $"&desde={Texto("fechaComparacion")}&hasta={Texto("fecha")}");
                var valores = reporte.GetProperty("cuentas")[0].GetProperty("valores");
                Assert.Equal(n.GetProperty("valorAnterior").GetDouble(), valores[0].GetDouble());
                Assert.Equal(n.GetProperty("valorActual").GetDouble(), valores[valores.GetArrayLength() - 1].GetDouble());
            }
        }

        [Fact(DisplayName = "Noticias: los filtros de entidad, tipo y tema")]
        public async Task Filtros()
        {
            var (_, json) = await Get("/api/noticias?fecha=2026-07&entidad=COAC___CHUNCHI_LTDA&tema=morosidad");
            var chunchi = Assert.Single(json.GetProperty("noticias").EnumerateArray());
            Assert.Equal("MOROSIDAD_MES", chunchi.GetProperty("regla").GetString());
            Assert.Equal("MOROSIDAD_ANIO", Assert.Single(chunchi.GetProperty("relacionadas").EnumerateArray()).GetProperty("regla").GetString());
            (_, json) = await Get("/api/noticias?fecha=2026-07&tipo=banco&limite=200");
            Assert.NotEmpty(json.GetProperty("noticias").EnumerateArray());
            Assert.All(json.GetProperty("noticias").EnumerateArray(), n => Assert.Equal("banco", n.GetProperty("tipoEntidad").GetString()));
        }

        [Theory(DisplayName = "Noticias: parámetros inválidos")]
        [InlineData("fecha=2026-13", HttpStatusCode.BadRequest)]
        [InlineData("fecha=2027-02", HttpStatusCode.BadRequest)]
        [InlineData("tema=deportes", HttpStatusCode.BadRequest)]
        [InlineData("tipo=fintech", HttpStatusCode.BadRequest)]
        [InlineData("limite=0", HttpStatusCode.BadRequest)]
        [InlineData("entidad=NO_EXISTE", HttpStatusCode.NotFound)]
        public async Task Invalidos(string consulta, HttpStatusCode esperado) =>
            Assert.Equal(esperado, (await Get($"/api/noticias?{consulta}")).Status);

        [Fact(DisplayName = "Noticias: exige token")]
        public async Task ExigeToken() =>
            Assert.Equal(HttpStatusCode.Unauthorized, (await _factory.CreateClient().GetAsync("/api/noticias")).StatusCode);
    }
}
