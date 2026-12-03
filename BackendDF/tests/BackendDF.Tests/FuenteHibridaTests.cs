using BackendDF.Configuration;
using BackendDF.Data.FuenteHibrida;
using BackendDF.Data.FuenteSql;
using BackendDF.Data.Interfaces;
using BackendDF.Data.Repositorios;
using BackendDF.Logic.Dominio;
using BackendDF.Logic.Services;
using BackendDF.Models.DTOs;
using BackendDF.Models.Entities;
using Microsoft.Extensions.Logging.Abstractions;

namespace BackendDF.Tests
{
    /// <summary>
    /// Reglas de la fuente híbrida (informe §8.3) con dobles en memoria: sin BD ni archivos JSON.
    /// Ventana de prueba: 2024-01 → 2024-03; entidad BP__X = IFIID 260.
    /// </summary>
    public class FuenteHibridaTests
    {
        private static readonly string[] EjeJson = ["2023-12", "2024-01", "2024-02"];

        // ---------------------------------------------------------------------------------
        // Overlay por fila
        // ---------------------------------------------------------------------------------

        [Fact(DisplayName = "Híbrida: cuenta desde SQL en millones, otras filas del JSON recortadas a la ventana, 6/7 ocultas")]
        public async Task EntidadCombinaSqlYJson()
        {
            var json = new FuenteFalsa
            {
                Filas =
                [
                    Fila("EFI01", cuc: "@1", valores: [9, 9, 9]),
                    Fila("EFI01", cuc: "@6", valores: [5, 5, 5]),
                    Fila("EFI01", cuc: "pasipat", valores: [1, 2, 3])
                ]
            };
            var fuente = Crear(json, new RepositorioFalso());

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);

            Assert.Equal(["@1", "pasipat"], filas.Select(f => f.Cuc));
            Assert.All(filas, f => Assert.Equal(["2024-01", "2024-02", "2024-03"], f.Periodos));
            Assert.Equal([1.0, 2.0, 3.0], filas[0].Valores);                  // B11 en USD / 1e6
            Assert.Equal(2.0, filas[1].Valores[0]);                          // JSON 2024-01
            Assert.Equal(3.0, filas[1].Valores[1]);                          // JSON 2024-02
            Assert.True(double.IsNaN(filas[1].Valores[2]));                  // JSON sin 2024-03 → sin valor
            Assert.Same(filas[0].Periodos, filas[1].Periodos);               // eje compartido
            Assert.Equal(EjeJson, json.Filas[0].Periodos);                   // la caché JSON no se modifica
        }

        [Fact(DisplayName = "Híbrida: el mes sin fila en la BD queda sin valor (NaN ≠ 0)")]
        public async Task HuecoEnBdEsNaN()
        {
            var repo = new RepositorioFalso();
            repo.SaldosEntidad = Series(("1", "2024-01", 1e6), ("1", "2024-03", 3e6));
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] }, repo);

            var fila = (await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default)).Single();

            Assert.Equal(1.0, fila.Valores[0]);
            Assert.True(double.IsNaN(fila.Valores[1]));
            Assert.Equal(3.0, fila.Valores[2]);
        }

        [Theory(DisplayName = "Híbrida: macro y cuadros externos conservan las fechas del JSON")]
        [InlineData(TipoCuadro.Macro, "IEM111")]
        [InlineData(TipoCuadro.CarteraEntidad, "EFI09")]
        [InlineData(TipoCuadro.Sistema, "GEO01")]
        [InlineData(TipoCuadro.CarteraEntidad, "GEE01")]
        [InlineData(TipoCuadro.CarteraEntidad, "PDE02")]
        public async Task SinVentana(TipoCuadro tipo, string cuadro)
        {
            var json = new FuenteFalsa { Filas = [Fila(cuadro, cuc: "@1", valores: [9, 9, 9])] };
            var repo = new RepositorioFalso();
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(tipo, cuadro, null, "BP__X", null), default);

            Assert.Same(json.Filas, filas);
            Assert.Equal(0, repo.LlamadasSaldosEntidad);
        }

        [Fact(DisplayName = "Híbrida: en las series de sistema los cuadros geográficos conservan las fechas del JSON")]
        public async Task SistemaConGeograficos()
        {
            var json = new FuenteFalsa
            {
                Filas =
                [
                    Fila("SFN01", cuc: "@1", valores: [9, 9, 9], filtro: "Bancos Privados Grandes"),
                    Fila("GEO01", cuc: "01 - Azuay", id: "Total", valores: [4, 5, 6], filtro: "Bancos Privados Grandes")
                ]
            };
            var fuente = Crear(json, new RepositorioFalso());

            var filas = await fuente.ObtenerFilasSistemaAsync("Bancos Privados Grandes", default);

            Assert.Equal(["2024-01", "2024-02", "2024-03"], filas[0].Periodos);   // SFN01: ventana BD
            Assert.Equal([10.0, 20.0, 30.0], filas[0].Valores);
            Assert.Same(json.Filas[1], filas[1]);                                // GEO01: intacto
            Assert.Equal(EjeJson, filas[1].Periodos);
        }

        [Fact(DisplayName = "Híbrida: en balances solo la fila de saldo viene de SQL; ramas 6/7 ocultas en todas")]
        public async Task Balances()
        {
            var json = new FuenteFalsa
            {
                Filas =
                [
                    Fila("EFI06", codigoBase: "1", id: ReglasCuadro.IdSaldo, valores: [9, 9, 9]),
                    Fila("EFI06", codigoBase: "1", id: "Análisis Horizontal (%)", valores: [4, 5, 6]),
                    Fila("EFI06", codigoBase: "6", id: ReglasCuadro.IdSaldo, valores: [9, 9, 9]),
                    Fila("EFI06", codigoBase: "7", id: "Análisis Horizontal (%)", valores: [9, 9, 9])
                ]
            };
            var fuente = Crear(json, new RepositorioFalso());

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.BalancesEntidad, "EFI06", null, "BP__X", null), default);

            Assert.Equal(2, filas.Count);
            Assert.Equal([1.0, 2.0, 3.0], filas[0].Valores);
            Assert.Equal(5.0, filas[1].Valores[0]);
        }

        [Fact(DisplayName = "Híbrida: indicadores de EFI05 desde IndicadorData con su escala (SOLVENCIA ×100)")]
        public async Task Indicadores()
        {
            var json = new FuenteFalsa
            {
                Filas =
                [
                    Fila("EFI05", cuc: "SOLVENCIA", valores: [9, 9, 9]),
                    Fila("EFI05", cuc: "PTC", valores: [9, 9, 9]),
                    Fila("EFI05", cuc: "PTR_9", valores: [7, 7, 7])
                ]
            };
            var fuente = Crear(json, new RepositorioFalso());

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI05", null, "BP__X", null), default);

            Assert.Equal(13.5, filas[0].Valores[0], 9);       // 0,135 × 100
            Assert.Equal(2529.159469, filas[1].Valores[0], 9); // USD / 1e6
            Assert.Equal(7.0, filas[2].Valores[0]);           // no está en la BD → JSON
        }

        [Theory(DisplayName = "Híbrida: el sector se traduce a tipos y segmentos de Ifi (C3)")]
        [InlineData("Bancos Privados Grandes", "BP", "1")]
        [InlineData("Sistema Financiero Nacional (privado y eps)", "BP,COOP,MU", "")]
        [InlineData("Coop. Segmento 2", "COOP", "2")]
        public async Task Sectores(string filtro, string tipos, string segmentos)
        {
            var repo = new RepositorioFalso();
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("SFN01", cuc: "@1", valores: [9, 9, 9], filtro: filtro)] }, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Sistema, "SFN01", filtro, null, null), default);

            Assert.Equal(tipos, string.Join(',', repo.UltimosTipos!));
            Assert.Equal(segmentos, string.Join(',', repo.UltimosSegmentos ?? []));
            Assert.Equal([10.0, 20.0, 30.0], filas[0].Valores);
        }

        // ---------------------------------------------------------------------------------
        // Reportes
        // ---------------------------------------------------------------------------------

        [Fact(DisplayName = "Híbrida: REP01 toma las cuentas de SQL y los indicadores del JSON, en la ventana")]
        public async Task Reportes()
        {
            var reporte = new ReporteEntidad("BP__X", EjeJson,
                [new CuentaReporte("@1", "ACTIVO", [9, 9, 9]), new CuentaReporte("SOLVENCIA", null, [11, 12, 13])]);
            var json = new FuenteFalsa { Reportes = new Dictionary<string, ReporteEntidad> { ["BP__X"] = reporte } };
            var repo = new RepositorioFalso();
            var fuente = Crear(json, repo);

            var todos = await fuente.ObtenerReportesAsync(default);
            var uno = await fuente.ObtenerReporteAsync("BP__X", default);

            Assert.Equal(1, repo.LlamadasSaldosEntidades);
            Assert.Same(todos["BP__X"], uno);                    // reutiliza el índice ya armado
            Assert.Equal(["2024-01", "2024-02", "2024-03"], uno!.Periodos);
            Assert.Equal(2.0, uno.Valor(uno.BuscarCuenta("@1")!, "2024-02"));
            Assert.Equal(12.0, uno.Valor(uno.BuscarCuenta("SOLVENCIA")!, "2024-01"));
        }

        // ---------------------------------------------------------------------------------
        // Circuito, versión y mapa
        // ---------------------------------------------------------------------------------

        [Fact(DisplayName = "Híbrida: con SQL caído responde con el JSON, lo advierte y no reintenta hasta cerrar el circuito")]
        public async Task Fallback()
        {
            var json = new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] };
            var repo = new RepositorioFalso { Falla = true };
            var reloj = new RelojFalso();
            var fuente = Crear(json, repo, reloj);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            Assert.Same(json.Filas, filas);
            Assert.True(fuente.SqlNoDisponible);

            await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            Assert.Equal(1, repo.LlamadasVentana);                // circuito abierto: no reintenta

            var info = await fuente.ObtenerInfoAsync(default);
            Assert.Contains(info.Advertencias, a => a.Contains("SQL no está disponible", StringComparison.Ordinal));

            repo.Falla = false;
            reloj.Avanzar(TimeSpan.FromSeconds(61));
            filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            Assert.False(fuente.SqlNoDisponible);
            Assert.Equal([1.0, 2.0, 3.0], filas[0].Valores);
        }

        [Fact(DisplayName = "Híbrida: si cambia la firma de la carga, cambia la versión y se vacían las cachés")]
        public async Task CambioDeFirma()
        {
            var repo = new RepositorioFalso();
            var reloj = new RelojFalso();
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] }, repo, reloj);
            var consulta = new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null);

            await fuente.ObtenerFilasAsync(consulta, default);
            await fuente.ObtenerFilasAsync(consulta, default);
            var v1 = await fuente.ObtenerVersionDatosAsync(default);
            Assert.Equal(1, repo.LlamadasSaldosEntidad);           // caché

            repo.Ventana = repo.Ventana with { Firma = "f2" };
            reloj.Avanzar(TimeSpan.FromMinutes(11));
            await fuente.ObtenerFilasAsync(consulta, default);      // plazo vencido: sigue con el contexto vigente
            Assert.Equal(1, repo.LlamadasSaldosEntidad);
            await fuente.RevisionEnCurso;                            // la revisión corre en segundo plano

            await fuente.ObtenerFilasAsync(consulta, default);
            var v2 = await fuente.ObtenerVersionDatosAsync(default);

            Assert.Equal(2, repo.LlamadasSaldosEntidad);
            Assert.True(v2 > v1);
        }

        [Fact(DisplayName = "Híbrida: con el plazo vencido la petición no espera la revisión de la ventana")]
        public async Task RevisionEnSegundoPlano()
        {
            var repo = new RepositorioFalso();
            var reloj = new RelojFalso();
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] }, repo, reloj);
            var consulta = new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null);
            await fuente.ObtenerFilasAsync(consulta, default);      // primera carga: sí espera la ventana

            repo.Bloqueo = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            repo.EntradaVentana = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            reloj.Avanzar(TimeSpan.FromMinutes(11));

            var filas = await fuente.ObtenerFilasAsync(consulta, default).WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal([1.0, 2.0, 3.0], filas[0].Valores);         // respondió con el contexto vigente
            await repo.EntradaVentana.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal(2, repo.LlamadasVentana);                   // la revisión arrancó…
            Assert.False(fuente.RevisionEnCurso.IsCompleted);        // …y sigue esperando a la BD

            await fuente.ObtenerFilasAsync(consulta, default).WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal(2, repo.LlamadasVentana);                   // no se lanza una segunda revisión

            repo.Bloqueo.SetResult();
            await fuente.RevisionEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
        }

        [Fact(DisplayName = "Mapa de entidades: IFIID desalineado se resuelve por RUC; RUC ausente queda fuera")]
        public void MapaPorRuc()
        {
            var mapa = new MapaEntidades(
            [
                new("BP__A", 1, "R-A", null),
                new("BP__B", 2, "R-B", null),
                new("BP__C", 3, "R-C", null)
            ]);
            var (ids, advertencias) = mapa.Resolver([new IfiBd(1, "R-A", null, "BP", 1), new IfiBd(9, "R-B", null, "BP", 2)]);

            Assert.Equal(1, ids["bp__a"]);
            Assert.Equal(9, ids["BP__B"]);
            Assert.False(ids.ContainsKey("BP__C"));
            Assert.Equal(2, advertencias.Count);
        }

        [Fact(DisplayName = "Reglas: cuentas numéricas, grupos omitidos y meses de la ventana")]
        public void Reglas()
        {
            Assert.Equal("1101", ReglasCuadro.Cuenta("@1101"));
            Assert.Null(ReglasCuadro.Cuenta("@4101A"));
            Assert.Null(ReglasCuadro.Cuenta("SOLVENCIA"));
            Assert.Equal("110105", ReglasCuadro.Cuenta(new FilaDatos { CodigoBase = " 110105 ", Cuc = "x" }));
            var reglas = new ReglasCuadro(new SqlSettings());
            Assert.True(reglas.Omitida("6401"));
            Assert.False(reglas.Omitida("1601"));
            Assert.Equal(["2025-11", "2025-12", "2026-01"], Periodos.Meses("2025-11", "2026-01"));
        }

        // ---------------------------------------------------------------------------------
        // Fase 2: catálogo de cuadros en la BD
        // ---------------------------------------------------------------------------------

        private static FilaCatalogoBd FilaCat(int id, string? codigo, string variable, string calculo,
            string idSub = "", string? codigoBase = null, int nivel = 1, string? grupo = "G") =>
            new(id, "*", idSub, id * 10, codigo, codigoBase, grupo, variable, nivel, null, "Millones USD", calculo);

        private static CuadroBd CuadroCat(string id, string ambito = "ENTIDAD", string tipo = "Entidad", bool fechasJson = false) =>
            new(id, $"TÍTULO {id}", "Millones USD", ambito, tipo, "mensual", fechasJson, 10, ["*"]);

        [Fact(DisplayName = "Catálogo: orden, texto y cálculos de la BD; filas pendientes con el valor del JSON")]
        public async Task CatalogoEntidad()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI01")] };
            repo.Calculados["EFI01"] = new CuadroCalculadoBd(
                [
                    FilaCat(1, "pasipat", "TOTAL PASIVO Y PATRIMONIO", "SUMA"),
                    FilaCat(2, "@1", "ACTIVO (texto de dbo.Cuenta)", "SUMA"),
                    FilaCat(3, "IF_X", "Pendiente", "JSON"),
                    FilaCat(4, "SIN_JSON", "Sin fila en el JSON", "JSON")
                ],
                Series(("1", "2024-01", 5), ("1", "2024-02", 6), ("1", "2024-03", 7),
                       ("2", "2024-01", 10), ("2", "2024-03", 30)));
            var json = new FuenteFalsa
            {
                Filas =
                [
                    Fila("EFI01", cuc: "@1", valores: [9, 9, 9]),
                    Fila("EFI01", cuc: "IF_X", valores: [1, 2, 3]),
                    Fila("EFI01", cuc: "SOLO_EN_JSON", valores: [4, 4, 4])
                ]
            };
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);

            Assert.Equal(["pasipat", "@1", "IF_X", "SIN_JSON"], filas.Select(f => f.Cuc));       // orden del catálogo
            Assert.Equal("ACTIVO (texto de dbo.Cuenta)", filas[1].Variable);
            Assert.Equal("TÍTULO EFI01", filas[0].Titulo);
            Assert.All(filas, f => Assert.Equal(["2024-01", "2024-02", "2024-03"], f.Periodos));
            Assert.Equal([5.0, 6.0, 7.0], filas[0].Valores);                                      // calculado por el SP
            Assert.True(double.IsNaN(filas[1].Valores[1]));                                       // mes sin dato en la BD
            Assert.Equal(2.0, filas[2].Valores[0]);                                               // pendiente: JSON 2024-01
            Assert.True(double.IsNaN(filas[2].Valores[2]));
            Assert.All(filas[3].Valores, v => Assert.True(double.IsNaN(v)));                     // pendiente sin JSON
            Assert.Equal(1, filas[0].NivelJerarquia);
            Assert.Equal(0, repo.LlamadasSaldosEntidad);                                          // no usa la ruta de Fase 1
        }

        [Theory(DisplayName = "Catálogo: sin filas pendientes no lee el JSON; con pendientes o sin conteos, sí")]
        [InlineData(0, 0)]
        [InlineData(3, 1)]
        [InlineData(null, 1)]
        public async Task CatalogoSinPendientesNoLeeJson(int? filasJson, int lecturasJson)
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI01") with { FilasJson = filasJson }] };
            repo.Calculados["EFI01"] = new CuadroCalculadoBd([FilaCat(1, "@1", "ACTIVO", "SUMA")],
                Series(("1", "2024-01", 5), ("1", "2024-02", 6), ("1", "2024-03", 7)));
            var json = new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] };
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);

            Assert.Equal(lecturasJson, json.LlamadasFilas);
            Assert.Equal([5.0, 6.0, 7.0], filas.Single().Valores);   // mismo resultado con o sin leer el JSON
            Assert.Equal(OrigenDatos.Bd, filas.Single().Origen);
        }

        [Fact(DisplayName = "Catálogo: el cuadro armado se reutiliza; la ruta de respaldo (SP caído) no se guarda")]
        public async Task CatalogoArmadoEnCache()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI01")], FallaCuadros = true };
            repo.Calculados["EFI01"] = new CuadroCalculadoBd([FilaCat(1, "@1", "ACTIVO", "SUMA")],
                Series(("1", "2024-01", 5), ("1", "2024-02", 6), ("1", "2024-03", 7)));
            var reloj = new RelojFalso();
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] }, repo, reloj);
            var consulta = new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null);

            var respaldo = await fuente.ObtenerFilasAsync(consulta, default);
            Assert.Equal(OrigenDatos.Json, respaldo.Single().Origen); // SP caído: circuito abierto, valor del JSON

            repo.FallaCuadros = false;
            reloj.Avanzar(TimeSpan.FromSeconds(61));                   // se cierra el circuito
            var primera = await fuente.ObtenerFilasAsync(consulta, default);
            var segunda = await fuente.ObtenerFilasAsync(consulta, default);

            Assert.Equal([5.0, 6.0, 7.0], primera.Single().Valores);  // ya no el respaldo
            Assert.Same(primera, segunda);                             // armado una sola vez
        }

        [Fact(DisplayName = "Catálogo: cuadro sin filas con fórmula no llama al SP de valores y cachea la plantilla por variante")]
        public async Task CatalogoSoloPendientesUsaPlantilla()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI08", tipo: "CarteraEntidad") with { FilasBd = 0, FilasJson = 1 }] };
            repo.Calculados["EFI08"] = new CuadroCalculadoBd([FilaCat(1, "pro_cor", "Corporativo", "JSON", idSub: "Productivo")], SeriesBd.Vacia);
            var json = new FuenteFalsa { Filas = [Fila("EFI08", cuc: "pro_cor", id: "Productivo", valores: [1, 2, 3])] };
            var fuente = Crear(json, repo);
            var consulta = new ConsultaFilas(TipoCuadro.CarteraEntidad, "EFI08", null, "BP__X", "Productivo");

            var fila = (await fuente.ObtenerFilasAsync(consulta, default)).Single();
            await fuente.ObtenerFilasAsync(consulta, default);

            Assert.Equal([2.0, 3.0], fila.Valores[..2]);              // valores del JSON en la ventana, como antes
            Assert.True(double.IsNaN(fila.Valores[2]));
            Assert.Equal(OrigenDatos.Json, fila.Origen);
            Assert.Equal(0, repo.LlamadasCuadro);                     // sin SP de valores
            Assert.Equal(1, repo.LlamadasPlantilla);                  // plantilla una vez por variante
            Assert.Equal("*", repo.UltimaVariante);
        }

        [Theory(DisplayName = "Catálogo: clave de variante de un sector igual que api.ObtenerCuadroSector")]
        [InlineData(new[] { "MU", "BP", "COOP" }, null, "BP,COOP,MU")]
        [InlineData(new[] { "coop" }, new[] { 2 }, "COOP:2")]
        [InlineData(new[] { "BP" }, new[] { 3, 1 }, "BP:1,3")]
        public void ClaveSector(string[] tipos, int[]? segmentos, string esperada) =>
            Assert.Equal(esperada, FuenteDatosHibrida.ClaveSector(new ReglaSector(tipos, segmentos)));

        [Fact(DisplayName = "Catálogo: balance de una entidad sin balance JSON sigue consultando el JSON (mismo error que antes)")]
        public async Task CatalogoSinBalanceConsultaJson()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI06", tipo: "BalancesEntidad") with { FilasJson = 0 }] };
            repo.Calculados["EFI06"] = new CuadroCalculadoBd([FilaCat(1, "@1", "ACTIVO", "SUMA")], Series(("1", "2024-01", 5)));
            var json = new FuenteFalsa { Filas = [] };              // BP__X no tiene balance (TieneBalance = false)
            var fuente = Crear(json, repo);

            await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.BalancesEntidad, "EFI06", null, "BP__X", "Saldo Millones USD"), default);

            Assert.Equal(1, json.LlamadasFilas);
        }

        [Fact(DisplayName = "Catálogo: cuadro con FechasJson conserva el eje del JSON")]
        public async Task CatalogoFechasJson()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI09", tipo: "CarteraEntidad", fechasJson: true)] };
            repo.Calculados["EFI09"] = new CuadroCalculadoBd([FilaCat(1, "IF007_1R1", "Rango 1", "JSON", idSub: "Productivo")], SeriesBd.Vacia);
            var json = new FuenteFalsa { Filas = [Fila("EFI09", cuc: "IF007_1R1", id: "Productivo", valores: [1, 2, 3])] };
            var fuente = Crear(json, repo);

            var fila = (await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.CarteraEntidad, "EFI09", null, "BP__X", "Productivo"), default)).Single();

            Assert.Equal(EjeJson, fila.Periodos);
            Assert.Equal([1.0, 2.0, 3.0], fila.Valores);
            Assert.Equal("Productivo", repo.UltimoIdSub);
        }

        [Fact(DisplayName = "Catálogo: balance de sector con nivel de árbol y pendiente emparejada por código de cuenta")]
        public async Task CatalogoBalancesSector()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("SFN06", "SECTOR", "Balances")] };
            repo.Calculados["SFN06"] = new CuadroCalculadoBd(
                [FilaCat(1, null, "1101.    Caja", "JSON", idSub: "Análisis Horizontal (%)", codigoBase: "1101", nivel: 3, grupo: null)],
                SeriesBd.Vacia);
            var json = new FuenteFalsa
            {
                Filas = [Fila("SFN06", codigoBase: "1101", id: "Análisis Horizontal (%)", valores: [7, 8, 9], filtro: "Bancos Privados Grandes")]
            };
            var fuente = Crear(json, repo);

            var fila = (await fuente.ObtenerFilasAsync(
                new ConsultaFilas(TipoCuadro.Balances, "SFN06", "Bancos Privados Grandes", null, "Análisis Horizontal (%)"), default)).Single();

            Assert.Equal("BP", string.Join(',', repo.UltimosTipos!));
            Assert.Equal("1", string.Join(',', repo.UltimosSegmentos!));
            Assert.Equal(3, fila.Nivel);
            Assert.Equal(0, fila.NivelJerarquia);
            Assert.Equal("1101", fila.CodigoBase);
            Assert.Equal(8.0, fila.Valores[0]);
        }

        [Fact(DisplayName = "Catálogo: REP01 de todas las entidades con una sola carga masiva")]
        public async Task CatalogoReportes()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("REP01", tipo: "Reporte")] };
            repo.Calculados["REP01"] = new CuadroCalculadoBd(
                [FilaCat(1, "@1", "1.    ACTIVO", "SUMA"), FilaCat(2, "SOLVENCIA", "Solvencia", "JSON")],
                Series(("1", "2024-01", 100), ("1", "2024-02", 200)));
            var reporte = new ReporteEntidad("BP__X", EjeJson,
                [new CuentaReporte("SOLVENCIA", null, [11, 12, 13]), new CuentaReporte("@1", "ACTIVO", [9, 9, 9])]);
            var json = new FuenteFalsa { Reportes = new Dictionary<string, ReporteEntidad> { ["BP__X"] = reporte } };
            var fuente = Crear(json, repo);

            var todos = await fuente.ObtenerReportesAsync(default);
            var uno = await fuente.ObtenerReporteAsync("BP__X", default);

            Assert.Equal(1, repo.LlamadasValoresMasivos);
            Assert.Same(todos["BP__X"], uno);
            Assert.Equal(["@1", "SOLVENCIA"], uno!.Cuentas.Select(c => c.Cuc));                  // orden del catálogo
            Assert.Equal(200.0, uno.Valor(uno.BuscarCuenta("@1")!, "2024-02"));
            Assert.Equal(12.0, uno.Valor(uno.BuscarCuenta("SOLVENCIA")!, "2024-01"));
        }

        // Fase 3 · paso 2: la ventana de la BD empieza en 2024-01 (eje del repositorio falso).
        private static FilaCatalogoBd[] FilasConOperaciones() =>
        [
            FilaCat(1, "IF002", "ROA", "RATIO") with { OperacionN = "ANUALIZADO", OperacionD = "PROMEDIO_DIC_ROA" },
            FilaCat(2, "@5A", "Ingresos anualizados", "SUMA") with { OperacionN = "ANUALIZADO" },
            FilaCat(3, "tasa_14", "Crecimiento anual", "RATIO") with { OperacionN = "VARIACION_12", OperacionD = "RETARDO_12" },
            FilaCat(4, "VAR_1", "Variación mensual", "SUMA") with { OperacionN = "VARIACION_1" },
            FilaCat(5, "IF_X", "Pendiente", "JSON")
        ];

        [Fact(DisplayName = "Catálogo: operaciones en el tiempo marcan hasta dónde falta la historia previa")]
        public async Task CatalogoSinHistoria()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI11")] };
            repo.Calculados["EFI11"] = new CuadroCalculadoBd(FilasConOperaciones(), Series(("2", "2024-01", 12), ("4", "2024-02", 1)));
            var json = new FuenteFalsa
            {
                Cuadros = [new CuadroFuente { Id = "EFI11", Titulo = "T", Origen = "entidad", Tipo = TipoCuadro.Entidad }]
            };
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI11", null, "BP__X", null), default);
            Assert.Equal(["2024-12", null, "2024-12", "2024-01", null], filas.Select(f => f.SinHistoriaHasta));

            var servicio = new CuadrosService(fuente);
            var dto = await servicio.ObtenerAsync("EFI11", new ParametrosCuadro(null, "BP__X", null, null, null, null), default);
            Assert.Equal(["2024-12", null, "2024-12", "2024-01", null], dto.Filas.Select(f => f.SinHistoriaHasta));
            Assert.Contains(dto.Notas, n => n.Contains("hasta 2024-12", StringComparison.Ordinal));

            // Con el rango desde 2024-02, la variación mensual ya no tiene vacíos por historia a la vista.
            dto = await servicio.ObtenerAsync("EFI11", new ParametrosCuadro(null, "BP__X", null, null, "2024-02", null), default);
            Assert.Null(dto.Filas[3].SinHistoriaHasta);
            Assert.Equal("2024-12", dto.Filas[2].SinHistoriaHasta);

            // Sin notas pedidas no se agrega la nota.
            dto = await servicio.ObtenerAsync("EFI11", new ParametrosCuadro(null, "BP__X", null, null, null, null, Notas: false), default);
            Assert.Empty(dto.Notas);
        }

        [Theory(DisplayName = "Catálogo: la operación por término (fuentes y usos) también marca el primer mes sin historia")]
        [InlineData("ALZA_1", "2024-01")]
        [InlineData("BAJA_1", "2024-01")]
        [InlineData("VARIACION_1", "2024-01")]
        [InlineData(null, null)]
        public void SinHistoriaPorTermino(string? operacionTermino, string? esperado)
        {
            var fila = FilaCat(1, null, "ACTIVO", "SUMA", grupo: "FUENTES") with { OperacionTermino = operacionTermino };
            Assert.Equal(esperado, fila.SinHistoriaHasta("2024-01"));

            // La más larga de las dos manda: un término a 1 mes no acorta una operación de fila a 12.
            Assert.Equal("2024-12", (fila with { OperacionN = "VARIACION_12" }).SinHistoriaHasta("2024-01"));
        }

        [Fact(DisplayName = "Catálogo: REP01 también marca las cuentas sin historia previa")]
        public async Task CatalogoReportesSinHistoria()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("REP01", tipo: "Reporte")] };
            repo.Calculados["REP01"] = new CuadroCalculadoBd(FilasConOperaciones(), SeriesBd.Vacia);
            var json = new FuenteFalsa
            {
                Reportes = new Dictionary<string, ReporteEntidad>
                {
                    ["BP__X"] = new("BP__X", EjeJson, [new CuentaReporte("IF_X", null, [1, 2, 3])])
                }
            };
            var fuente = Crear(json, repo);

            var reporte = (await fuente.ObtenerReporteAsync("BP__X", default))!;
            Assert.Equal(["2024-12", null, "2024-12", "2024-01", null], reporte.Cuentas.Select(c => c.SinHistoriaHasta));

            var dto = (await new ReportesService(fuente).ObtenerReporteAsync("BP__X", "tasa_14,VAR_1", "2024-02", null, default)).Resultado;
            Assert.Equal(["2024-12", null], dto.Cuentas.Select(c => c.SinHistoriaHasta));
        }

        // ---- Fuente de los datos (bd / json / mixto) ----

        [Fact(DisplayName = "Fuente de datos: catálogo → fila calculada bd, pendiente con JSON json, sin JSON null; cuadro mixto")]
        public async Task FuenteDatosCatalogo()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI01")] };
            repo.Calculados["EFI01"] = new CuadroCalculadoBd(
                [FilaCat(1, "@1", "ACTIVO", "SUMA"), FilaCat(2, "IF_X", "Pendiente", "JSON"), FilaCat(3, "SIN_JSON", "Sin JSON", "JSON")],
                Series(("1", "2024-01", 5)));
            var json = new FuenteFalsa
            {
                Filas = [Fila("EFI01", cuc: "IF_X", valores: [1, 2, 3])],
                Cuadros = [new CuadroFuente { Id = "EFI01", Titulo = "T", Origen = "entidad", Tipo = TipoCuadro.Entidad }]
            };
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            Assert.Equal([OrigenDatos.Bd, OrigenDatos.Json, null], filas.Select(f => f.Origen));

            var dto = await new CuadrosService(fuente).ObtenerAsync("EFI01", new ParametrosCuadro(null, "BP__X", null, null, null, null), default);
            Assert.Equal([OrigenDatos.Bd, OrigenDatos.Json, null], dto.Filas.Select(f => f.FuenteDatos));
            Assert.Equal(OrigenDatos.Mixto, dto.FuenteDatos);
            Assert.Equal(new FilasPorFuenteDTO(1, 1, 1), dto.FilasPorFuente);
        }

        [Fact(DisplayName = "Fuente de datos: ruta de Fase 1 → indicador de IndicadorData bd, fila sin dato en la BD json")]
        public async Task FuenteDatosFase1()
        {
            var json = new FuenteFalsa { Filas = [Fila("EFI05", cuc: "SOLVENCIA", valores: [9, 9, 9]), Fila("EFI05", cuc: "PTR_9", valores: [7, 7, 7])] };
            var fuente = Crear(json, new RepositorioFalso());

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI05", null, "BP__X", null), default);

            Assert.Equal([OrigenDatos.Bd, OrigenDatos.Json], filas.Select(f => f.Origen));
        }

        [Fact(DisplayName = "Fuente de datos: con SQL caído todo es JSON (filas y resumen de /meta)")]
        public async Task FuenteDatosSqlCaido()
        {
            var json = new FuenteFalsa
            {
                Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])],
                Cuadros = [new CuadroFuente { Id = "EFI01" }, new CuadroFuente { Id = "IEM01" }]
            };
            var fuente = Crear(json, new RepositorioFalso { Falla = true });

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            var info = await fuente.ObtenerInfoAsync(default);

            Assert.All(filas, f => Assert.Equal(OrigenDatos.Json, f.Origen));
            Assert.Equal(new CuadrosPorOrigen(0, 2, 0), info.CuadrosPorOrigen);
        }

        [Fact(DisplayName = "Fuente de datos: REP01 del catálogo marca cada cuenta y el reporte queda mixto")]
        public async Task FuenteDatosReporte()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("REP01", tipo: "Reporte")] };
            repo.Calculados["REP01"] = new CuadroCalculadoBd(
                [FilaCat(1, "@1", "1.    ACTIVO", "SUMA"), FilaCat(2, "SOLVENCIA", "Solvencia", "JSON")],
                Series(("1", "2024-01", 100)));
            var reporte = new ReporteEntidad("BP__X", EjeJson, [new CuentaReporte("SOLVENCIA", null, [11, 12, 13])]);
            var fuente = Crear(new FuenteFalsa { Reportes = new Dictionary<string, ReporteEntidad> { ["BP__X"] = reporte } }, repo);

            var dto = (await new ReportesService(fuente).ObtenerReporteAsync("BP__X", null, null, null, default)).Resultado;

            Assert.Equal([OrigenDatos.Bd, OrigenDatos.Json], dto.Cuentas.Select(c => c.FuenteDatos));
            Assert.Equal(OrigenDatos.Mixto, dto.FuenteDatos);
            Assert.Equal(new FilasPorFuenteDTO(1, 1, 0), dto.FilasPorFuente);
        }

        [Fact(DisplayName = "Fuente de datos: /meta cuenta los cuadros bd, json (macro) y mixtos según el catálogo")]
        public async Task FuenteDatosMeta()
        {
            var json = new FuenteFalsa
            {
                Cuadros = [new CuadroFuente { Id = "EFI01" }, new CuadroFuente { Id = "EFI11" }, new CuadroFuente { Id = "EFI09" },
                           new CuadroFuente { Id = "IEM01" }]
            };
            var repo = new RepositorioFalso
            {
                Cuadros =
                [
                    CuadroCat("EFI01") with { FilasBd = 202, FilasJson = 0 },
                    CuadroCat("EFI11") with { FilasBd = 2, FilasJson = 39 },
                    CuadroCat("EFI09", fechasJson: true) with { FilasBd = 0, FilasJson = 252 }
                ]
            };

            var info = await Crear(json, repo).ObtenerInfoAsync(default);
            var meta = await new MetaService(Crear(json, repo)).ObtenerAsync(default);

            Assert.Equal(new CuadrosPorOrigen(1, 2, 1), info.CuadrosPorOrigen);   // EFI01 bd; EFI09 e IEM01 json; EFI11 mixto
            Assert.Equal(new CuadrosPorFuenteDTO(1, 2, 1), meta.CuadrosPorFuente);
        }

        [Fact(DisplayName = "Fuente de datos: sin los conteos del catálogo (falta 08) el resumen es null y se advierte")]
        public async Task FuenteDatosMetaSin08()
        {
            var json = new FuenteFalsa { Cuadros = [new CuadroFuente { Id = "EFI01" }] };
            var info = await Crear(json, new RepositorioFalso { Cuadros = [CuadroCat("EFI01")] }).ObtenerInfoAsync(default);

            Assert.Null(info.CuadrosPorOrigen);
            Assert.Contains(info.Advertencias, a => a.Contains("08_origen_cuadros", StringComparison.Ordinal));
        }

        [Fact(DisplayName = "Catálogo: si el SP del cuadro falla se sirve la ruta de Fase 1 (plantilla JSON)")]
        public async Task CatalogoFallaSql()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI01")], FallaCuadros = true };
            var json = new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9]), Fila("EFI01", cuc: "@6", valores: [5, 5, 5])] };
            var fuente = Crear(json, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);

            Assert.True(fuente.SqlNoDisponible);
            Assert.Equal(["@1"], filas.Select(f => f.Cuc));                                      // plantilla JSON sin 6/7
            Assert.Equal(9.0, filas[0].Valores[0]);                                               // valor JSON
        }

        [Fact(DisplayName = "Catálogo no instalado: se usa la plantilla JSON y /meta lo advierte (no es caída de SQL)")]
        public async Task CatalogoNoInstalado()
        {
            var repo = new RepositorioFalso { CatalogoNoInstalado = true };
            var fuente = Crear(new FuenteFalsa { Filas = [Fila("EFI01", cuc: "@1", valores: [9, 9, 9])] }, repo);

            var filas = await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Entidad, "EFI01", null, "BP__X", null), default);
            var info = await fuente.ObtenerInfoAsync(default);

            Assert.False(fuente.SqlNoDisponible);
            Assert.Equal([1.0, 2.0, 3.0], filas[0].Valores);                                      // Fase 1: cuenta desde SQL
            Assert.Contains(info.Advertencias, a => a.Contains("Catálogo de cuadros no disponible", StringComparison.Ordinal));
        }

        [Fact(DisplayName = "Variantes: exacta, luego solo tipos, luego '*'")]
        public void ResolverVariante()
        {
            var cuadro = new CuadroBd("CAR02", "T", null, "SECTOR", "Cartera", "mensual", false, 1, ["BP", "BP:2", "COOP", "*"]);
            Assert.Equal("BP:2", cuadro.ResolverVariante("BP:2"));
            Assert.Equal("BP", cuadro.ResolverVariante("BP:1"));
            Assert.Equal("*", cuadro.ResolverVariante("MU"));
            Assert.Equal("*", cuadro.ResolverVariante(null));
        }

        // ---------------------------------------------------------------------------------
        // Precálculo (fase 4). En las pruebas el precalculado (5, 6, 7) difiere a propósito del
        // cálculo en vivo (1, 2, 3) para saber qué ruta se usó; en la BD real son iguales.
        // ---------------------------------------------------------------------------------

        private const string Nacional = "Sistema Financiero Nacional (privado y eps)";

        private static EstadoCalculoBd Estado(int? carga, params string[] vigentes) =>
            new(carga, carga is null ? null : new DateTime(2026, 10, 1, 0, 0, 0, DateTimeKind.Utc), carga, "f1",
                carga is null ? null : "LISTA", null, null, null, false, vigentes, new Dictionary<string, int> { [Nacional] = 1 });

        private static PrecalculoSettings ConPrecalculo(bool calcular = false) => new() { Habilitado = true, Calcular = calcular };

        private static ConsultaFilas Consulta(string cuadro) => new(TipoCuadro.Entidad, cuadro, null, "BP__X", null);

        private static RepositorioFalso RepoPrecalculo(params string[] cuadros)
        {
            var repo = new RepositorioFalso { Cuadros = [.. cuadros.Select(c => CuadroCat(c) with { FilasBd = 1, FilasJson = 0 })] };
            foreach (var c in cuadros)
            {
                repo.Calculados[c] = new CuadroCalculadoBd([FilaCat(1, "@1", "ACTIVO", "SUMA")],
                    Series(("1", "2024-01", 1), ("1", "2024-02", 2), ("1", "2024-03", 3)));
                repo.Precalculados[c] = [new SeriePrecalculadaBd(260, "", 1, "2024-01", [5, 6, 7])];
            }
            return repo;
        }

        [Fact(DisplayName = "Precálculo: un cuadro vigente se lee ya calculado, sin el SP en vivo")]
        public async Task PrecalculoVigente()
        {
            var repo = RepoPrecalculo("EFI01");
            repo.EstadoCalculo = Estado(7, "EFI01");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo());

            var fila = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default)).Single();

            Assert.Equal([5.0, 6.0, 7.0], fila.Valores);
            Assert.Equal(OrigenDatos.Bd, fila.Origen);
            Assert.Equal(0, repo.LlamadasCuadro);
            Assert.Equal(7, repo.UltimaCargaLeida);
            Assert.Equal(0, repo.LlamadasCalcular);
        }

        [Theory(DisplayName = "Precálculo: deshabilitado o cuadro no vigente → cálculo en vivo, como antes")]
        [InlineData(false, true)]
        [InlineData(true, false)]
        public async Task PrecalculoNoSeUsa(bool habilitado, bool vigente)
        {
            var repo = RepoPrecalculo("EFI01");
            repo.EstadoCalculo = vigente ? Estado(7, "EFI01") : Estado(7);
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: new PrecalculoSettings { Habilitado = habilitado, Calcular = false });

            var fila = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default)).Single();

            Assert.Equal([1.0, 2.0, 3.0], fila.Valores);
            Assert.Equal(1, repo.LlamadasCuadro);
            Assert.Equal(0, repo.LlamadasPrecalculo);
            Assert.Equal(habilitado ? 1 : 0, repo.LlamadasEstado);
        }

        [Fact(DisplayName = "Precálculo: una entidad sin valores precalculados se calcula en vivo (nunca un cuadro vacío)")]
        public async Task PrecalculoSinValoresVaEnVivo()
        {
            var repo = RepoPrecalculo("EFI01");
            repo.Precalculados["EFI01"].Clear();
            repo.EstadoCalculo = Estado(7, "EFI01");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo());

            var fila = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default)).Single();

            Assert.Equal([1.0, 2.0, 3.0], fila.Valores);
            Assert.Equal(1, repo.LlamadasPrecalculo);
            Assert.Equal(1, repo.LlamadasCuadro);
        }

        [Fact(DisplayName = "Precálculo: sin carga lista se calcula una vez en segundo plano; mientras tanto, en vivo; después se lee")]
        public async Task PrecalculoSeCalcula()
        {
            var repo = RepoPrecalculo("EFI01", "EFI02");
            repo.EstadoCalculo = Estado(null);
            repo.EstadoTrasCalcular = Estado(8, "EFI01", "EFI02");
            repo.BloqueoCalculo = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo(calcular: true));

            var antes = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default).WaitAsync(TimeSpan.FromSeconds(5))).Single();
            Assert.Equal([1.0, 2.0, 3.0], antes.Valores);                   // mientras calcula: en vivo, sin esperar
            Assert.False(fuente.CalculoEnCurso.IsCompleted);

            repo.BloqueoCalculo.SetResult();
            await fuente.CalculoEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
            var despues = (await fuente.ObtenerFilasAsync(Consulta("EFI02"), default)).Single();

            Assert.Equal([5.0, 6.0, 7.0], despues.Valores);                 // ya calculado
            Assert.Equal(1, repo.LlamadasCalcular);
            Assert.Equal([260], repo.UltimasEntidadesCalculadas);           // las entidades del mapa
        }

        [Theory(DisplayName = "Precálculo: no se lanza con Calcular=false, con otro cálculo en curso ni tras un error reciente")]
        [InlineData("apagado")]
        [InlineData("en curso")]
        [InlineData("error reciente")]
        public async Task PrecalculoNoSeLanza(string caso)
        {
            var repo = RepoPrecalculo("EFI01");
            repo.EstadoCalculo = caso switch
            {
                "en curso" => Estado(null) with { EnCurso = true },
                "error reciente" => Estado(null) with
                {
                    UltimoEstado = "ERROR", UltimaFirma = "f1", UltimoFin = new DateTime(2026, 10, 1, 11, 0, 0, DateTimeKind.Utc)
                },
                _ => Estado(null)
            };
            var fuente = Crear(new FuenteFalsa(), repo, new RelojFalso(), ConPrecalculo(calcular: caso != "apagado"));

            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);
            await fuente.CalculoEnCurso;

            Assert.Equal(0, repo.LlamadasCalcular);
        }

        [Fact(DisplayName = "Precálculo: sin los SP de la fase 4 se calcula en vivo, se avisa en /meta y no se abre el circuito")]
        public async Task PrecalculoNoInstalado()
        {
            var repo = RepoPrecalculo("EFI01");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo(calcular: true));

            var fila = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default)).Single();
            var info = await fuente.ObtenerInfoAsync(default);

            Assert.Equal([1.0, 2.0, 3.0], fila.Valores);
            Assert.False(fuente.SqlNoDisponible);
            Assert.Equal(0, repo.LlamadasCalcular);
            Assert.Contains(info.Advertencias, a => a.StartsWith("Precálculo no disponible", StringComparison.Ordinal));
        }

        [Fact(DisplayName = "Precálculo: REP01 de todas las entidades sale del precálculo, sin la carga masiva en vivo")]
        public async Task PrecalculoReportes()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("REP01", tipo: "Reporte") with { FilasBd = 1, FilasJson = 1 }] };
            repo.Calculados["REP01"] = new CuadroCalculadoBd(
                [FilaCat(1, "@1", "1.    ACTIVO", "SUMA"), FilaCat(2, "SOLVENCIA", "Solvencia", "JSON")],
                Series(("1", "2024-01", 100), ("1", "2024-02", 200)));
            repo.Precalculados["REP01"] = [new SeriePrecalculadaBd(260, "", 1, "2024-01", [500, 600])];
            repo.EstadoCalculo = Estado(7, "REP01");
            var reporte = new ReporteEntidad("BP__X", EjeJson,
                [new CuentaReporte("SOLVENCIA", null, [11, 12, 13]), new CuentaReporte("@1", "ACTIVO", [9, 9, 9])]);
            var json = new FuenteFalsa { Reportes = new Dictionary<string, ReporteEntidad> { ["BP__X"] = reporte } };
            var fuente = Crear(json, repo, precalculo: ConPrecalculo());

            var todos = await fuente.ObtenerReportesAsync(default);
            var uno = todos["BP__X"];

            Assert.Equal(0, repo.LlamadasValoresMasivos);
            Assert.Equal(600.0, uno.Valor(uno.BuscarCuenta("@1")!, "2024-02"));
            Assert.Equal(12.0, uno.Valor(uno.BuscarCuenta("SOLVENCIA")!, "2024-01"));
        }

        [Fact(DisplayName = "Precálculo: al adoptar la carga se precargan los sectores; la primera petición no va a la BD")]
        public async Task PrecalculoPrecargaSectores()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("SFN01", "SECTOR", "Sistema") with { FilasBd = 1, FilasJson = 0 }] };
            repo.Calculados["SFN01"] = new CuadroCalculadoBd([FilaCat(1, "@1", "ACTIVO", "SUMA")],
                Series(("1", "2024-01", 1), ("1", "2024-02", 2), ("1", "2024-03", 3)));
            repo.Precalculados["SFN01"] = [new SeriePrecalculadaBd(1, "", 1, "2024-01", [5, 6, 7])];
            repo.EstadoCalculo = Estado(7, "SFN01");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo());

            await fuente.ObtenerInfoAsync(default);                          // arma el contexto y adopta la carga
            await fuente.PrecargaEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
            var lecturas = repo.LlamadasPrecalculo;
            var fila = (await fuente.ObtenerFilasAsync(new ConsultaFilas(TipoCuadro.Sistema, "SFN01", Nacional, null, null), default)).Single();

            Assert.Equal(1, lecturas);
            Assert.Equal([5.0, 6.0, 7.0], fila.Valores);
            Assert.Equal(lecturas, repo.LlamadasPrecalculo);                // ya estaba en memoria
            Assert.Equal(0, repo.LlamadasCuadro);
        }

        [Fact(DisplayName = "Precálculo: si cambia la carga para la misma firma (fórmula editada) se rearma el contexto")]
        public async Task PrecalculoCambioDeCarga()
        {
            var repo = RepoPrecalculo("EFI01");
            repo.EstadoCalculo = Estado(7, "EFI01");
            var reloj = new RelojFalso();
            var fuente = Crear(new FuenteFalsa(), repo, reloj, ConPrecalculo());
            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);
            var v1 = await fuente.ObtenerVersionDatosAsync(default);

            repo.EstadoCalculo = Estado(9, "EFI01");
            reloj.Avanzar(TimeSpan.FromMinutes(11));
            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);      // revisión: ve la carga 9 → contexto obsoleto
            await fuente.RevisionEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);      // obsoleto: se rearma en segundo plano
            await fuente.RevisionEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);

            Assert.True(await fuente.ObtenerVersionDatosAsync(default) > v1);
            Assert.Equal(9, repo.UltimaCargaLeida);
        }

        [Fact(DisplayName = "Precálculo: al pedir una vista de un cuadro con varias se leen todas de una vez; las demás quedan en memoria")]
        public async Task PrecalculoVistasDeUnaVez()
        {
            var repo = new RepositorioFalso { Cuadros = [CuadroCat("EFI06") with { FilasBd = 2, FilasJson = 0 }] };
            repo.Calculados["EFI06"] = new CuadroCalculadoBd(
                [FilaCat(1, "@1", "ACTIVO", "SUMA", idSub: "Saldo"), FilaCat(2, "@1", "ACTIVO", "SUMA", idSub: "Vertical")],
                Series(("1", "2024-01", 1), ("2", "2024-01", 2)));
            repo.Precalculados["EFI06"] =
            [
                new SeriePrecalculadaBd(260, "Saldo", 1, "2024-01", [5, 6, 7]),
                new SeriePrecalculadaBd(260, "Vertical", 2, "2024-01", [50, 60, 70])
            ];
            repo.EstadoCalculo = Estado(7, "EFI06");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo());
            ConsultaFilas Vista(string id) => new(TipoCuadro.Entidad, "EFI06", null, "BP__X", id);

            var saldo = (await fuente.ObtenerFilasAsync(Vista("Saldo"), default)).Single();
            var lecturas = repo.LlamadasPrecalculo;
            var vertical = (await fuente.ObtenerFilasAsync(Vista("Vertical"), default)).Single();

            Assert.Equal([5.0, 6.0, 7.0], saldo.Valores);
            Assert.Equal([50.0, 60.0, 70.0], vertical.Valores);
            Assert.Equal(1, lecturas);
            Assert.Equal(1, repo.LlamadasPrecalculo);                       // la segunda vista ya estaba en memoria
            Assert.Equal(0, repo.LlamadasCuadro);
        }

        [Fact(DisplayName = "Cuadro mixto: el JSON y la BD se leen a la vez; un error del JSON llega igual que antes")]
        public async Task MixtoErrorDelJson()
        {
            var repo = RepoPrecalculo("EFI11");
            repo.Cuadros[0] = repo.Cuadros[0] with { FilasJson = 1 };
            repo.EstadoCalculo = Estado(7, "EFI11");
            var json = new FuenteFalsa { ErrorFilas = new KeyNotFoundException("entidad inexistente (prueba)") };
            var fuente = Crear(json, repo, precalculo: ConPrecalculo());

            var error = await Assert.ThrowsAsync<KeyNotFoundException>(() => fuente.ObtenerFilasAsync(Consulta("EFI11"), default));

            Assert.Equal("entidad inexistente (prueba)", error.Message);
            Assert.False(fuente.SqlNoDisponible);
        }

        [Fact(DisplayName = "Precálculo: el primer cuadro de una entidad trae todos sus cuadros en una lectura; los siguientes no van a la BD")]
        public async Task PrecalculoEntidadDeUnaVez()
        {
            var repo = RepoPrecalculo("EFI01", "EFI02", "REP01");
            repo.EstadoCalculo = Estado(7, "EFI01", "EFI02", "REP01");
            var fuente = Crear(new FuenteFalsa(), repo, precalculo: ConPrecalculo());

            var efi01 = (await fuente.ObtenerFilasAsync(Consulta("EFI01"), default)).Single();
            var efi02 = (await fuente.ObtenerFilasAsync(Consulta("EFI02"), default)).Single();

            Assert.Equal([5.0, 6.0, 7.0], efi01.Valores);
            Assert.Equal([5.0, 6.0, 7.0], efi02.Valores);
            Assert.Equal(1, repo.LlamadasPrecalculo);                       // una lectura para los dos cuadros
            Assert.Equal(["EFI01", "EFI02"], repo.UltimosCuadrosPaquete);   // REP01 sale de la carga masiva de reportes
            Assert.Equal(7, repo.UltimaCargaLeida);
            Assert.Equal(0, repo.LlamadasCuadro);
        }

        [Fact(DisplayName = "Precálculo: un cuadro sin JSON de una entidad con cuadros mixtos manda a cargar su archivo JSON, una vez")]
        public async Task PrecalculoPrecargaJson()
        {
            var repo = RepoPrecalculo("EFI01", "EFI02", "EFI03");
            repo.Cuadros[2] = repo.Cuadros[2] with { FilasJson = 1 };
            repo.EstadoCalculo = Estado(7, "EFI01", "EFI02", "EFI03");
            var json = new FuenteFalsa { Cuadros = [new CuadroFuente { Id = "EFI03", Tipo = TipoCuadro.Entidad }] };
            var fuente = Crear(json, repo, precalculo: ConPrecalculo());

            await fuente.ObtenerFilasAsync(Consulta("EFI01"), default);
            await fuente.PrecargaJsonEnCurso.WaitAsync(TimeSpan.FromSeconds(5));
            var trasEfi01 = json.LlamadasFilas;
            await fuente.ObtenerFilasAsync(Consulta("EFI02"), default);      // misma entidad: no se vuelve a mandar
            await fuente.PrecargaJsonEnCurso.WaitAsync(TimeSpan.FromSeconds(5));

            Assert.Equal(1, trasEfi01);
            Assert.Equal(new ConsultaFilas(TipoCuadro.Entidad, "EFI03", null, "BP__X", null), json.UltimaConsulta);
            Assert.Equal(1, json.LlamadasFilas);
        }

        [Fact(DisplayName = "Precálculo: series guardadas (null = sin valor, cero como 0, comprimidas) y su eje común")]
        public void PrecalculoSeries()
        {
            Assert.Equal([1.5, double.NaN, -200.0],
                SeriePrecalculadaBd.LeerSerie("[1.5000000000000000e+000,null,-2.0000000000000000e+002]"));
            Assert.Empty(SeriePrecalculadaBd.LeerSerie("[]"));

            // Formato de dbo.EmpaquetarSeries: COMPRESS (gzip) del texto, con el cero como "0" (y "-0").
            const string texto = "[0,1.1881188118811881e+001,null,-0,0.0000000000000000e+000,3.3333333333333329e+001]";
            using var gzip = new MemoryStream();
            using (var z = new System.IO.Compression.GZipStream(gzip, System.IO.Compression.CompressionLevel.Optimal, leaveOpen: true))
                z.Write(System.Text.Encoding.ASCII.GetBytes(texto));
            var leida = SeriePrecalculadaBd.LeerSerieComprimida(gzip.ToArray());

            Assert.Equal([0.0, 11.881188118811881, double.NaN, 0.0, 0.0, 33.333333333333329], leida);
            Assert.Equal(SeriePrecalculadaBd.LeerSerie(texto), leida);
            Assert.True(double.IsNegative(leida[3]));                       // el signo del cero se conserva
            Assert.False(double.IsNegative(leida[0]));

            // Una serie que se comprime mucho (muchos ceros) supera el búfer inicial.
            var ceros = "[" + string.Join(',', Enumerable.Repeat("0", 5000)) + "]";
            using var gzip2 = new MemoryStream();
            using (var z = new System.IO.Compression.GZipStream(gzip2, System.IO.Compression.CompressionLevel.Optimal, leaveOpen: true))
                z.Write(System.Text.Encoding.ASCII.GetBytes(ceros));
            Assert.Equal(Enumerable.Repeat(0.0, 5000), SeriePrecalculadaBd.LeerSerieComprimida(gzip2.ToArray()));

            var s = SeriesBd.DesdePrecalculo([new SeriePrecalculadaBd(1, "", 10, "2024-02", [1, 2]), new SeriePrecalculadaBd(1, "", 11, "2024-01", [7])]);

            Assert.Equal(["2024-01", "2024-02", "2024-03"], s.Periodos);
            Assert.True(s.TryObtener("10", out var a));
            Assert.Equal([double.NaN, 1.0, 2.0], a);
            Assert.True(s.TryObtener("11", out var b));
            Assert.Equal([7.0, double.NaN, double.NaN], b);
        }

        [Fact(DisplayName = "Precálculo: los sectores de db/fase4 son los de FiltrosSistema (texto, tipos y segmentos)")]
        public void PrecalculoSectoresIgualesAlBackend()
        {
            var dir = new DirectoryInfo(Path.GetDirectoryName(RutaDeEsteArchivo())!);
            while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "db", "fase4", "01_precalculo_tablas.sql")))
                dir = dir.Parent;
            Assert.NotNull(dir);
            var sql = File.ReadAllText(Path.Combine(dir!.FullName, "db", "fase4", "01_precalculo_tablas.sql"));

            var sectores = System.Text.RegularExpressions.Regex.Matches(sql, @"\(\s*\d+,\s*N'([^']+)',\s*'([^']+)',\s*(?:NULL|'([^']*)')\s*\)")
                .ToDictionary(m => m.Groups[1].Value, m => (Tipos: m.Groups[2].Value, Segmentos: m.Groups[3].Success ? m.Groups[3].Value : null));

            Assert.Equal(FiltrosSistema.Sectores.Order(), sectores.Keys.Order());
            foreach (var filtro in FiltrosSistema.Sectores)
            {
                Assert.True(FiltrosSistema.TryObtener(filtro, out var regla));
                Assert.Equal(string.Join(',', regla.TiposEntidad), sectores[filtro].Tipos);
                Assert.Equal(regla.Segmentos is null ? null : string.Join(',', regla.Segmentos), sectores[filtro].Segmentos);
            }
        }

        private static string RutaDeEsteArchivo([System.Runtime.CompilerServices.CallerFilePath] string ruta = "") => ruta;

        // ---------------------------------------------------------------------------------
        // Dobles
        // ---------------------------------------------------------------------------------

        private static FuenteDatosHibrida Crear(FuenteFalsa json, RepositorioFalso repo, TimeProvider? reloj = null, PrecalculoSettings? precalculo = null) => new(
            json,
            repo,
            new MapaEntidades([new EntradaMapaEntidad("BP__X", 260, "R260", "BP. X")]),
            new DatosSettings { Sql = new SqlSettings { Habilitado = true, Precalculo = precalculo ?? new PrecalculoSettings() } },
            NullLogger<FuenteDatosHibrida>.Instance,
            reloj ?? new RelojFalso());

        private static FilaDatos Fila(string cuadro, double[] valores, string? cuc = null, string? codigoBase = null, string? id = null, string? filtro = null) => new()
        {
            Cuadro = cuadro,
            Cuc = cuc,
            CodigoBase = codigoBase,
            Id = id,
            Filtro = filtro,
            Periodos = EjeJson,
            Valores = valores
        };

        private static SeriesBd Series(params (string Codigo, string Periodo, double Valor)[] filas) => SeriesBd.Construir(filas);

        private sealed class RelojFalso : TimeProvider
        {
            private DateTimeOffset _ahora = new(2026, 10, 1, 12, 0, 0, TimeSpan.Zero);
            public override DateTimeOffset GetUtcNow() => _ahora;
            public void Avanzar(TimeSpan t) => _ahora += t;
        }

        private sealed class RepositorioFalso : IBcoCoopRepositorio
        {
            public bool Falla { get; set; }
            public VentanaBd Ventana { get; set; } = new("2024-01", "2024-03", 3, 3, 100, "f1");
            public SeriesBd SaldosEntidad { get; set; } = Series(
                ("1", "2024-01", 1e6), ("1", "2024-02", 2e6), ("1", "2024-03", 3e6),
                ("6", "2024-01", 8e6));
            public int LlamadasVentana { get; private set; }
            public int LlamadasSaldosEntidad { get; private set; }
            public int LlamadasSaldosEntidades { get; private set; }
            public string[]? UltimosTipos { get; private set; }
            public int[]? UltimosSegmentos { get; private set; }

            /// <summary>Si se asigna, la consulta de la ventana espera a que se complete (BD lenta).</summary>
            public TaskCompletionSource? Bloqueo { get; set; }
            public TaskCompletionSource EntradaVentana { get; set; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

            public async Task<VentanaBd> ObtenerVentanaAsync(CancellationToken ct)
            {
                LlamadasVentana++;
                EntradaVentana.TrySetResult();
                if (Bloqueo is not null)
                    await Bloqueo.Task;
                return Falla ? throw new InvalidOperationException("sin conexión (prueba)") : Ventana;
            }

            public Task<IReadOnlyList<IfiBd>> ListarIfiAsync(CancellationToken ct) =>
                Task.FromResult<IReadOnlyList<IfiBd>>([new IfiBd(260, "R260", "BP. X", "BP", 1)]);

            public Task<SeriesBd> ObtenerSaldosEntidadAsync(int ifiId, IEnumerable<string>? cuentas, CancellationToken ct)
            {
                LlamadasSaldosEntidad++;
                return Task.FromResult(SaldosEntidad);
            }

            public Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerSaldosEntidadesAsync(IEnumerable<int> ifiIds, IEnumerable<string>? cuentas, CancellationToken ct)
            {
                LlamadasSaldosEntidades++;
                return Task.FromResult<IReadOnlyDictionary<int, SeriesBd>>(ifiIds.ToDictionary(i => i, _ => SaldosEntidad));
            }

            public Task<SeriesBd> ObtenerSaldosAgregadoAsync(IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, IEnumerable<string>? cuentas, CancellationToken ct)
            {
                UltimosTipos = tiposEntidad.ToArray();
                UltimosSegmentos = segmentos?.ToArray();
                return Task.FromResult(Series(("1", "2024-01", 10e6), ("1", "2024-02", 20e6), ("1", "2024-03", 30e6)));
            }

            public Task<SeriesBd> ObtenerIndicadoresEntidadAsync(int ifiId, IEnumerable<string>? codigos, CancellationToken ct) =>
                Task.FromResult(Series(
                    ("SOLVENCIA", "2024-01", 0.135), ("SOLVENCIA", "2024-02", 0.14),
                    ("PTC", "2024-01", 2529159469)));

            // ---- Catálogo (Fase 2). Vacío por defecto: las pruebas de Fase 1 no lo usan. ----

            public List<CuadroBd> Cuadros { get; set; } = [];
            public Dictionary<string, CuadroCalculadoBd> Calculados { get; } = new(StringComparer.OrdinalIgnoreCase);
            public bool CatalogoNoInstalado { get; set; }
            public bool FallaCuadros { get; set; }
            public int LlamadasCuadro { get; private set; }
            public int LlamadasValoresMasivos { get; private set; }
            public string? UltimoIdSub { get; private set; }

            public Task<IReadOnlyList<CuadroBd>> ListarCuadrosAsync(CancellationToken ct) =>
                CatalogoNoInstalado
                    ? throw new DbFalsa("No se encontró el procedimiento almacenado 'api.ListarCuadros'.")
                    : Task.FromResult<IReadOnlyList<CuadroBd>>(Cuadros);

            public int LlamadasPlantilla { get; private set; }
            public string? UltimaVariante { get; private set; }

            public Task<PlantillaBd> ObtenerPlantillaAsync(string cuadro, string? variante, string? idSub, CancellationToken ct)
            {
                LlamadasPlantilla++;
                UltimaVariante = variante;
                return Task.FromResult(new PlantillaBd(Calculados[cuadro].Filas.Where(f => idSub is null || f.IdSub == idSub).ToList()));
            }

            public Task<CuadroCalculadoBd> ObtenerCuadroEntidadAsync(string cuadro, int ifiId, string? idSub, CancellationToken ct) =>
                Cuadro(cuadro, idSub);

            public Task<CuadroCalculadoBd> ObtenerCuadroSectorAsync(string cuadro, IEnumerable<string> tiposEntidad, IEnumerable<int>? segmentos, string? idSub, CancellationToken ct)
            {
                UltimosTipos = tiposEntidad.ToArray();
                UltimosSegmentos = segmentos?.ToArray();
                return Cuadro(cuadro, idSub);
            }

            public Task<IReadOnlyDictionary<int, SeriesBd>> ObtenerValoresCuadroEntidadesAsync(string cuadro, IEnumerable<int> ifiIds, string? idSub, CancellationToken ct)
            {
                LlamadasValoresMasivos++;
                return Task.FromResult<IReadOnlyDictionary<int, SeriesBd>>(ifiIds.ToDictionary(i => i, _ => Calculados[cuadro].Valores));
            }

            private Task<CuadroCalculadoBd> Cuadro(string cuadro, string? idSub)
            {
                LlamadasCuadro++;
                UltimoIdSub = idSub;
                return FallaCuadros ? throw new InvalidOperationException("sin conexión (prueba)") : Task.FromResult(Calculados[cuadro]);
            }

            // ---- Precálculo (fase 4). EstadoCalculo null = los SP no están instalados. ----

            public EstadoCalculoBd? EstadoCalculo { get; set; }
            public EstadoCalculoBd? EstadoTrasCalcular { get; set; }
            public TaskCompletionSource? BloqueoCalculo { get; set; }
            public Dictionary<string, List<SeriePrecalculadaBd>> Precalculados { get; } = new(StringComparer.OrdinalIgnoreCase);
            public int LlamadasEstado { get; private set; }
            public int LlamadasCalcular { get; private set; }
            public int LlamadasPrecalculo { get; private set; }
            public int? UltimaCargaLeida { get; private set; }
            public int[]? UltimasEntidadesCalculadas { get; private set; }

            public Task<EstadoCalculoBd> ObtenerEstadoCalculoAsync(string firmaB11, CancellationToken ct)
            {
                LlamadasEstado++;
                return EstadoCalculo is null
                    ? throw new DbFalsa("No se encontró el procedimiento almacenado 'api.ObtenerEstadoCalculo'.")
                    : Task.FromResult(EstadoCalculo);
            }

            public async Task<ResultadoCalculoBd> CalcularCuadrosAsync(IEnumerable<int> ifiIds, int lote, CancellationToken ct)
            {
                LlamadasCalcular++;
                UltimasEntidadesCalculadas = ifiIds.ToArray();
                if (BloqueoCalculo is not null)
                    await BloqueoCalculo.Task;
                if (EstadoTrasCalcular is not null)
                    EstadoCalculo = EstadoTrasCalcular;
                return new ResultadoCalculoBd(EstadoCalculo?.CargaLista, "LISTA", null);
            }

            public Task<IReadOnlyList<SeriePrecalculadaBd>> ObtenerValoresPrecalculadosAsync(int cargaId, string cuadro, IEnumerable<int>? unidades,
                string? idSub, CancellationToken ct)
            {
                LlamadasPrecalculo++;
                UltimaCargaLeida = cargaId;
                var u = unidades?.ToHashSet();
                return Task.FromResult<IReadOnlyList<SeriePrecalculadaBd>>(Precalculados.GetValueOrDefault(cuadro, [])
                    .Where(s => (u is null || u.Contains(s.Unidad)) && (idSub is null || s.IdSub == idSub)).ToList());
            }

            /// <summary>Lecturas de toda una entidad (también cuentan en <see cref="LlamadasPrecalculo"/>).</summary>
            public int LlamadasPaquete { get; private set; }
            public IReadOnlyList<string>? UltimosCuadrosPaquete { get; private set; }

            public Task<IReadOnlyDictionary<string, IReadOnlyList<SerieGuardadaBd>>> ObtenerSeriesGuardadasAsync(int cargaId,
                IReadOnlyList<string> cuadros, int unidad, CancellationToken ct)
            {
                LlamadasPrecalculo++;
                LlamadasPaquete++;
                UltimaCargaLeida = cargaId;
                UltimosCuadrosPaquete = cuadros;
                // Como llegan de la BD en su primera versión (texto); la forma comprimida la cubre PrecalculoSeries.
                static byte[] Texto(double[] v) => System.Text.Encoding.UTF8.GetBytes(
                    "[" + string.Join(',', v.Select(x => double.IsNaN(x) ? "null" : x.ToString("R", System.Globalization.CultureInfo.InvariantCulture))) + "]");
                IReadOnlyDictionary<string, IReadOnlyList<SerieGuardadaBd>> salida = cuadros.ToDictionary(c => c,
                    c => (IReadOnlyList<SerieGuardadaBd>)Precalculados.GetValueOrDefault(c, []).Where(s => s.Unidad == unidad)
                        .Select(s => new SerieGuardadaBd(s.Unidad, s.IdSub, s.FilaId, s.Desde, Texto(s.Valores), false)).ToList(),
                    StringComparer.OrdinalIgnoreCase);
                return Task.FromResult(salida);
            }
        }

        private sealed class DbFalsa : System.Data.Common.DbException
        {
            public DbFalsa(string mensaje) : base(mensaje) { }
        }

        private sealed class FuenteFalsa : IFuenteDatos
        {
            public List<FilaDatos> Filas { get; init; } = [];
            public List<CuadroFuente> Cuadros { get; init; } = [];
            public Dictionary<string, ReporteEntidad> Reportes { get; init; } = new(StringComparer.Ordinal);

            public EstadoFuente Estado => EstadoFuente.Lista;
            public string? DetalleEstado => null;
            public Task<DateTime> ObtenerVersionDatosAsync(CancellationToken ct) => Task.FromResult(new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc));
            public Task<IReadOnlyList<EntidadCatalogo>> ObtenerEntidadesAsync(CancellationToken ct) =>
                Task.FromResult<IReadOnlyList<EntidadCatalogo>>([new EntidadCatalogo { Id = "BP__X", Nombre = "BP. X" }]);
            public Task<IReadOnlyList<CuadroFuente>> ObtenerCuadrosAsync(CancellationToken ct) => Task.FromResult<IReadOnlyList<CuadroFuente>>(Cuadros);
            public int LlamadasFilas { get; private set; }

            /// <summary>Si se asigna, la lectura de filas falla con este error (entidad inexistente, etc.).</summary>
            public Exception? ErrorFilas { get; set; }

            public ConsultaFilas? UltimaConsulta { get; private set; }

            public Task<IReadOnlyList<FilaDatos>> ObtenerFilasAsync(ConsultaFilas consulta, CancellationToken ct)
            {
                LlamadasFilas++;
                UltimaConsulta = consulta;
                return ErrorFilas is not null
                    ? Task.FromException<IReadOnlyList<FilaDatos>>(ErrorFilas)
                    : Task.FromResult<IReadOnlyList<FilaDatos>>(Filas);
            }
            public Task<IReadOnlyList<FilaDatos>> ObtenerFilasSistemaAsync(string filtro, CancellationToken ct) => Task.FromResult<IReadOnlyList<FilaDatos>>(Filas);
            public Task<IReadOnlyList<string>> ObtenerNotasAsync(string cuadro, CancellationToken ct) => Task.FromResult<IReadOnlyList<string>>([]);
            public Task<ReporteEntidad?> ObtenerReporteAsync(string entidadId, CancellationToken ct) => Task.FromResult(Reportes.GetValueOrDefault(entidadId));
            public Task<IReadOnlyDictionary<string, ReporteEntidad>> ObtenerReportesAsync(CancellationToken ct) => Task.FromResult<IReadOnlyDictionary<string, ReporteEntidad>>(Reportes);
            public Task<InfoFuentes> ObtenerInfoAsync(CancellationToken ct) => Task.FromResult(new InfoFuentes());
        }
    }
}
