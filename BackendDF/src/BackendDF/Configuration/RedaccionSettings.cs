namespace BackendDF.Configuration
{
    /// <summary>
    /// Sección "Redaccion": la IA que redacta las notas del Modo Reportero. Sirve cualquier proveedor con
    /// la API de chat de OpenAI; por defecto, DeepSeek.
    /// </summary>
    public class RedaccionSettings
    {
        /// <summary>
        /// Clave del proveedor. Nunca en appsettings.json: va por user-secrets o por la variable de
        /// entorno <c>Redaccion__ApiKey</c>. Vacía: la redacción responde 503 y el resto de la API funciona.
        /// </summary>
        public string ApiKey { get; set; } = string.Empty;

        public string UrlBase { get; set; } = "https://api.deepseek.com";
        public string Modelo { get; set; } = "deepseek-flash";

        /// <summary>
        /// Razonamiento del modelo (parámetro <c>thinking</c> de DeepSeek, que por defecto lo activa y lo
        /// cobra). null: no se envía, para proveedores que no conocen el parámetro.
        /// </summary>
        public bool? Razonamiento { get; set; }

        public int MaxTokens { get; set; } = 1500;
        public int TimeoutSegundos { get; set; } = 60;

        /// <summary>Tope de gasto: llamadas a la IA por día (UTC) e instancia, contando los reintentos.</summary>
        public int MaxLlamadasPorDia { get; set; } = 200;

        /// <summary>Notas ya redactadas que se guardan en memoria: pedirlas otra vez no cuesta.</summary>
        public int MaxNotasEnCache { get; set; } = 500;
    }
}
