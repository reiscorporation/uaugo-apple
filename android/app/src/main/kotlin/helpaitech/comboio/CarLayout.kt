package helpaitech.comboio

import android.content.Context
import org.json.JSONObject

/**
 * Câmera e margens do mapa do carro decididas no SERVIDOR (15/12, pedido do
 * Ricardo): mapa/config.json, chaves "carro" e "carro_android". O app (Dart)
 * lê o config ao abrir e manda para cá; fica guardado no aparelho, então o
 * carro aberto sem o app já usa o último valor. Sem valor: o padrão abaixo
 * (o de sempre). Cada número passa por limites: um erro no servidor não
 * estraga o mapa de ninguém.
 */
object CarLayout {
    /** Inclinação do mapa seguindo a rota (graus; 0 = visto de cima). */
    @Volatile var tilt = 60f
    /** Inclinação do ícone do veículo (graus; 0 = em pé). */
    @Volatile var iconTilt = 48f
    /** Zoom (escala do Google) abaixo de 50, de 50 a 90 e acima de 90 km/h. */
    @Volatile var zoomCity = 13.8f
    @Volatile var zoom50 = 13.0f
    @Volatile var zoom90 = 12.2f
    /** Quanto aproxima perto de uma conversão (até 400 m). */
    @Volatile var zoomTurn = 1.2f
    /** Altura do veículo na área livre: 0,5 = meio, 0,9 = quase embaixo. */
    @Volatile var vehicleY = 0.81f
    /** Margens extras (dp) para fugir de botões da multimídia. */
    @Volatile var marginLeft = 0f
    @Volatile var marginRight = 0f
    @Volatile var marginTop = 0f
    @Volatile var marginBottom = 0f
    /** Abaixo deste zoom (escala do Google) os radares somem. */
    @Volatile var poiMinZoom = 13f
    /** Mapa do carro aberto: refaz área livre e câmera (tela principal). */
    @Volatile var onChanged: (() -> Unit)? = null

    private fun JSONObject.f(k: String, def: Float, lo: Float, hi: Float): Float =
        if (has(k)) optDouble(k, def.toDouble()).toFloat().let { if (it.isNaN()) def else it.coerceIn(lo, hi) } else def

    fun apply(json: String?) {
        val o = runCatching { JSONObject(json ?: "{}") }.getOrNull() ?: JSONObject()
        tilt = o.f("inclinacao", 60f, 0f, 70f)
        iconTilt = o.f("inclinacaoIcone", tilt * 0.8f, 0f, 70f)
        zoomCity = o.f("zoomCidade", 13.8f, 10f, 19f)
        zoom50 = o.f("zoom50", 13.0f, 10f, 19f)
        zoom90 = o.f("zoom90", 12.2f, 10f, 19f)
        zoomTurn = o.f("zoomConversao", 1.2f, 0f, 3f)
        vehicleY = o.f("alturaVeiculo", 0.81f, 0.5f, 0.92f)
        marginLeft = o.f("margemEsquerda", 0f, 0f, 250f)
        marginRight = o.f("margemDireita", 0f, 0f, 250f)
        marginTop = o.f("margemCima", 0f, 0f, 200f)
        marginBottom = o.f("margemBaixo", 0f, 0f, 200f)
        poiMinZoom = o.f("zoomMinRadares", 13f, 8f, 18f)
    }

    fun load(ctx: Context) = apply(prefs(ctx).getString("layout", null))

    fun save(ctx: Context, json: String) {
        prefs(ctx).edit().putString("layout", json).apply()
        apply(json)
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("car", Context.MODE_PRIVATE)
}
