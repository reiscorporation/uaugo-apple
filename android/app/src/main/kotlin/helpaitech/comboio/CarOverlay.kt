// ============================================================================
// CarOverlay.kt — Informações por cima do mapa do carro (igual ao celular)
//
// O que faz: Faixa verde da próxima manobra, linha "Chegada · tempo · km",
//   faixa amarela de aviso (radar, polícia...), velocímetro com a placa do
//   limite e a contagem do radar. Os botões ficam na barra do Android Auto.
// Quem usa: CarMapView.kt.
// ============================================================================

package helpaitech.comboio

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.LayerDrawable
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Botões do UauGo na tela do carro (dp). 26/11 noite: 56 -> 68, SOS 68 ->
 *  84, coluna da direita 52 -> 64 ("todos os botões estão pequenos"). */
const val CAR_BTN = 68
const val CAR_SOS = 84
const val CAR_SIDE = 64

class CarOverlay(private val ctx: Context) {
    private val d = ctx.resources.displayMetrics.density
    private fun dp(v: Int) = (v * d).toInt()
    private fun box(color: Int, r: Int) = GradientDrawable().apply { setColor(color); cornerRadius = dp(r).toFloat() }
    private fun tv(size: Float, color: Int, bold: Boolean = true) = TextView(ctx).apply {
        textSize = size; setTextColor(color); if (bold) setTypeface(typeface, Typeface.BOLD)
        // 28/12 (foto do Ricardo: placa "0", era um "40" sem o 4). Os números
        // ficavam prontos na memória de vídeo e um deles se estragou, como o
        // desenho do carro. Assim cada texto é desenhado pelo processador, por
        // inteiro, a cada mudança.
        setLayerType(View.LAYER_TYPE_SOFTWARE, null)
        texts.add(this)
    }
    private val texts = ArrayList<TextView>()

    /** Desenha de novo os textos à vista (cópia nova na memória de vídeo). */
    fun redrawTexts() { for (t in texts) if (t.isShown) t.invalidate() }

    val root = FrameLayout(ctx)
    private val turnIcon = ImageView(ctx)
    // 23/11: manobra e chegada em branco com letra preta, como no celular.
    private val turnDist = tv(20f, Color.BLACK)
    private val turnText = tv(13f, Color.BLACK).apply {
        maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
    }
    private val turn = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        background = box(Color.WHITE, 14); setPadding(dp(10), dp(5), dp(12), dp(5))
        addView(turnIcon, LinearLayout.LayoutParams(dp(32), dp(32)))
        addView(LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, 0, 0)
            addView(turnDist); addView(turnText)
        })
    }
    private val info = tv(16f, Color.BLACK).apply {
        gravity = Gravity.CENTER_VERTICAL; maxLines = 2
        background = box(Color.WHITE, 14); setPadding(dp(12), dp(5), dp(12), dp(5))
    }
    // Aviso amarelo igual ao do celular (12/11): faixa de lado a lado logo
    // abaixo da manobra, emoji grande à esquerda e texto em negrito.
    // 16/11: menor (letra 13, só a largura do texto), pedido do Ricardo.
    // 08/12: maior de novo (letra 17), pedido do Ricardo.
    private val banner = tv(17f, Color.BLACK).apply {
        background = box(Color.rgb(255, 193, 7), 12); setPadding(dp(14), dp(6), dp(14), dp(6)); maxLines = 3 // 02/12: 2 cortava o pedágio
        gravity = Gravity.CENTER_VERTICAL; elevation = dp(6).toFloat()
    }
    private val speed = tv(36f, Color.WHITE).apply { gravity = Gravity.CENTER }
    /** Fundo do velocímetro: escuro; vermelho acima do limite (24/11). */
    private val hexNormal by lazy { HexDrawable(Color.argb(225, 14, 24, 36), Color.argb(200, 244, 251, 255), dp(2).toFloat()) }
    private val hexOver by lazy { HexDrawable(Color.rgb(211, 47, 47), Color.WHITE, dp(2).toFloat()) }
    private var speedHex: View? = null
    private var hexIsOver = false
    /** Faixa do radar piscando (acima do limite do radar), a cada 0,5 s. */
    private val blinker = android.os.Handler(android.os.Looper.getMainLooper())
    private var blinkRed = false
    private var blinking = false
    private val blinkTick = object : Runnable {
        override fun run() {
            if (!CarState.radarOver) { blinking = false; blinkRed = false; paintBanner(); return }
            blinkRed = !blinkRed
            paintBanner()
            blinker.postDelayed(this, 500)
        }
    }
    private fun paintBanner() {
        banner.background = box(if (blinkRed) Color.rgb(229, 57, 53) else Color.rgb(255, 193, 7), 10)
        banner.setTextColor(if (blinkRed) Color.WHITE else Color.BLACK)
    }
    private val speedArea = FrameLayout(ctx)
    // 26/11 noite: 44 -> 56 dp; "110" passava por cima da borda vermelha.
    private val limit = tv(22f, Color.BLACK, true).apply {
        gravity = Gravity.CENTER; includeFontPadding = false
        background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL; setColor(Color.WHITE); setStroke(dp(5), Color.RED)
        }
    }
    private val alertBtn = tv(36f, Color.BLACK).apply {
        text = "\u26A0\uFE0E"; gravity = Gravity.CENTER
        background = box(Color.rgb(255, 193, 7), 14)
    }
    // SOLO/COMBOIO, igual ao botão do celular (só em grupo).
    private val viewBtn = tv(14f, Color.WHITE).apply {
        gravity = Gravity.CENTER
        background = box(Color.argb(238, 15, 27, 45), 14)
    }
    // Música (♪), como no celular: sempre à mão.
    private val musicBtn = tv(32f, Color.WHITE).apply {
        text = "♪"; gravity = Gravity.CENTER
        background = box(Color.argb(238, 15, 27, 45), 14)
    }
    // Mini player (como no celular): abre ao lado do ♪, sem trocar de tela.
    var musicOpen = false
    private val musicTitle = tv(14f, Color.WHITE).apply {
        maxLines = 2; ellipsize = android.text.TextUtils.TruncateAt.END
        setPadding(dp(12), 0, dp(6), 0); gravity = Gravity.CENTER_VERTICAL
    }
    private fun mBtn(t: String) = tv(27f, Color.WHITE).apply { text = t; gravity = Gravity.CENTER }
    private val mPrev = mBtn("⏮︎")
    private val mPlay = mBtn("▶︎")
    private val mNext = mBtn("⏭︎")
    private val musicBar = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        background = box(Color.argb(238, 15, 27, 45), 14)
        addView(musicTitle, LinearLayout.LayoutParams(dp(170), -1))
        addView(mPrev, LinearLayout.LayoutParams(dp(58), -1))
        addView(mPlay, LinearLayout.LayoutParams(dp(CAR_SIDE), -1))
        addView(mNext, LinearLayout.LayoutParams(dp(58), -1))
        visibility = View.GONE
    }
    // Configurações (⚙), como no celular.
    private val settingsBtn = tv(32f, Color.WHITE).apply {
        text = "⚙︎"; gravity = Gravity.CENTER
        background = box(Color.argb(238, 15, 27, 45), 14)
    }
    private val requestBtn = tv(31f, Color.WHITE).apply {
        text = "\uD83D\uDCE2"; gravity = Gravity.CENTER
        background = box(Color.rgb(245, 124, 0), 14)
    }
    // SOS redondo, vermelho com borda branca, como no celular (23/11).
    private val sosBtn = tv(21f, Color.WHITE).apply {
        text = "SOS"; gravity = Gravity.CENTER
        background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL; setColor(Color.rgb(229, 57, 53)); setStroke(dp(3), Color.WHITE)
        }
    }
    // Próximos passos (23/11): painel branco com 40% da largura à direita,
    // a 1ª manobra em laranja, igual ao celular deitado.
    private val stepsTitle = tv(15f, Color.rgb(33, 33, 33)).apply {
        setPadding(dp(12), dp(10), dp(12), dp(6))
    }
    private val stepRows = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL; setPadding(dp(8), 0, dp(8), dp(8))
    }
    /** 24/11: minimizar o painel (o mapa e os botões vão para a direita). */
    private val stepsMinBtn = tv(26f, Color.rgb(33, 33, 33), true).apply {
        text = "›"; gravity = Gravity.CENTER
    }
    /** Botões do Android Auto na tela: título curto. */
    private var headNarrow = false
    /** Linha do título (Próximos passos + ›). */
    private val stepsHead = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        addView(stepsTitle, LinearLayout.LayoutParams(0, -2, 1f))
        addView(stepsMinBtn, LinearLayout.LayoutParams(dp(48), dp(44)))
    }
    private val stepsPanel = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.WHITE)
        visibility = View.GONE
        addView(stepsHead)
        addView(stepRows)
    }
    /** Minimizado: aba fina branca na direita; tocar restaura o painel. */
    private val stepsTab = tv(22f, Color.rgb(33, 33, 33), true).apply {
        text = "‹\n☰"; gravity = Gravity.CENTER_VERTICAL or Gravity.START
        setBackgroundColor(Color.WHITE); visibility = View.GONE
        setPadding(dp(12), 0, 0, 0)
    }
    /** Painel dos passos aberto (com a lista); minimizado fica só a aba. */
    private var stepsMinNow = false
    private val listOn get() = panelW > 0 && !stepsMinNow
    /** Largura do painel dos passos (px); 0 = sem painel. */
    var panelW = 0
        private set
    private var panelPadR = 0
    /** Coluna de botões da direita (música, ⚙, bússola, visão, pedidos). */
    private var sideColumn: LinearLayout? = null
    private val expMini = CarExpMiniMap(ctx).apply { visibility = View.GONE }
    /** 08/12: minimapa escondido → botãozinho 🗺️ no mesmo canto para mostrar de novo. */
    private val expMiniChip = TextView(ctx).apply {
        text = "🗺️"; textSize = 20f; gravity = Gravity.CENTER; visibility = View.GONE
        background = android.graphics.drawable.GradientDrawable().apply {
            shape = android.graphics.drawable.GradientDrawable.OVAL
            setColor(Color.argb(217, 15, 27, 45)); setStroke(2, Color.argb(150, 255, 255, 255))
        }
    }
    private val groupBar = tv(15f, Color.WHITE).apply {
        setPadding(dp(12), dp(8), dp(12), dp(8)); maxLines = 2
    }
    private val radarBtn = tv(31f, Color.WHITE).apply {
        text = "\uD83D\uDCF7"; gravity = Gravity.CENTER
        background = box(Color.rgb(211, 47, 47), 14)
    }

    /** Bússola sempre à vista, como no celular: a coluna de botões do
     *  Android Auto some sozinha alguns segundos depois de navegar (16/11). */
    private val compassBtn = tv(30f, Color.WHITE).apply {
        text = "🧭"; gravity = Gravity.CENTER
        background = box(Color.argb(238, 15, 27, 45), 14)
    }

    /** No mapa: vai para a estrada em 3D (no 3D, tocar no minimapa volta). */
    private val view3dBtn = tv(23f, Color.WHITE).apply {
        gravity = Gravity.CENTER
    }
    /** Fundos do botão 3D/mapa com o mesmo desenho do celular (26/11): "3D"
     *  com a estradinha laranja embaixo; no 3D, o ícone do mapa. */
    private val bg3d: Drawable by lazy {
        LayerDrawable(arrayOf(box(Color.rgb(15, 27, 45), 14),
            InsetDrawable(Label3dDrawable(), dp(13), dp(16), dp(13), dp(16))))
    }
    private val bgMap: Drawable by lazy {
        val icon = ctx.getDrawable(R.drawable.car_map)!!.mutate().apply { setTint(Color.WHITE) }
        LayerDrawable(arrayOf(box(Color.rgb(15, 27, 45), 14),
            InsetDrawable(icon, dp(17), dp(17), dp(17), dp(17))))
    }

    /** Onde cada botão estava antes da última mudança da área livre. */
    private val snap = HashMap<View, android.graphics.Rect>()
    private var snapAt = 0L

    /** 26/11 noite: o 1º toque com os controles do Android Auto escondidos
     *  faz eles aparecerem; a área livre diminui e os nossos botões andam
     *  para a esquerda ANTES do toque chegar, que caía no vizinho (tocava no
     *  3D e marcava radar). Guarda as posições de antes por 1 s. */
    private fun snapshot() {
        snap.clear()
        fun walk(v: View) {
            if (v.width > 0 && v.visibility == View.VISIBLE) {
                val o = IntArray(2); v.getLocationInWindow(o)
                snap[v] = android.graphics.Rect(o[0], o[1], o[0] + v.width, o[1] + v.height)
            }
            if (v is android.view.ViewGroup) for (i in 0 until v.childCount) walk(v.getChildAt(i))
        }
        walk(root)
        snapAt = android.os.SystemClock.uptimeMillis()
    }

    /** Qual botão do mapa foi tocado (com folga para o dedo). */
    fun hit(x: Float, y: Float): String? {
        val old = android.os.SystemClock.uptimeMillis() - snapAt < 1000
        // 01/12: nada nas posições de antes (o piloto já tocou onde o botão
        // está agora): vale a posição atual. Antes o toque se perdia.
        return hitAt(x, y, old) ?: if (old) hitAt(x, y, false) else null
    }

    private fun hitAt(x: Float, y: Float, old: Boolean): String? {
        fun inside(v: View): Boolean {
            val m = dp(6)
            if (old) {
                val r = snap[v] ?: return false
                return x >= r.left - m && x <= r.right + m && y >= r.top - m && y <= r.bottom + m
            }
            if (v.visibility != View.VISIBLE) return false
            val o = IntArray(2)
            v.getLocationInWindow(o)
            return x >= o[0] - m && x <= o[0] + v.width + m && y >= o[1] - m && y <= o[1] + v.height + m
        }
        return when {
            inside(groupBar) && CarState.groupAction != null -> "do:${CarState.groupAction}"
            // 08/12: minimapa da expedição: toque no pontinho mostra o nome.
            !old && inside(expMini) -> {
                val o = IntArray(2)
                expMini.getLocationInWindow(o)
                if (expMini.tapAt(x - o[0], y - o[1])) "miniclose" else "mini"
            }
            !old && inside(expMiniChip) -> "minishow"
            // Faixa amarela: confirmar/corrigir velocidade, radar não existe.
            inside(banner) -> "bannertap"
            // Velocímetro: confirmar/corrigir o limite da via (23/11), como
            // segurar o velocímetro no celular.
            inside(speedArea) -> "roadspeed"
            inside(viewBtn) -> "toggleview"
            // 01/12: a linha toda do título recolhe (o › sozinho é pequeno e
            // fica perto da lupa do Android Auto; o recuo "não funcionava").
            inside(stepsMinBtn) || inside(stepsHead) -> "stepsmin"
            inside(stepsTab) -> "stepsrestore"
            inside(mPrev) -> "mprev"
            inside(mPlay) -> "mtoggle"
            inside(mNext) -> "mnext"
            inside(musicBtn) -> "music"
            inside(settingsBtn) -> "settings"
            inside(requestBtn) -> "requests"
            inside(sosBtn) -> "sos"
            inside(compassBtn) -> "compass"
            inside(alertBtn) -> "alert"
            inside(radarBtn) -> "radar"
            inside(view3dBtn) -> if (hud3d) "tomap" else "to3d"
            else -> null
        }
    }

    private var topBox: View? = null
    private var lastArea: android.graphics.Rect? = null
    private var lastWidth = 0

    /** Estrada em 3D na tela: o minimapa da página fica no canto de cima à
     *  esquerda, então o aviso amarelo começa à direita dele (17/11: o aviso
     *  "Lombada à frente" cobria o minimapa). */
    var in3d = false
        set(v) {
            if (field == v) return
            field = v
            lastArea?.let { setArea(it, lastWidth) }
        }

    /** Largura do minimapa da página 3D (sim3d: 32% da altura, de 80 a 120
     *  px da página) + as margens dele, em px da tela. */
    private fun miniSpace(): Int {
        val hDp = root.height / d
        return dp((hDp * 0.32f).coerceIn(80f, 120f).toInt() + 10 + 8)
    }

    /** Área livre (fora dos botões do Android Auto): a faixa de cima cabe nela. */
    fun setArea(r: android.graphics.Rect, width: Int) {
        // Só quando a área muda de verdade (não nas reaplicações internas).
        if (lastArea != null && lastArea != r) snapshot()
        lastArea = android.graphics.Rect(r)
        lastWidth = width
        val v = topBox ?: return
        val lp = v.layoutParams as FrameLayout.LayoutParams
        // 12/11: a faixa sobe até o topo da tela (antes começava abaixo da
        // linha dos botões do Android Auto); à direita deixa o espaço da
        // lupa e da porta, que ficam no canto de cima.
        // 01/12: faixa de avisos na largura toda da área livre, logo abaixo da
        // borda de cima que o Android Auto informa (desce quando a barra dele
        // aparece). Antes reservava 170 dp à direita e, com o cartão de
        // manobra na esquerda, a faixa ficava espremida e sumia. No 3D deixa
        // o canto do minimapa (direita).
        val rightGap = (width - r.right).coerceAtLeast(0) + (if (in3d) miniSpace() else 0)
        lp.setMargins(r.left + dp(10), r.top + dp(8), rightGap + dp(10), 0)
        v.layoutParams = lp
        placeBottom(r, width)
    }

    private val pill = tv(15f, Color.WHITE).apply {
        background = box(Color.rgb(198, 40, 40), 18); setPadding(dp(12), dp(6), dp(12), dp(6))
    }

    /** Folga dos botões até a borda (direita e embaixo). */
    private val EDGE_R get() = dp(6)
    private val EDGE_B get() = dp(10)

    private var placedGroup = false
    private var speedColumn: View? = null
    private var buttonRow: View? = null

    /** Linha de botões na tela (null antes do 1º desenho). */
    fun buttonsRect(): android.graphics.Rect? = buttonRow?.takeIf { it.width > 0 && it.visibility == View.VISIBLE }
        ?.let { android.graphics.Rect(it.left, it.top, it.right, it.bottom) }

    /** Coluna do velocímetro na tela (null antes do 1º desenho). */
    fun speedRect(): android.graphics.Rect? = speedColumn?.takeIf { it.width > 0 }
        ?.let { android.graphics.Rect(it.left, it.top, it.right, it.bottom) }

    init {
        // Faixa de cima, de lado a lado da área livre: manobra e chegada; o
        // aviso amarelo fica logo abaixo.
        val top = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        row.addView(turn, LinearLayout.LayoutParams(0, -2, 1f))
        row.addView(info, LinearLayout.LayoutParams(-2, -1).apply { leftMargin = dp(6) })
        top.addView(row, LinearLayout.LayoutParams(-1, -2))
        top.addView(banner, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(6) })
        // 01/12: a barra do grupo fica no lado direito (fora dos cartões de
        // manobra/chegada e da faixa de avisos), posição em placeBottom.
        root.addView(groupBar, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.END))
        // 26/11 noite: o aviso vermelho ("Sem internet"...) sobe para cá; ao
        // lado do velocímetro ficava atrás dos botões maiores.
        top.addView(pill, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(6) })
        topBox = top
        root.addView(top, FrameLayout.LayoutParams(-1, -2, Gravity.TOP).apply {
            setMargins(dp(10), dp(10), dp(10), 0)
        })
        // Velocímetro (embaixo, à esquerda), placa do limite no canto e a
        // contagem do radar ao lado, como no celular.
        val speedBox = speedArea
        val sp = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
            // Hexágono escuro com borda clara: o velocímetro do 3D do
            // celular, oficial em todos os modos (23/11).
            background = hexNormal
            speedHex = this
            addView(speed); addView(tv(13f, Color.WHITE, false).apply { text = "km/h"; gravity = Gravity.CENTER })
        }
        speedBox.addView(sp, FrameLayout.LayoutParams(dp(96), dp(96), Gravity.BOTTOM or Gravity.START))
        speedBox.addView(limit, FrameLayout.LayoutParams(dp(56), dp(56), Gravity.TOP or Gravity.END))
        val bottom = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM }
        // Embaixo de tudo: alerta e radar móvel, iguais aos do celular.
        val column = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        // Sem alinhar pela base do texto: o "SOS" (texto) descia uns pixels em
        // relação aos ícones e o fundo era cortado embaixo (17/11).
        val buttons = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            isBaselineAligned = false
            gravity = Gravity.CENTER_VERTICAL
        }
        // Como no celular deitado (23/11): embaixo 3D/mapa, radar móvel,
        // alerta e o SOS redondo; a coluna da direita fica acima do SOS.
        // 26/11 noite: botões maiores ("todos pequenos" no carro).
        buttons.addView(view3dBtn, LinearLayout.LayoutParams(dp(CAR_BTN), dp(CAR_BTN)))
        buttons.addView(radarBtn, LinearLayout.LayoutParams(dp(CAR_BTN), dp(CAR_BTN)).apply { leftMargin = dp(8) })
        buttons.addView(alertBtn, LinearLayout.LayoutParams(dp(CAR_BTN), dp(CAR_BTN)).apply { leftMargin = dp(8) })
        buttons.addView(sosBtn, LinearLayout.LayoutParams(dp(CAR_SOS), dp(CAR_SOS)).apply { leftMargin = dp(8) })
        val side = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.END
        }
        fun sideAdd(v: View, w: Int = CAR_SIDE) = side.addView(v, LinearLayout.LayoutParams(dp(w), dp(CAR_SIDE)).apply { topMargin = dp(8) })
        side.addView(musicBar, LinearLayout.LayoutParams(-2, dp(CAR_SIDE)))
        sideAdd(musicBtn); sideAdd(settingsBtn); sideAdd(viewBtn, 86); sideAdd(requestBtn)
        // 01/12: bússola sozinha, na direita, acima do botão de alerta do
        // Android Auto (pedido do Ricardo, com a seta no print).
        root.addView(compassBtn, FrameLayout.LayoutParams(dp(CAR_SIDE), dp(CAR_SIDE), Gravity.TOP or Gravity.END))
        sideColumn = side
        bottom.addView(speedBox, LinearLayout.LayoutParams(dp(128), dp(116)))

        column.addView(bottom)
        speedColumn = column
        buttonRow = buttons
        root.addView(column, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.START).apply {
            setMargins(dp(10), 0, 0, dp(6))
        })
        root.addView(buttons, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.END).apply {
            setMargins(0, 0, dp(84) + EDGE_R, EDGE_B)
        })
        root.addView(side, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.END).apply {
            setMargins(0, 0, dp(84) + EDGE_R, EDGE_B + dp(CAR_SOS + 4))
        })
        // 08/12: minimapa da expedição, embaixo à esquerda da área livre.
        root.addView(expMini, FrameLayout.LayoutParams(dp(170), dp(120), Gravity.BOTTOM or Gravity.START).apply {
            setMargins(dp(10), 0, 0, dp(6))
        })
        root.addView(expMiniChip, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.BOTTOM or Gravity.START).apply {
            setMargins(dp(10), 0, 0, dp(6))
        })
        root.addView(stepsPanel, FrameLayout.LayoutParams(0, -1, Gravity.END))
        root.addView(stepsTab, FrameLayout.LayoutParams(0, -1, Gravity.END))
    }

    /** Botões embaixo à direita, ao lado da coluna do Android Auto (+/−);
     *  velocímetro no canto de baixo à esquerda (16/11). Tela estreita
     *  (dividida): não cabem lado a lado, os botões ficam embaixo e o
     *  velocímetro logo acima deles, como antes. */
    private fun placeBottom(r: android.graphics.Rect, width: Int) {
        val b = buttonRow ?: return
        val c = speedColumn ?: return
        // 26/11 noite: SEM animação (TransitionManager). Com o celular travado
        // não há vsync, a transição nunca termina e o layout da tela do carro
        // fica congelado (sumiam os próximos passos no 2D e no 3D).
        // 01/12: com rota o Android Auto reserva a coluna da esquerda para os
        // cartões de manobra/chegada e a área livre fica estreita; não é tela
        // dividida (o velocímetro ia para o meio). Sem os botões do UauGo no
        // mapa, vale sempre o arranjo largo.
        val narrow = false
        // 01/12: respeita a borda de baixo da área livre (tela dividida com
        // o Spotify: a barra de chegada do Android Auto fica embaixo e cobria
        // o velocímetro).
        val bottomGap = (root.height - r.bottom).coerceAtLeast(0)
        val blp = b.layoutParams as FrameLayout.LayoutParams
        val clp = c.layoutParams as FrameLayout.LayoutParams
        if (narrow) {
            blp.gravity = Gravity.BOTTOM or Gravity.START
            blp.setMargins(r.left + dp(10), 0, 0, EDGE_B)
            clp.gravity = Gravity.BOTTOM or Gravity.START
            clp.setMargins(r.left + dp(10), 0, 0, EDGE_B + dp(CAR_SOS + 8))
        } else {
            blp.gravity = Gravity.BOTTOM or Gravity.END
            blp.setMargins(0, 0, rightEdge(r, width) + EDGE_R, EDGE_B)
            // 01/12: a coluna da esquerda é dos cartões do Android Auto
            // (manobra/chegada): o velocímetro vai para baixo à direita, junto
            // da coluna de botões dele (como no Waze).
            clp.gravity = Gravity.BOTTOM or Gravity.END
            clp.setMargins(0, 0, rightEdge(r, width) + EDGE_R + dp(6), bottomGap + dp(6))
        }
        b.layoutParams = blp
        c.layoutParams = clp
        // 08/12 (Ricardo): minimapa como no celular deitado: canto de baixo
        // à ESQUERDA da tela (não no meio, ao lado dos cartões do Android Auto).
        // Acima do cartão de chegada do Android Auto (ele fica embaixo à
        // esquerda e cobria o minimapa; foto do Ricardo 08/12).
        val miniBottom = bottomGap + maxOf(dp(96), (root.height * 0.21f).toInt())
        (expMini.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            lp.gravity = Gravity.BOTTOM or Gravity.START
            lp.width = dp(160); lp.height = dp(110)
            lp.setMargins(dp(10), 0, 0, miniBottom)
            expMini.layoutParams = lp
        }
        (expMiniChip.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            lp.setMargins(dp(10), 0, 0, miniBottom)
            expMiniChip.layoutParams = lp
        }
        sideColumn?.let { sc ->
            val slp = sc.layoutParams as FrameLayout.LayoutParams
            slp.gravity = Gravity.BOTTOM or Gravity.END
            // Acima do velocímetro (caixa de 116 dp), alinhada à direita dele.
            slp.setMargins(0, 0, rightEdge(r, width) + EDGE_R + dp(8), bottomGap + dp(6 + 116 + 2))
            sc.layoutParams = slp
            sc.visibility = View.VISIBLE
        }
        // Bússola: acima do ⚠ da coluna do Android Auto (que começa no meio da
        // altura), encostada à direita como a coluna.
        (compassBtn.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            lp.gravity = Gravity.TOP or Gravity.END
            // Expedição: a coluna do Android Auto tem 4 botões e sobe até o
            // alto; a bússola fica ao lado esquerdo dela.
            if (CarState.groupOn) lp.setMargins(0, (root.height / 2 - dp(CAR_SIDE) - dp(30)).coerceAtLeast(dp(90)),
                rightEdge(r, width) + dp(10), 0)
            else lp.setMargins(0, (root.height / 2 - dp(CAR_SIDE) - dp(30)).coerceAtLeast(dp(90)), dp(10), 0)
            compassBtn.layoutParams = lp
        }
        // Barra do grupo: à direita, logo abaixo da barra de cima do Android
        // Auto (no 3D, abaixo do minimapa), até ~45% da largura.
        (groupBar.layoutParams as? FrameLayout.LayoutParams)?.let { lp ->
            lp.gravity = Gravity.TOP or Gravity.END
            // abaixo da faixa de avisos (~70 dp) e, no 3D, do minimapa
            lp.setMargins(0, r.top + dp(76) + (if (in3d) miniSpace() else 0),
                rightEdge(r, width) + dp(10), 0)
            groupBar.layoutParams = lp
            groupBar.maxWidth = (width * 0.45f).toInt()
        }
    }

    /** Distância da borda direita da tela até a borda do mapa: o painel dos
     *  passos (se houver) ou a coluna de botões do Android Auto. 26/11: sem
     *  folga fixa: com os botões do Android Auto (zoom, sair) escondidos, os
     *  do UauGo vão até a borda; ao tocar na tela eles aparecem, a área livre
     *  diminui e os nossos andam para a esquerda. */
    private fun rightEdge(r: android.graphics.Rect, width: Int) =
        if (panelW > 0) panelW else (width - r.right).coerceAtLeast(0)

    /** Liga/desliga o painel dos próximos passos (40% da largura). [padR]:
     *  espaço da coluna do Android Auto, que fica por cima do painel. */
    fun setPanel(w: Int, padR: Int, min: Boolean = false) {
        if (w == panelW && padR == panelPadR && min == stepsMinNow) return
        panelW = w
        panelPadR = padR
        stepsMinNow = min
        stepsSig = "" // ao restaurar, refaz a lista
        val lp = stepsPanel.layoutParams as FrameLayout.LayoutParams
        lp.width = if (min) 0 else w
        stepsPanel.layoutParams = lp
        // A coluna do Android Auto (lupa, sair, zoom) fica por cima da borda
        // direita: o conteúdo do painel para antes dela.
        // 26/11 noite: com os botões do Android Auto escondidos (padR é só a
        // margem da tela) os passos usam a largura toda; quando eles aparecem,
        // o conteúdo volta para antes da coluna deles.
        val shown = padR > dp(40)
        headNarrow = shown
        val panelPad = if (shown) maxOf(padR, dp(96)) else dp(8)
        stepsPanel.setPadding(0, 0, panelPad, 0)
        // A lupa e o "sair" do Android Auto ficam no alto, mais largos que a
        // coluna dele: o › (recolher) ficava atrás da lupa. Com eles na tela,
        // o título termina antes dos dois botões (~170 dp da borda).
        stepsHead.setPadding(0, 0, if (shown) maxOf(0, dp(170) - panelPad) else 0, 0)
        stepsPanel.visibility = if (w > 0 && !min) View.VISIBLE else View.GONE
        val tlp = stepsTab.layoutParams as FrameLayout.LayoutParams
        tlp.width = if (min) w else 0
        stepsTab.layoutParams = tlp
        stepsTab.visibility = if (w > 0 && min) View.VISIBLE else View.GONE
        lastArea?.let { setArea(it, lastWidth) }
        update()
    }

    private fun stepRow(i: Int, m: String, text: String, meters: Int): View {
        val first = i == 0
        val fg = if (first) Color.WHITE else Color.BLACK
        return LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            background = box(if (first) Color.rgb(255, 122, 26) else Color.rgb(241, 243, 245), 10)
            setPadding(dp(8), dp(6), dp(8), dp(6))
            addView(ImageView(ctx).apply { setImageResource(icon(m)); setColorFilter(fg) },
                LinearLayout.LayoutParams(dp(if (first) 30 else 24), dp(if (first) 30 else 24)))
            // Distância em cima e a rua embaixo (2 linhas): cabe no painel.
            addView(LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                addView(tv(if (first) 16f else 14f, fg).apply { this.text = dist(meters.toDouble()) })
                addView(tv(if (first) 13f else 12f, fg, first).apply {
                    this.text = text; maxLines = 2; ellipsize = android.text.TextUtils.TruncateAt.END
                })
            }, LinearLayout.LayoutParams(0, -2, 1f).apply { leftMargin = dp(8) })
        }
    }

    private var stepsSig = ""

    private fun icon(m: String) = when {
        m.startsWith("uturn") -> R.drawable.car_uturn
        // Curva suave, saída e "mantenha-se": seta menos curvada.
        m == "turn-slight-left" || m == "ramp-left" || m == "keep-left" || m == "fork-left" -> R.drawable.car_slight_left
        m == "turn-slight-right" || m == "ramp-right" || m == "keep-right" || m == "fork-right" -> R.drawable.car_slight_right
        m.contains("left") -> R.drawable.car_turn_left
        m.contains("right") -> R.drawable.car_turn_right
        else -> R.drawable.car_straight
    }

    private fun dist(m: Double) = if (m >= 1000) String.format(Locale("pt", "BR"), "%.1f km", m / 1000)
        else "${(m / 10).toInt() * 10} m"

    /** Cena 3D na tela: o painel dela mostra velocidade e manobra. */
    var hud3d = false

    /** Atualiza com o estado mandado pelo celular. */
    fun update() {
        val n = CarState.nav
        // Com o painel dos passos (deitado, como no celular), a manobra vai
        // na 1ª linha do painel e o topo mostra só a Chegada (23/11).
        turn.visibility = if (n == null || listOn) View.GONE else View.VISIBLE
        // Velocímetro sempre no canto, também com o 3D (08/11).
        speedArea.visibility = View.VISIBLE
        // 3D/mapa ao lado do radar, no mapa E no 3D, como no celular (23/11).
        view3dBtn.visibility = View.VISIBLE
        // 08/12 (Play): sem conta no celular, sem alerta e radar no carro.
        val acc = if (CarState.account) View.VISIBLE else View.GONE
        radarBtn.visibility = acc
        alertBtn.visibility = acc
        view3dBtn.text = ""
        view3dBtn.background = if (hud3d) bgMap else bg3d
        // Com a lupa/sair do Android Auto na tela sobra pouco espaço: título
        // curto (quebrava "Próx-imos").
        stepsTitle.text = if (headNarrow) tx("Steps", "Passos", "Pasos")
            else tx("Next steps", "Próximos passos", "Próximos pasos")
        if (listOn) {
            val st = CarState.steps
            val sig = st.joinToString("|") { "${it.first}${it.second}${it.third / 10}" }
            if (sig != stepsSig) {
                stepsSig = sig
                stepRows.removeAllViews()
                val h = root.height
                val max = if (h > 0) ((h / d - 50) / 62).toInt().coerceIn(2, 8) else 5
                for ((i, x) in st.take(max).withIndex()) {
                    stepRows.addView(stepRow(i, x.first, x.second, x.third),
                        LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(6) })
                }
            }
        }
        if (n != null) {
            turnIcon.setImageResource(icon(n.maneuver))
            turnIcon.setColorFilter(Color.BLACK)
            turnDist.text = dist(n.meters)
            turnText.text = n.text
            val secs = ((n.etaMillis - System.currentTimeMillis()) / 1000).coerceAtLeast(0)
            val h = secs / 3600; val min = (secs % 3600) / 60
            val time = if (h > 0) "${h}h${"%02d".format(min)}" else "$min min"
            val eta = if (n.etaMillis > 0) SimpleDateFormat("HH:mm", Locale("pt", "BR")).format(Date(n.etaMillis)) else ""
            info.text = "${tx("Arrival", "Chegada")} $eta\n$time · ${dist(n.remainingM)}"
        }
        val b = CarState.banner
        banner.visibility = if (b.isNullOrBlank()) View.GONE else View.VISIBLE
        if (CarState.radarOver && !blinking) {
            blinking = true
            blinker.post(blinkTick)
        }
        info.visibility = if (n == null) View.GONE else View.VISIBLE
        (info.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
            val full = listOn
            val w = if (full) 0 else -2
            if (lp.width != w) {
                lp.width = w; lp.weight = if (full) 1f else 0f
                lp.leftMargin = if (full) 0 else dp(6)
                info.layoutParams = lp
            }
        }
        banner.text = bannerText(b ?: "")
        musicBar.visibility = if (musicOpen) View.VISIBLE else View.GONE
        if (musicOpen) {
            val now = CarMedia.now(ctx)
            musicTitle.text = when {
                !CarMedia.hasAccess(ctx) -> tx("Music unavailable", "Música indisponível", "Música no disponible")
                now == null -> tx("Nothing playing", "Nada tocando")
                else -> listOf(now.title, now.artist).filter { it.isNotEmpty() }.joinToString(" · ")
            }
            mPlay.text = if (now?.playing == true) "⏸︎" else "▶︎"
        }
        val group = if (CarState.groupOn) View.VISIBLE else View.GONE
        requestBtn.visibility = group
        // No 3D não há Solo/Comboio (sempre primeira pessoa), 23/11.
        viewBtn.visibility = if (hud3d) View.GONE else group
        // 23/11: Solo = uma pessoa, Comboio = três pessoas (como no celular).
        viewBtn.text = if (CarState.convoyView) "👥\n" + tx("CONVOY", "COMBOIO") else "👤\nSOLO"
        // SOS e bússola sempre, em todas as telas, como no celular (16/11).
        // Sozinho, o SOS abre os telefones de emergência no carro.
        sosBtn.visibility = View.VISIBLE
        // Bússola só no mapa, como no celular (no 3D não faz sentido).
        // 02/12: a bússola é botão do Android Auto; desenhada só na expedição
        // (lá a coluna dele já tem 4 botões).
        compassBtn.visibility = if (hud3d || !CarState.groupOn) View.GONE else View.VISIBLE
        val armed = CarState.sosArmed
        sosBtn.textSize = if (armed) 14f else 21f
        sosBtn.text = when {
            !armed -> "SOS"
            else -> tx("Tap again\nto send", "Toque novamente\npara enviar")
        }
        if (CarState.groupOn != placedGroup) {
            placedGroup = CarState.groupOn
            lastArea?.let { placeBottom(it, lastWidth) }
        }
        val g = CarState.groupText
        groupBar.visibility = if (g.isNullOrBlank()) View.GONE else View.VISIBLE
        groupBar.text = g ?: ""
        groupBar.background = box(
            if (CarState.groupUrgent) Color.rgb(198, 40, 40) else Color.rgb(46, 125, 50), 12)
        speed.text = "${CarState.speedKmh}"
        if (CarState.speedOver != hexIsOver) {
            hexIsOver = CarState.speedOver
            speedHex?.background = if (hexIsOver) hexOver else hexNormal
        }
        limit.visibility = if (CarState.limitKmh > 0) View.VISIBLE else View.GONE
        limit.text = "${CarState.limitKmh}"
        limit.textSize = if (CarState.limitKmh >= 100) 17f else 22f
        // Sem internet: selo fixo (o aviso do momento tem prioridade).
        val a = CarState.alert?.takeIf { it.isNotBlank() }
            ?: if (CarState.offline) tx("📵 No internet", "📵 Sem internet", "📵 Sin internet") else null
        pill.visibility = if (a.isNullOrBlank()) View.GONE else View.VISIBLE
        pill.text = a ?: ""
        // 01/12 (aviso da Play, "Navigation functionality"): no mapa só mapa e
        // informação de direção (velocímetro, limite, avisos, comboio). A
        // manobra e a chegada vão nos componentes do Android Auto e os botões
        // (alerta, radar, 3D, SOS, configurações) na barra dele; sem o mini
        // player de música (a música é pelo próprio Android Auto).
        // Ficam no mapa (informação do mapa/do grupo): bússola (só no 2D) e,
        // na expedição, Solo/Comboio e Pedidos, acima do velocímetro.
        // Solo/Comboio e Pedidos da expedição: botões do Android Auto, ao lado
        // da lupa.
        for (v in listOf(turn, info, alertBtn, radarBtn, view3dBtn, musicBtn, settingsBtn,
                sosBtn, musicBar, requestBtn, viewBtn)) v.visibility = View.GONE
        val miniOk = CarState.groupOn && CarState.route.size >= 2 && CarState.members.isNotEmpty()
        val mini = miniOk && CarState.miniMap
        expMini.visibility = if (mini) View.VISIBLE else View.GONE
        expMiniChip.visibility = if (miniOk && !CarState.miniMap) View.VISIBLE else View.GONE
        if (mini) expMini.invalidate()
    }

    /** Emoji do começo maior que o texto, como no celular. */
    private fun bannerText(t: String): CharSequence {
        val sp = t.indexOf(' ')
        if (sp <= 0 || sp > 8) return t
        val ss = android.text.SpannableString(t.substring(0, sp) + "  " + t.substring(sp + 1))
        ss.setSpan(android.text.style.RelativeSizeSpan(1.5f), 0, sp, 0)
        return ss
    }
}

/** Fundo em hexágono (velocímetro, como o do 3D do celular). */
class HexDrawable(private val fill: Int, private val stroke: Int, private val sw: Float) :
    android.graphics.drawable.Drawable() {
    private val pf = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { color = fill }
    private val ps = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
        color = stroke; style = android.graphics.Paint.Style.STROKE; strokeWidth = sw
    }
    override fun draw(c: android.graphics.Canvas) {
        val b = bounds
        val w = b.width().toFloat(); val h = b.height().toFloat()
        val x0 = b.left + sw; val y0 = b.top + sw; val x1 = b.right - sw; val y1 = b.bottom - sw
        val k = w * 0.2f
        val p = android.graphics.Path().apply {
            moveTo(x0 + k, y0); lineTo(x1 - k, y0); lineTo(x1, b.top + h / 2)
            lineTo(x1 - k, y1); lineTo(x0 + k, y1); lineTo(x0, b.top + h / 2); close()
        }
        c.drawPath(p, pf); c.drawPath(p, ps)
    }
    override fun setAlpha(a: Int) {}
    override fun setColorFilter(f: android.graphics.ColorFilter?) {}
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}

/** O botão "3D" do celular (map_screen.dart, _Label3d): "3" branco e "D"
 *  laranja em itálico, com a estrada laranja em perspectiva embaixo. */
private class Label3dDrawable : Drawable() {
    private val orange = Color.rgb(255, 122, 26)
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD_ITALIC)
        textAlign = Paint.Align.LEFT
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val dash = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE; strokeCap = Paint.Cap.ROUND; style = Paint.Style.STROKE
    }

    override fun draw(c: Canvas) {
        val b = bounds
        val w = b.width().toFloat(); val h = b.height().toFloat()
        c.save()
        c.translate(b.left.toFloat(), b.top.toFloat())
        text.textSize = h * 0.66f
        text.letterSpacing = -0.03f
        val w3 = text.measureText("3"); val wd = text.measureText("D")
        val x0 = (w - w3 - wd) / 2
        val base = h * 0.62f
        text.color = Color.WHITE; c.drawText("3", x0, base, text)
        text.color = orange; c.drawText("D", x0 + w3, base, text)
        val y0 = h * 0.72f; val y1 = h
        fill.color = orange
        c.drawPath(Path().apply {
            moveTo(w * 0.40f, y0); lineTo(w * 0.60f, y0)
            lineTo(w * 0.92f, y1); lineTo(w * 0.08f, y1); close()
        }, fill)
        dash.strokeWidth = h * 0.05f
        c.drawLine(w / 2, y0 + h * 0.05f, w / 2, y0 + h * 0.11f, dash)
        c.drawLine(w / 2, y0 + h * 0.19f, w / 2, y1 - h * 0.02f, dash)
        c.restore()
    }

    override fun setAlpha(alpha: Int) {}
    override fun setColorFilter(cf: ColorFilter?) {}
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}
