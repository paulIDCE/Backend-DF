namespace BackendDF.Configuration
{
    /// <summary>Bindea la sección "Datos" de appsettings.json (fuente JSON, contrato §3).</summary>
    public class DatosSettings
    {
        /// <summary>Carpeta con los JSON. Absoluta o relativa a la raíz del proyecto (ContentRoot).</summary>
        public string RutaBase { get; set; } = "Database";

        /// <summary>Máximo de archivos por entidad (entidades/ y balances/) retenidos en memoria (LRU).</summary>
        public int MaxEntidadesEnCache { get; set; } = 40;

        /// <summary>
        /// Cuadros calculados en la BD retenidos en memoria (LRU), uno por cuadro, entidad o sector y vista.
        /// Una entidad usa ≈ 17 (los cuadros del catálogo y las 3 vistas de EFI06) y los 10 sectores ≈ 150,
        /// así que 1 500 cubren las mismas 40 entidades que la caché JSON más todos los sectores. Con un valor
        /// menor, recorrer muchas entidades vacía la caché y cada vuelta vuelve a calcular.
        /// </summary>
        public int MaxCuadrosEnCache { get; set; } = 1500;

        /// <summary>Fuente SQL (idce_bco_coop) para la implementación híbrida. Ver <c>docs/informe-sav-a-sql.md</c> §8.</summary>
        public SqlSettings Sql { get; set; } = new();
    }

    /// <summary>
    /// Sección "Datos:Sql". Las listas vacías usan los valores por defecto de
    /// <see cref="Data.FuenteSql.ReglasCuadro"/>.
    /// </summary>
    public class SqlSettings
    {
        /// <summary>false: la API funciona solo con los JSON, igual que antes de la Fase 1.</summary>
        public bool Habilitado { get; set; }

        /// <summary>Nombre de la cadena en "ConnectionStrings".</summary>
        public string ConnectionStringName { get; set; } = "DefaultConnection";

        /// <summary>Timeout de cada procedimiento (la carga masiva de reportes es la más pesada).</summary>
        public int TimeoutSegundos { get; set; } = 60;

        /// <summary>Cada cuánto se consulta <c>api.ObtenerVentana</c> para detectar una recarga del ETL.</summary>
        public int MinutosRevisionVentana { get; set; } = 10;

        /// <summary>Tras un fallo de SQL se sirve solo JSON durante este tiempo antes de reintentar.</summary>
        public int SegundosCircuitoAbierto { get; set; } = 60;

        /// <summary>Mapa slug del backend → IFIID/RUC. Relativo a la raíz del proyecto (ContentRoot).</summary>
        public string RutaMapaEntidades { get; set; } = "Data/FuenteSql/mapa-entidades.json";

        // Las tres listas siguientes solo aplican a los cuadros que NO están en el catálogo de la BD
        // (Fase 2, db/fase2), o si el catálogo no está instalado. Vacías = valores por defecto de
        // ReglasCuadro. Para los cuadros del catálogo manda dbo.Cuadro / dbo.CuadroFila.

        /// <summary>Cuadros cuyas filas de cuenta (y los indicadores de EFI05) se leen de SQL.</summary>
        public string[] CuadrosSql { get; set; } = [];

        /// <summary>Cuadros que conservan las fechas del JSON (no salen del .sav). Los macro siempre.</summary>
        public string[] CuadrosFechasJson { get; set; } = [];

        /// <summary>Grupos de cuenta que no existen en la BD (convención C2): sus filas se ocultan.</summary>
        public string[] GruposOmitidos { get; set; } = [];

        /// <summary>Lectura de los cuadros precalculados (<c>db/fase4</c>). Ver <see cref="PrecalculoSettings"/>.</summary>
        public PrecalculoSettings Precalculo { get; set; } = new();
    }

    /// <summary>
    /// Sección "Datos:Sql:Precalculo" (<c>db/fase4</c>): "calcular al cargar, leer al servir". Después de
    /// cada carga de datos los cuadros del catálogo se calculan una vez y se guardan en
    /// <c>dbo.CuadroValor</c>; las peticiones solo leen. Mientras no hay precálculo vigente se calcula en
    /// vivo, como antes.
    /// </summary>
    public class PrecalculoSettings
    {
        /// <summary>false: siempre se calcula en vivo (comportamiento anterior a la fase 4).</summary>
        public bool Habilitado { get; set; }

        /// <summary>
        /// true: la API lanza <c>api.CalcularCuadros</c> al ver una carga nueva (o una fórmula cambiada) sin
        /// precálculo. false: solo lee lo que se calculó a mano.
        /// </summary>
        public bool Calcular { get; set; } = true;

        /// <summary>Entidades por llamada al SP de valores durante el cálculo.</summary>
        public int LoteEntidades { get; set; } = 40;

        /// <summary>Tras un cálculo fallido para una firma, no se reintenta antes de este plazo.</summary>
        public int HorasEsperaTrasError { get; set; } = 6;

        /// <summary>Mínimo entre dos disparos del cálculo desde esta instancia (evita repetirlo si algo queda sin calcular).</summary>
        public int MinutosEntreCalculos { get; set; } = 60;
    }
}
