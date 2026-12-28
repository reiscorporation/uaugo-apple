// ============================================================================
// Car3DView.kt — A mesma cena 3D do celular na tela do carro (Android Auto)
//
// O que faz: Abre a página assets/sim3d/index.html numa WebView por cima do
//   mapa do carro, com o mesmo painel (velocidade, placa piscando, manobra),
//   as placas de saída e as rodovias reais. O celular manda os comandos da
//   cena pelo canal do carro (CarState.sim3d); a página nova recebe o último
//   de cada tipo ao abrir. Só existe enquanto aparece: em celular simples a
//   memória não comporta tudo ao mesmo tempo (CarMapView cria e libera).
// Quem usa: CarMapView (mostra/esconde conforme CarState.mode3d).
// Onde mexer: o desenho é o da página; aqui só a ponte e o espaço do painel.
// ============================================================================

package helpaitech.comboio

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.WebView

@SuppressLint("SetJavaScriptEnabled")
class Car3DView(context: Context) {
    val view = WebView(context)
    private var ready = false

    /** Pedido de voltar ao mapa (toque no minimapa). */
    var onMap: (() -> Unit)? = null

    /** Cena pronta para aparecer (até lá o mapa continua visível). */
    var onShown: (() -> Unit)? = null

    /** A cena caiu: quem criou precisa liberar e voltar ao mapa. */
    var onGone: (() -> Unit)? = null

    /** Noite pelo carro, não pelo celular (exigência da Play, 11/11). */
    var dark = false
        set(v) {
            field = v
            if (ready) view.evaluateJavascript("sim3d.setDark($v)", null)
        }

    /** Toque na tela do carro repassado à página (o minimapa ouve toques). */
    fun tap(x: Float, y: Float) {
        val t = android.os.SystemClock.uptimeMillis()
        val down = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0)
        view.dispatchTouchEvent(down)
        down.recycle()
        view.postDelayed({
            val t2 = android.os.SystemClock.uptimeMillis()
            val up = android.view.MotionEvent.obtain(t, t2, android.view.MotionEvent.ACTION_UP, x, y, 0)
            view.dispatchTouchEvent(up)
            up.recycle()
        }, 60)
    }
    private val density = context.resources.displayMetrics.density

    /** Área livre (fora dos botões do Android Auto). */
    var area: Rect? = null
        set(v) {
            field = v
            sendLayout()
        }

    init {
        view.setBackgroundColor(Color.rgb(5, 8, 15))
        view.settings.javaScriptEnabled = true
        view.settings.allowFileAccess = true
        // 28/12: a página 3D caiu (falta de memória de vídeo): volta ao mapa.
        // Sem isto o Android fecha o app inteiro.
        view.webViewClient = object : android.webkit.WebViewClient() {
            override fun onRenderProcessGone(v: WebView, d: android.webkit.RenderProcessGoneDetail): Boolean {
                android.util.Log.w("UauGoCar", "Cena 3D caiu (crash=${d.didCrash()}): volta ao mapa")
                view.post { onGone?.invoke() }
                return true
            }
        }
        view.addJavascriptInterface(object {
            @JavascriptInterface
            fun postMessage(m: String) {
                if (m == "ready") view.post { onReady() }
                // Toque no minimapa: volta ao mapa (11/11).
                if (m == "map") view.post { onMap?.invoke() }
            }
        }, "Sim3D")
        // O dia/noite do celular não vale aqui: quem manda é o carro.
        CarState.sim3dSink = { js -> if (ready && !js.startsWith("sim3d.setDark")) view.evaluateJavascript(js, null) }
        // #car: resolução e quadros menores (o celular já projeta a tela do carro).
        view.loadUrl("file:///android_asset/flutter_assets/assets/sim3d/index.html#car")
    }

    private fun onReady() {
        ready = true
        // Rota antes das vias: a página posiciona as vias sobre a rota.
        view.evaluateJavascript("sim3d.setDark($dark)", null)
        for (k in listOf("sim3d.setLang", "sim3d.setRoute", "sim3d.setStreets", "sim3d.setRoads", "sim3d.setAlerts", "sim3d.update", "sim3d.hud")) {
            CarState.sim3dLast[k]?.let { view.evaluateJavascript(it, null) }
        }
        sendLayout()
        view.evaluateJavascript("sim3d.setActive(true)", null)
        // Um instante para o primeiro quadro antes de cobrir o mapa.
        view.postDelayed({ onShown?.invoke() }, 300)
    }

    private var speedR: Rect? = null
    private var buttonsR: Rect? = null

    /** Velocímetro e linha de botões do UauGo (px da tela); refaz o painel
     *  só quando mudam. */
    fun setControls(speed: Rect?, buttons: Rect?) {
        if (speed == speedR && buttons == buttonsR) return
        speedR = speed?.let { Rect(it) }
        buttonsR = buttons?.let { Rect(it) }
        sendLayout()
    }

    /** Painel entre as bordas da área livre (em px da página). */
    private fun sendLayout() {
        val r = area ?: return
        if (!ready || view.width == 0) return
        val d = density
        val left = (r.left / d).toInt() + 8
        val right = ((view.width - r.right) / d).toInt() + 8
        // + a linha de botões do UauGo (56 + margens), que fica embaixo:
        // o painel de chegada/manobra da página passava por baixo dela
        // (17/11, foto no carro).
        val bottom = ((view.height - r.bottom) / d).toInt() + 8 + CAR_BTN + 12
        // topo livre (abaixo do cartão de manobra do Android Auto): minimapa
        // 12/11: minimapa no alto da tela (antes abaixo da linha de botões do
        // Android Auto, que ficam só no canto direito).
        // 23/11: a Chegada (faixa branca do UauGo) fica no topo: o minimapa
        // desce para baixo dela, como no celular.
        val top = 64
        // 17/11: Chegada no canto de baixo, entre o velocímetro e os botões;
        // a manobra esticada na largura dos botões, logo acima deles.
        val s = speedR
        val b = buttonsR
        val extra = if (s != null && b != null && b.left > s.right) {
            val sr = (s.right / d).toInt()
            val bl = (b.left / d).toInt()
            val bw = (b.width() / d).toInt()
            val bb = ((view.height - b.bottom) / d).toInt()
            val bt = ((view.height - b.top) / d).toInt()
            ",car:{sr:$sr,bl:$bl,bw:$bw,bb:$bb,bt:$bt}"
        } else ""
        // 23/11: sem o painel da página (Chegada/manobra), como no celular: a
        // Chegada fica no topo e os passos no painel da direita.
        @Suppress("UNUSED_VARIABLE") val unused = extra
        // 01/12: manobra e chegada são os cartões do Android Auto (coluna da
        // esquerda): o minimapa vai para o alto da área livre, ao lado deles.
        // Canto de cima à direita da área livre (desce/encosta quando os
        // botões do Android Auto aparecem); a esquerda é dos cartões.
        // 02/12: posição fixa fora da barra de cima e da coluna do Android
        // Auto mesmo quando elas aparecem (a página só aplicava o 1º layout
        // e o minimapa ficava por baixo do SOS/sair).
        val bar = (88 * d).toInt()
        val mr = (maxOf(view.width - r.right, bar) / d).toInt() + 10
        val mt = (maxOf(r.top, bar) / d).toInt() + 10
        view.evaluateJavascript("sim3d.layout({l:$left,r:$right,b:$bottom,t:$top,mr:$mr,mt:$mt})", null)
    }

    /** Solta da tela na hora; a página só é destruída depois que a tela já
     *  desenhou sem ela (destruir ainda presa estragava as imagens guardadas
     *  na memória de vídeo: o veículo virava pontos embaralhados, 28/12). */
    fun destroy() {
        CarState.sim3dSink = null
        ready = false
        onShown = null; onMap = null; onGone = null
        runCatching { view.onPause() }
        runCatching { (view.parent as? android.view.ViewGroup)?.removeView(view) }
        android.os.Handler(android.os.Looper.getMainLooper())
            .postDelayed({ runCatching { view.destroy() } }, 250)
    }
}
