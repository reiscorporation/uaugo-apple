// ============================================================================
// CarMapView.kt — Mapa próprio (MapLibre) na tela do carro (Android Auto)
//
// O que faz: Desenha o MESMO mapa do celular e do CarPlay (MapLibre, ruas da
//   nossa VPS, estilo dia/noite mandado pelo app) na superfície da tela do
//   carro: uma "tela virtual" do Android recebe uma Presentation com o
//   MapView. O mapa segue o piloto (girado para a frente, inclinado), com a
//   rota, o veículo, a velocidade, a placa do limite e os avisos por cima. Os
//   dados vêm do CarState (alimentado pelo celular). Por cima do mapa pode
//   entrar a estrada em 3D (Car3DView), conforme CarState.mode3d.
//   08/12 (Ricardo): saiu o Google Maps; Android Auto e CarPlay com o nosso mapa.
// Quem usa: NavScreen (UauGoCarAppService.kt). Se o mapa falhar, a tela
//   volta para o desenho simples (MapRenderer).
// ============================================================================

package helpaitech.comboio

import android.app.Presentation
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.view.Surface
import android.widget.FrameLayout
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.layers.FillLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import org.maplibre.geojson.MultiLineString
import org.maplibre.geojson.Point
import org.maplibre.geojson.Polygon
import kotlin.math.max

/** Estilo do mapa próprio (o mesmo do celular), mandado pelo app (Dart) e
 *  guardado em arquivo: o carro abre com ele mesmo antes de o app responder. */
object CarMapStyle {
    @Volatile var version = 0
    private fun file(ctx: Context, dark: Boolean) =
        java.io.File(ctx.filesDir, if (dark) "carro-mapa-noite.json" else "carro-mapa-dia.json")

    fun save(ctx: Context, day: String, night: String) {
        runCatching {
            if (load(ctx, false) == day && load(ctx, true) == night) return
            file(ctx, false).writeText(day)
            file(ctx, true).writeText(night)
            version++
        }
    }

    fun load(ctx: Context, dark: Boolean): String? =
        runCatching { file(ctx, dark).takeIf { it.exists() }?.readText() }.getOrNull()

    /** Antes do 1º estilo chegar: só o fundo na cor do mapa. */
    fun fallback(dark: Boolean) = """{"version":8,"sources":{},"layers":[{"id":"bg","type":"background",""" +
        """"paint":{"background-color":"${if (dark) "#162338" else "#e8eaed"}"}}]}"""
}

/** Zoom do MapLibre (ladrilhos de 512) = zoom do Google - 1. */
private const val ML_ZOOM_SHIFT = -1f

/** Largura da linha da rota no mapa do carro (como no CarPlay). */
const val ROUTE_LINE_WIDTH = 7f

/** Inclinação do mapa do carro seguindo a direção (17/11: 45 -> 60, como o
 *  Google Maps no Android Auto). */
const val CAR_TILT = 60f

/** Tamanho do veículo no mapa do carro (px). 23/11: 56 -> 38 ("muito
 *  grande"); 26/11: 52 (pedido: maior, com a rota mais fina); 26/11
 *  noite: 72 ("ficou pequeno" no carro). */
const val CAR_VEHICLE_PX = 72

/** 11/12 (Ricardo: em algumas centrais o veículo/foto ficava grande e tampava
 *  o mapa; em outras, bom). Tamanho escolhido em Configurações > Tela do carro:
 *  P, M (o de antes) ou G. */
fun carVehiclePx(): Int = when (CarState.vehicleSize) {
    0 -> 48
    2 -> 96
    else -> CAR_VEHICLE_PX
}

class CarMapView(private val context: Context) {
    private var display: VirtualDisplay? = null
    private var presentation: Presentation? = null
    private var mapView: MapView? = null
    private var map: MapLibreMap? = null
    /** Estilo carregado (null enquanto troca dia/noite). */
    private var style: Style? = null
    private var styleKey = ""
    /** Rota desenhada (para apagar o trecho percorrido). */
    private var routePts: List<LatLng> = emptyList()
    private var trafficDrawn: Any? = null
    private var routeSig = 0
    /** Sem internet: estrada desenhada embaixo da rota (como no celular). */
    private var offlineShown = false
    private var trimIdx = 0
    private var poiSig = 0
    private val poiMarkers = mutableListOf<CarPin>()
    private val poiIcons = HashMap<Int, Bitmap>()
    private var hazardSig = 0
    private val hazardMarkers = mutableListOf<CarPin>()
    private val hazardIcons = HashMap<String, Bitmap>()

    /** Camada dos ícones (alertas, radares, colegas) acima do mapa. */
    private var pinLayer: FrameLayout? = null

    private fun addPin(b: Bitmap, pos: LatLng, ax: Float, ay: Float, z: Float): CarPin? {
        val layer = pinLayer ?: return null
        val v = android.widget.ImageView(layer.context)
        v.translationZ = z
        layer.addView(v, FrameLayout.LayoutParams(b.width, b.height))
        return CarPin(v, pos, ax, ay).also { it.setIcon(b); placePin(it) }
    }

    private fun placePin(pin: CarPin) {
        val g = map ?: return
        if (!pin.isVisible) { pin.view.visibility = android.view.View.GONE; return }
        val p = runCatching { g.projection.toScreenLocation(pin.position) }.getOrNull() ?: return
        pin.place(p)
        pin.view.visibility = android.view.View.VISIBLE
    }

    /** Reposiciona os ícones depois de cada movimento da câmera. */
    private fun placePins() {
        val layer = pinLayer ?: return
        layer.visibility = if (view3d != null) android.view.View.GONE else android.view.View.VISIBLE
        if (view3d != null) return
        // 15/12 (foto do Ricardo: AA abriu com a cidade inteira e um monte de
        // radares): os radares seguem o zoom REAL do mapa (abertura, pinça,
        // arrasto, visão do comboio), não só o zoom que o app pediu.
        val z = runCatching { map?.cameraPosition?.zoom?.toFloat() }.getOrNull()
        val show = z != null && z >= CarLayout.poiMinZoom + ML_ZOOM_SHIFT
        if (show != poisShown) {
            poisShown = show
            poiMarkers.forEach { it.isVisible = show }
        }
        poiMarkers.forEach { placePin(it) }
        hazardMarkers.forEach { placePin(it) }
        memberMarkers.forEach { placePin(it) }
        me?.let { placePin(it) }
    }
    private var poisShown = false

    /** Alertas da comunidade, com o emoji do tipo (como no celular). */
    private fun drawHazards(g: MapLibreMap) {
        val list = CarState.hazards
        val sig = list.hashCode()
        if (sig == hazardSig) return
        hazardSig = sig
        hazardMarkers.forEach { it.remove() }
        hazardMarkers.clear()
        for (h in list) {
            val icon = hazardIcons.getOrPut(h.emoji) {
                pinBitmap(h.emoji, Color.rgb(245, 166, 35))
            }
            addPin(icon, LatLng(h.lat, h.lng), 0.5f, 0.5f, 6f)?.let { hazardMarkers.add(it) }
        }
    }

    private val memberMarkers = mutableListOf<CarPin>()
    private val memberIcons = HashMap<String, Bitmap>()
    private var memberIconSig = ""

    /** Colegas do comboio (bolinha laranja com o nome), como no celular. */
    private fun drawMembers(g: MapLibreMap) {
        val list = if (CarState.groupOn) CarState.members else emptyList()
        // 08/12: o desenho do celular (foto, ou carro/moto na cor salva);
        // a bolinha laranja só até ele chegar. Ícone novo = pin novo (a
        // âncora muda).
        val iconSig = list.joinToString { "${it.name}:${CarState.memberIcons[it.name]?.hashCode()}" }
        if (iconSig != memberIconSig) {
            memberIconSig = iconSig
            memberMarkers.forEach { it.remove() }
            memberMarkers.clear()
        }
        while (memberMarkers.size > list.size) memberMarkers.removeAt(memberMarkers.size - 1).remove()
        for ((i, m) in list.withIndex()) {
            val real = CarState.memberIcons[m.name]
            val icon = real ?: memberIcons.getOrPut(m.name) { memberBitmap(m.name) }
            if (i < memberMarkers.size) {
                memberMarkers[i].position = LatLng(m.lat, m.lng)
                memberMarkers[i].setIcon(icon)
                placePin(memberMarkers[i])
            } else {
                addPin(icon, LatLng(m.lat, m.lng), 0.5f, if (real != null) 0.37f else 0.85f, 4.5f)
                    ?.let { memberMarkers.add(it) }
            }
        }
    }

    private fun memberBitmap(name: String): Bitmap {
        val t = Paint().apply { textSize = 22f; isAntiAlias = true; color = Color.WHITE; isFakeBoldText = true }
        val label = name.take(14)
        val tw = t.measureText(label)
        val w = (tw + 24).toInt().coerceAtLeast(52)
        val h = 74
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        c.drawRoundRect(android.graphics.RectF(0f, 0f, w.toFloat(), 30f), 10f, 10f,
            Paint().apply { color = Color.argb(220, 15, 27, 45); isAntiAlias = true })
        c.drawText(label, (w - tw) / 2f, 22f, t)
        c.drawCircle(w / 2f, 54f, 17f, Paint().apply { color = Color.WHITE; isAntiAlias = true })
        c.drawCircle(w / 2f, 54f, 13f, Paint().apply { color = Color.rgb(255, 122, 26); isAntiAlias = true })
        return b
    }

    /** Pins de radares e postos policiais (só redesenha quando mudam). */
    private fun drawPois(g: MapLibreMap) {
        val list = CarState.pois
        val sig = list.size * 31 + (list.firstOrNull()?.contentHashCode() ?: 0)
        if (sig == poiSig) return
        poiSig = sig
        poiMarkers.forEach { it.remove() }
        poiMarkers.clear()
        for (p in list) {
            val kind = p[2].toInt()
            val icon = poiIcons.getOrPut(kind) {
                val (emoji, color) = when (kind) {
                    1 -> "📸" to Color.rgb(211, 47, 47)
                    2 -> "⏱️" to Color.rgb(211, 47, 47)
                    3 -> "🚦" to Color.rgb(211, 47, 47)
                    5 -> "⚡" to Color.rgb(46, 125, 50)
                    else -> "🚔" to Color.rgb(21, 101, 192)
                }
                pinBitmap(emoji, color)
            }
            addPin(icon, LatLng(p[0], p[1]), 0.5f, 0.5f, 4f)?.let {
                it.isVisible = poisShown
                placePin(it)
                poiMarkers.add(it)
            }
        }
    }

    private fun pinBitmap(emoji: String, ring: Int): Bitmap {
        val px = 44
        val b = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        c.drawCircle(px / 2f, px / 2f, px / 2f - 2, Paint().apply { color = Color.WHITE; isAntiAlias = true })
        c.drawCircle(px / 2f, px / 2f, px / 2f - 2, Paint().apply {
            color = ring; style = Paint.Style.STROKE; strokeWidth = 4f; isAntiAlias = true
        })
        c.drawText(emoji, px / 2f, px / 2f + 8f, Paint().apply { textSize = 23f; textAlign = Paint.Align.CENTER; isAntiAlias = true })
        return b
    }

    /** Apaga da linha o trecho já percorrido (como no celular). A rota do
     *  carro vem com pontos espaçados (até centenas de metros na estrada):
     *  mede a distância até cada TRECHO, não até os pontos. */
    private fun trimPassed(pts: List<DoubleArray>, pos: LatLng) {
        if (routePts.isEmpty() || pts.size < 2) return
        val k = Math.cos(Math.toRadians(pos.latitude))
        var best = -1
        var bestD = Double.MAX_VALUE
        // Longe do ponto guardado (a simulação voltou ou pulou): procura na
        // rota inteira, para redesenhar o trecho certo.
        val p0 = pts[minOf(trimIdx, pts.size - 1)]
        val far = Math.abs(p0[0] - pos.latitude) + Math.abs(p0[1] - pos.longitude) > 0.05
        val start = if (far) 0 else trimIdx
        val end = if (far) pts.size - 1 else minOf(pts.size - 1, trimIdx + 300)
        for (i in start until end) {
            // Trecho i -> i+1 em metros, com o piloto na origem.
            val ax = (pts[i][1] - pos.longitude) * 111320.0 * k
            val ay = (pts[i][0] - pos.latitude) * 111320.0
            val bx = (pts[i + 1][1] - pos.longitude) * 111320.0 * k
            val by = (pts[i + 1][0] - pos.latitude) * 111320.0
            val dx = bx - ax
            val dy = by - ay
            val len2 = dx * dx + dy * dy
            val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
            val px = ax + t * dx
            val py = ay + t * dy
            val d = px * px + py * py
            if (d < bestD) { bestD = d; best = i }
        }
        // Só apaga com o piloto na rota (até 60 m do trecho).
        if (best < 0 || bestD > 60.0 * 60.0) {
            // Não achou à frente: pode ter voltado alguns km.
            if (trimIdx > 0 && !far) trimIdx = 0
            return
        }
        trimIdx = best
        setLine("uau-rota", listOf(pos) + pts.subList(best + 1, pts.size).map { LatLng(it[0], it[1]) })
    }

    private var me: CarPin? = null
    private var overlay: CarOverlay? = null
    private var view3d: Car3DView? = null
    private var lastCamAt = 0L

    /** Modo "nas saídas": fica em 3D até faltar menos que isso para o destino. */
    private var exit3dUntil = -1.0

    private var root3d: FrameLayout? = null
    private var ctx3d: Context? = null

    /** Cria a cena ao entrar no 3D e libera ao sair; com ela na tela, o mapa
     *  do Google fica pausado (economia de memória no celular). */
    private fun set3d(on: Boolean) {
        if (on == (view3d != null)) return
        val root = root3d ?: return
        if (on) {
            val v = Car3DView(ctx3d ?: return)
            v.area = visible?.let { Rect(it.left, it.top, mapRight(it), it.bottom) }
            v.onMap = { onMode?.invoke(0) }
            v.onGone = {
                if (view3d === v) {
                    no3dUntil = android.os.SystemClock.uptimeMillis() + 60_000
                    set3d(false)
                    update()
                }
            }
            v.dark = dark
            view3d = v
            // Entre o mapa e os avisos do carro. Invisível até a cena carregar
            // (antes ficava uns 8 s de tela preta); só então pausa o mapa.
            v.view.alpha = 0f
            v.onShown = {
                if (view3d === v) {
                    v.view.alpha = 1f
                    runCatching { mapView?.onPause() }
                }
            }
            val pw = panelW(visible ?: Rect(0, 0, width, height))
            root.addView(v.view, 1, FrameLayout.LayoutParams(if (pw > 0) width - pw else -1, -1,
                android.view.Gravity.START))
            overlay?.in3d = true
        } else {
            overlay?.in3d = false
            runCatching { view3d?.destroy() }
            view3d = null
            runCatching { mapView?.onResume() }
            healIcons()
        }
    }

    /** Mostra ou esconde a estrada em 3D. */
    private fun apply3d() {
        if (root3d == null) return
        val n = CarState.nav
        val on = when (CarState.mode3d) {
            0 -> false
            // 02/12: só navegando. Com a rota só traçada (expedição antes do
            // "Iniciar", ou reaberta) o celular não alimenta a cena 3D e o
            // carro ficava com a tela preta.
            2 -> CarState.route.size >= 2 && n != null
            else -> {
                if (n != null && n.meters <= 400 &&
                    Regex("ramp|fork|keep|roundabout").containsMatchIn(n.maneuver)) {
                    exit3dUntil = n.remainingM - n.meters - 400
                }
                val inside = n != null && exit3dUntil >= 0 && n.remainingM > exit3dUntil
                if (!inside) exit3dUntil = -1.0
                inside
            }
        }
        // 08/12: visão Comboio (você e os colegas, de cima) é no 2D.
        // 28/12: a cena caiu há pouco: 1 min no mapa antes de tentar de novo.
        val show = on && !(CarState.convoyView && CarState.groupOn) &&
            android.os.SystemClock.uptimeMillis() >= no3dUntil
        set3d(show)
        overlay?.hud3d = show
    }
    private var no3dUntil = 0L

    /** 28/12 (foto do Ricardo: o carro virou pontos embaralhados depois do 3D
     *  e da tela dividida). Refaz as figuras de cima do mapa, para a tela
     *  usar uma cópia nova na memória de vídeo: ao voltar do 3D, quando a
     *  tela do carro muda e, por garantia, o veículo a cada 20 s. */
    private val heal = Runnable { redrawIcons(true) }
    private val healLoop = object : Runnable {
        override fun run() {
            if (map == null) return
            redrawIcons(false)
            overlay?.redrawTexts()
            ticker.postDelayed(this, 20_000)
        }
    }

    private fun healIcons() {
        ticker.removeCallbacks(heal)
        ticker.removeCallbacks(healLoop)
        ticker.postDelayed(heal, 600)
        ticker.postDelayed(healLoop, 3_000)
    }

    private fun redrawIcons(all: Boolean) {
        if (view3d != null) return
        vehicleBmp?.let { b ->
            meView?.setImageBitmap(screenBitmap(b))
            me?.setIcon(b, renew = true)
        }
        if (!all) return
        poiIcons.clear(); poiSig = 0
        hazardIcons.clear(); hazardSig = 0
        memberIcons.clear()
        update()
    }

    /** Desenho do veículo em uso (memória comum, nunca vai direto à tela). */
    private var vehicleBmp: Bitmap? = null

    private var meIcon = ""
    private var visible: Rect? = null
    /** Área livre do Android Auto antes das margens do servidor. */
    private var rawVisible: Rect? = null

    /** Margens/câmera novas do servidor: refaz a área livre e a câmera. */
    fun layoutChanged() {
        val r = rawVisible
        if (r != null) setVisibleArea(r) else { applyPadding(); placeMeView(); update() }
    }
    private var width = 0
    private var height = 0

    /** A superfície do carro chegou: cria a tela virtual com o mapa. */
    fun start(surface: Surface, w: Int, h: Int, dpi: Int): Boolean = try {
        stop()
        width = w
        height = h
        MapLibre.getInstance(context)
        val dm = context.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val vd = dm.createVirtualDisplay(
            "UauGoCarMap", w, h, dpi, surface,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY)
        display = vd
        val p = Presentation(context, vd.display)
        val mv = MapView(p.context)
        mv.onCreate(null)
        val root = FrameLayout(p.context)
        root.addView(mv, FrameLayout.LayoutParams(-1, -1))
        val pins = FrameLayout(p.context)
        root.addView(pins, FrameLayout.LayoutParams(-1, -1))
        pinLayer = pins
        // Veículo desenhado por nós, fixo no centro da câmera (onde a linha
        // azul começa). O ícone do Google saía deslocado nesta tela virtual
        // com densidade reduzida: nas fotos do testador ficava sempre no mesmo
        // ponto ao lado da rota, longe do centro do mapa (15/11).
        val iv = android.widget.ImageView(p.context)
        iv.scaleType = android.widget.ImageView.ScaleType.FIT_XY
        iv.visibility = android.view.View.GONE
        root.addView(iv, FrameLayout.LayoutParams(CAR_VEHICLE_PX, CAR_VEHICLE_PX))
        meView = iv
        root3d = root
        ctx3d = p.context
        val ov = CarOverlay(p.context)
        overlay = ov
        root.addView(ov.root, FrameLayout.LayoutParams(-1, -1))
        p.setContentView(root)
        // A Presentation é um diálogo: sem isso a imagem sai escurecida.
        p.window?.apply {
            clearFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            setDimAmount(0f)
            attributes = attributes.apply { alpha = 1f }
            setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.BLACK))
        }
        p.show()
        mv.onStart()
        mv.onResume()
        mv.getMapAsync { g ->
            map = g
            g.uiSettings.setAllGesturesEnabled(false)
            g.uiSettings.isCompassEnabled = false
            // 15/12: inclinação até 70° pelo servidor (o padrão do mapa trava em 60°).
            runCatching { g.setMaxPitchPreference(70.0) }
            g.uiSettings.isLogoEnabled = false
            g.uiSettings.isAttributionEnabled = false
            g.addOnCameraMoveListener { placePins() }
            g.addOnCameraIdleListener { placePins() }
            applyPadding()
            // Sem posição ainda: Brasil inteiro, não o ponto 0,0 (Golfo da
            // Guiné aparecia na tela do carro nos primeiros segundos).
            if (!CarState.hasPosition) {
                g.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(-15.78, -47.93), (3.5f + ML_ZOOM_SHIFT).toDouble()))
            }
            applyStyle()
            update()
            healIcons()
        }
        presentation = p
        mapView = mv
        true
    } catch (e: Exception) {
        android.util.Log.w("UauGoCar", "Mapa do carro indisponível: $e")
        stop()
        false
    }

    private var dark = false
    /** Opção de nomes de lugares já aplicada ao estilo. */
    private var stylePlaces = true

    /** Noite no carro: mapa escuro com letras claras (exigência da Play). */
    fun setDark(on: Boolean) {
        view3d?.dark = on
        if (on == dark && map != null) return
        dark = on
        applyStyle()
    }

    /** Carrega o estilo dia/noite (o mesmo do celular). Ao terminar, põe as
     *  camadas da rota, do trânsito e do "sem internet" por cima. */
    private fun applyStyle() {
        val g = map ?: return
        val key = "$dark|${CarMapStyle.version}"
        if (key == styleKey) return
        styleKey = key
        style = null
        val json = CarMapStyle.load(context, dark) ?: CarMapStyle.fallback(dark)
        runCatching {
            g.setStyle(Style.Builder().fromJson(json)) { s ->
                if (map !== g || styleKey != key) return@setStyle
                addOurLayers(s)
                style = s
                routeSig = 0
                trafficDrawn = null
                stylePlaces = !CarState.placeNames // reaplica a opção
                update()
            }
        }
    }

    private fun empty() = FeatureCollection.fromFeatures(emptyList<Feature>())

    private fun addOurLayers(s: Style) {
        fun line(id: String, color: Int, w: Float) {
            s.addSource(GeoJsonSource(id, empty()))
            s.addLayer(LineLayer(id, id).withProperties(
                PropertyFactory.lineColor(color),
                PropertyFactory.lineWidth(w),
                PropertyFactory.lineCap(Property.LINE_CAP_ROUND),
                PropertyFactory.lineJoin(Property.LINE_JOIN_ROUND)))
        }
        s.addSource(GeoJsonSource("uau-off-bg", empty()))
        s.addLayer(FillLayer("uau-off-bg", "uau-off-bg").withProperties(
            PropertyFactory.fillColor(if (dark) Color.rgb(22, 35, 56) else Color.rgb(232, 234, 237))))
        line("uau-off-road", Color.rgb(74, 80, 90), ROUTE_LINE_WIDTH * 2.2f)
        // azul da rota do celular; à noite ciano neon (01/12), como no CarPlay
        line("uau-rota", if (dark) Color.rgb(0, 229, 255) else Color.rgb(31, 135, 230), ROUTE_LINE_WIDTH)
        line("uau-tr0", Color.rgb(46, 160, 67), ROUTE_LINE_WIDTH)
        line("uau-tr1", Color.rgb(249, 168, 37), ROUTE_LINE_WIDTH)
        line("uau-tr2", Color.rgb(211, 47, 47), ROUTE_LINE_WIDTH)
    }

    private fun pt(l: LatLng) = Point.fromLngLat(l.longitude, l.latitude)

    /** Troca o traçado de uma camada (vazio = some). */
    private fun setLine(id: String, pts: List<LatLng>) {
        val src = style?.getSourceAs<GeoJsonSource>(id) ?: return
        if (id == "uau-rota") routePts = pts
        if (pts.size < 2) { src.setGeoJson(empty()); return }
        src.setGeoJson(Feature.fromGeometry(LineString.fromLngLats(pts.map { pt(it) })))
    }

    /** ♪ no carro: abre/fecha o mini player. */
    fun toggleMusic() {
        val ov = overlay ?: return
        ov.musicOpen = !ov.musicOpen
        ov.update()
    }

    /** Toque na tela do carro: "alert", "radar", "hazard:id" ou null. */
    fun tap(x: Float, y: Float): String? {
        overlay?.hit(x, y)?.let { return it }
        // No 3D o toque vai para a página (tocar no minimapa volta ao mapa).
        view3d?.let { it.tap(x, y); return null }
        return myHazardAt(x, y)
    }

    /** Troca pedida na tela do carro: 0 = mapa, 2 = 3D. */
    var onMode: ((Int) -> Unit)? = null

    /** Toque no ícone de um alerta do próprio piloto (como no celular). */
    private fun myHazardAt(x: Float, y: Float): String? {
        val g = map ?: return null
        if (view3d != null) return null
        val h = CarState.hazards.filter { it.mine }.minByOrNull {
            val p = g.projection.toScreenLocation(LatLng(it.lat, it.lng))
            Math.hypot((p.x - x).toDouble(), (p.y - y).toDouble())
        } ?: return null
        val p = g.projection.toScreenLocation(LatLng(h.lat, h.lng))
        return if (Math.hypot((p.x - x).toDouble(), (p.y - y).toDouble()) <= 36) "hazard:${h.id}" else null
    }

    /** Área livre da tela (fora dos cartões do Android Auto). */
    fun setVisibleArea(area: Rect) {
        rawVisible = Rect(area)
        // 15/12: margens extras do servidor (botões da multimídia por cima).
        val d = context.resources.displayMetrics.density
        val r = Rect(area.left + (CarLayout.marginLeft * d).toInt(), area.top + (CarLayout.marginTop * d).toInt(),
            area.right - (CarLayout.marginRight * d).toInt(), area.bottom - (CarLayout.marginBottom * d).toInt())
        if (r.width() < area.width() / 2 || r.height() < area.height() / 2) r.set(area)
        visible = r
        lastPanel = -1
        view3d?.area = Rect(r.left, r.top, mapRight(r), r.bottom)
        overlay?.setArea(r, width)
        applyPadding()
        update()
    }

    /** A superfície foi embora (carro desligou, outra tela...). */
    fun stop() {
        ticker.removeCallbacks(glide)
        ticker.removeCallbacks(heal)
        ticker.removeCallbacks(healLoop)
        shownPos = null
        // A cena 3D sai ANTES da tela (tela dividida, 28/12).
        runCatching { view3d?.destroy() }
        view3d = null
        // Os colegas também eram da tela antiga: sumiam depois da troca.
        memberMarkers.clear()
        memberIconSig = ""
        vehicleBmp = null
        runCatching { mapView?.onPause(); mapView?.onStop(); mapView?.onDestroy() }
        runCatching { presentation?.dismiss() }
        runCatching { display?.release() }
        mapView = null
        presentation = null
        display = null
        map = null
        style = null
        styleKey = ""
        routePts = emptyList()
        offlineShown = false
        trafficDrawn = null
        poiMarkers.clear()
        poiSig = 0
        hazardMarkers.clear()
        hazardSig = 0
        poisShown = false
        me = null
        pinLayer = null
        overlay = null
        root3d = null
        ctx3d = null
        meView = null
        meViewIcon = ""
        exit3dUntil = -1.0
        meIcon = ""
        routeSig = 0
    }

    val running get() = map != null || presentation != null

    /** Novo estado do celular: rota, posição, velocidade, limite, aviso. */
    fun update() {
        syncPanel()
        val g = map ?: return
        // Estilo novo mandado pelo app (ou 1º estilo): recarrega.
        applyStyle()
        val st = style
        // Opção "nomes de lugares" mudou no celular: cidades e bairros.
        if (st != null && stylePlaces != CarState.placeNames) runCatching {
            stylePlaces = CarState.placeNames
            st.getLayer("place")?.setProperties(PropertyFactory.visibility(
                if (stylePlaces) Property.VISIBLE else Property.NONE))
        }
        // Rota (só redesenha quando muda).
        val pts = CarState.route
        // O trecho detalhado perto do veículo muda o meio da lista (16/11):
        // o ponto do meio também entra na assinatura.
        val sig = pts.size * 31 + (pts.firstOrNull()?.contentHashCode() ?: 0) +
            (pts.lastOrNull()?.contentHashCode() ?: 0) +
            (pts.getOrNull(pts.size / 2)?.contentHashCode() ?: 0) * 7
        // Sem internet (26/11): o mapa do Google ficava com as ruas de outro
        // zoom (a rota "fora da rodovia") e nada avisava. Como no celular:
        // tira o mapa e desenha a estrada da rota embaixo da linha azul.
        // Com o estado baixado (27/12) o mapa do celular já tem as ruas.
        val hideMap = CarState.offline && !CarState.offlineMap
        if (hideMap != offlineShown) {
            offlineShown = hideMap
            routeSig = 0
        }
        if (st != null && sig != routeSig) {
            routeSig = sig
            val line = pts.map { LatLng(it[0], it[1]) }
            // Sem internet: fundo liso + a estrada da rota embaixo da linha.
            val bg = st.getSourceAs<GeoJsonSource>("uau-off-bg")
            if (offlineShown && pts.isNotEmpty()) {
                val la = pts.map { it[0] }; val lo = pts.map { it[1] }
                val s = la.min() - 1; val n = la.max() + 1; val w = lo.min() - 1; val e = lo.max() + 1
                bg?.setGeoJson(Feature.fromGeometry(Polygon.fromLngLats(listOf(listOf(
                    Point.fromLngLat(w, s), Point.fromLngLat(w, n), Point.fromLngLat(e, n),
                    Point.fromLngLat(e, s), Point.fromLngLat(w, s))))))
            } else bg?.setGeoJson(empty())
            setLine("uau-off-road", if (offlineShown) line else emptyList())
            trimIdx = 0
            setLine("uau-rota", line)
        }
        if (st != null && CarState.traffic !== trafficDrawn) {
            trafficDrawn = CarState.traffic
            for (lvl in 0..2) {
                val lines = CarState.traffic.filter { (if (it.first > 2) 2 else it.first) == lvl }
                    .map { (_, l) -> l.map { p -> Point.fromLngLat(p[1], p[0]) } }
                    .filter { it.size >= 2 }
                val src = st.getSourceAs<GeoJsonSource>("uau-tr$lvl")
                if (lines.isEmpty()) src?.setGeoJson(empty())
                else src?.setGeoJson(Feature.fromGeometry(MultiLineString.fromLngLats(lines)))
            }
        }
        // Norte para cima liga/desliga: o veículo muda de altura na tela.
        if (CarState.northUp != paddedNorthUp) {
            paddedNorthUp = CarState.northUp
            applyPadding()
            placeMeView()
        }
        apply3d()
        overlay?.update()
        // 3D: a página encaixa Chegada e manobra no espaço real dos botões.
        view3d?.let { v ->
            overlay?.let { o -> v.setControls(o.speedRect(), o.buttonsRect()) }
        }
        if (view3d != null) {
            if (debuggable) {
                val now = android.os.SystemClock.uptimeMillis()
                if (now - lastLogAt > 2000) {
                    lastLogAt = now
                    android.util.Log.d("UauGoCarPos", "3D area=$visible velocimetro=${overlay?.speedRect()} " +
                        "raiz=${overlay?.root?.width}x${overlay?.root?.height} w=$width")
                }
            }
            meView?.visibility = android.view.View.GONE; return
        } // mapa pausado: a cena 3D cobre a tela
        drawPois(g)
        drawHazards(g)
        drawMembers(g)
        if (!CarState.hasPosition) return
        // Última trava: navegando, o veículo vai SEMPRE para a linha azul que
        // está desenhada aqui (até 50 m dela), venha a posição do celular ou
        // do GPS do carro. Mesmo com as duas fontes encaixadas, o testador
        // ainda viu o ícone ao lado da rota na 1.2.10 (15/11).
        // Com rota desenhada (não só com manobra na tela: sem a próxima
        // manobra o "nav" fica vazio e a posição passava crua).
        // Celular seguindo a rota: encaixa até 150 m (o celular já decidiu
        // que está nela); senão só até 50 m.
        val snapMax = if (CarState.onRoute) 150.0 else 50.0
        val snap = if (pts.size >= 2) CarState.snapToRoute(CarState.lat, CarState.lng, snapMax) else null
        val pos = if (snap != null) LatLng(snap[0], snap[1]) else LatLng(CarState.lat, CarState.lng)
        logPos(pos, snap != null)
        // A linha começa onde o veículo ESTÁ na tela (não à frente dele).
        trimPassed(pts, shownPos ?: pos)
        // A imagem do veículo vem do celular (foto ou ícone configurado).
        val img = CarState.vehicleImage
        val iconKey = "${CarState.vehicle}|${img?.contentHashCode() ?: 0}|${carVehiclePx()}"
        if (meIcon != iconKey) {
            me?.remove()
            me = null
            meIcon = iconKey
        }
        if (me == null || meViewIcon != iconKey || vehicleBmp == null) vehicleBmp = myVehicle(img)
        val bmp = vehicleBmp ?: return
        me = me ?: addPin(bmp, shownPos ?: pos, 0.5f, 0.5f, 5f)?.also { it.isVisible = false; placePin(it) }
        if (meViewIcon != iconKey) {
            meViewIcon = iconKey
            meView?.let { iv ->
                val px = carVehiclePx()
                if (iv.layoutParams.width != px) {
                    iv.layoutParams = iv.layoutParams.apply { width = px; height = px }
                }
                iv.setImageBitmap(screenBitmap(bmp))
            }
        }
        // Ícone em pé (o mapa gira com o piloto).
        // Mais longe na rodovia, mais perto na cidade.
        // Mais afastado que antes (pedido do Ricardo); +/− do motorista somam.
        // Perto de uma saída/conversão (até 400 m), aproxima sozinho.
        val n = CarState.nav
        val nearTurn = n != null && n.meters < 400 && n.maneuver.isNotEmpty() && n.maneuver != "straight"
        // 23/11: 1,2 nível mais afastado (o mapa do carro ficava "grande",
        // pouca área à vista): 13,4/14,2/15,0 -> 12,2/13,0/13,8.
        val zoom = (when {
            CarState.speedKmh >= 90 -> CarLayout.zoom90
            CarState.speedKmh >= 50 -> CarLayout.zoom50
            else -> CarLayout.zoomCity
        } + CarState.zoomOffset + (if (nearTurn) CarLayout.zoomTurn else 0f)).coerceIn(10f, 19f) + ML_ZOOM_SHIFT
        // Mapa bem afastado: os radares viram um amontoado que cobre as ruas.
        // Veículo e câmera andam juntos, em passos pequenos, no tempo entre as
        // leituras (como no celular). Muito atrasado (celular ocupado): pula
        // direto para o lugar certo.
        // Visão COMBOIO: você e os colegas na tela, norte para cima.
        val mates = CarState.members
        if (CarState.convoyView && CarState.groupOn && mates.isNotEmpty()) {
            var s = pos.latitude; var n = pos.latitude; var w = pos.longitude; var e = pos.longitude
            for (m in mates) { s = minOf(s, m.lat); n = maxOf(n, m.lat); w = minOf(w, m.lng); e = maxOf(e, m.lng) }
            val c = LatLng((s + n) / 2, (w + e) / 2)
            val k = Math.cos(Math.toRadians(c.latitude))
            val spanM = maxOf((n - s) * 111320.0, (e - w) * 111320.0 * k, 300.0) * 1.6
            val dens = context.resources.displayMetrics.density
            val sizeDp = minOf(width, height) / dens
            val z = (Math.log(156543.03 * k * sizeDp / spanM) / Math.log(2.0)).toFloat()
                .coerceIn(8f, 16f) + ML_ZOOM_SHIFT
            ticker.removeCallbacks(glide)
            shownPos = null
            me?.position = pos
            me?.isVisible = true
            meView?.visibility = android.view.View.GONE
            runCatching {
                g.animateCamera(CameraUpdateFactory.newCameraPosition(
                    CameraPosition.Builder().target(c).zoom(z.toDouble()).bearing(0.0).tilt(0.0)
                        .padding(pad).build()), 800)
            }
            return
        }
        // 01/12: o motorista arrastou o mapa: a câmera fica onde ele deixou e
        // o veículo vira o marcador do mapa (o desenhado fica no centro).
        if (panning) {
            shownPos = pos
            me?.position = pos
            me?.isVisible = true
            meView?.visibility = android.view.View.GONE
            return
        }
        me?.isVisible = false
        placeMeView()
        val now = android.os.SystemClock.uptimeMillis()
        val gap = now - lastCamAt
        lastCamAt = now
        glideFrom = shownPos ?: pos
        glideBearingFrom = shownBearing
        glideZoomFrom = shownZoom
        glideTo = pos
        glideBearingTo = if (CarState.northUp) 0f else CarState.bearing.toFloat()
        glideZoomTo = zoom
        glideStart = now
        glideMs = if (gap > 2500 || shownPos == null) 0L else gap.coerceIn(120L, 1100L)
        ticker.removeCallbacks(glide)
        glide.run()
    }

    private val ticker = android.os.Handler(android.os.Looper.getMainLooper())

    /** Mapa arrastado pelo motorista (01/12): não segue o veículo até
     *  [recenter] (botão) ou 5 s sem mexer (pedido do Ricardo). */
    var panning = false
        private set
    /** Avisado quando [panning] muda (a barra do Android Auto troca o botão). */
    var onPanChanged: (() -> Unit)? = null
    private val autoRecenter = Runnable { recenter() }

    /** Arrastar com o dedo (SurfaceCallback.onScroll), em pixels. */
    fun pan(dx: Float, dy: Float) {
        val g = map ?: return
        if (view3d != null) return
        ticker.removeCallbacks(glide)
        // MapLibre move o conteúdo: o contrário do "scrollBy" do Google.
        runCatching { g.scrollBy(-dx, -dy, 0) }
        ticker.removeCallbacks(autoRecenter)
        ticker.postDelayed(autoRecenter, 5000)
        if (!panning) {
            panning = true
            update()
            onPanChanged?.invoke()
        }
    }

    /** Pinça: aproxima/afasta (vale também seguindo o veículo). */
    fun scale(factor: Float) {
        if (factor <= 0f || view3d != null) return
        val step = (Math.log(factor.toDouble()) / Math.log(2.0)).toFloat()
        CarState.zoomOffset = (CarState.zoomOffset + step).coerceIn(-4f, 3f)
        if (panning) {
            map?.let { g -> runCatching { g.moveCamera(CameraUpdateFactory.zoomBy(step.toDouble())) } }
            ticker.removeCallbacks(autoRecenter)
            ticker.postDelayed(autoRecenter, 5000)
        } else update()
    }

    /** Volta a seguir o veículo. */
    fun recenter() {
        ticker.removeCallbacks(autoRecenter)
        if (!panning) return
        panning = false
        lastCamAt = 0L // sem deslize: vai direto ao veículo
        update()
        onPanChanged?.invoke()
    }

    private var shownPos: LatLng? = null
    private var shownBearing = 0f
    private var shownZoom = 15f
    private var glideFrom: LatLng? = null
    private var glideTo: LatLng? = null
    private var glideBearingFrom = 0f
    private var glideBearingTo = 0f
    private var glideZoomFrom = 15f
    private var glideZoomTo = 15f
    private var glideStart = 0L
    private var glideMs = 0L

    /** Um passo do deslize (~20 por segundo: leve para celular simples). */
    private val glide = object : Runnable {
        override fun run() {
            val g = map ?: return
            val a = glideFrom ?: return
            val b = glideTo ?: return
            if (view3d != null) return
            val t = if (glideMs == 0L) 1f else
                ((android.os.SystemClock.uptimeMillis() - glideStart).toFloat() / glideMs).coerceAtMost(1f)
            val p0 = LatLng(a.latitude + (b.latitude - a.latitude) * t,
                a.longitude + (b.longitude - a.longitude) * t)
            // Na curva, a reta entre duas leituras corta a linha azul: o passo
            // vai para cima dela.
            val sp = if (t < 1f && CarState.route.size >= 2)
                CarState.snapToRoute(p0.latitude, p0.longitude, 30.0) else null
            val p = if (sp != null) LatLng(sp[0], sp[1]) else p0
            val turn = ((glideBearingTo - glideBearingFrom + 540f) % 360f) - 180f
            shownPos = p
            shownBearing = (glideBearingFrom + turn * t + 360f) % 360f
            shownZoom = glideZoomFrom + (glideZoomTo - glideZoomFrom) * t
            me?.position = p
            g.moveCamera(CameraUpdateFactory.newCameraPosition(
                CameraPosition.Builder().target(p).zoom(shownZoom.toDouble())
                    .bearing(shownBearing.toDouble())
                    .tilt(if (CarState.northUp) 0.0 else CarLayout.tilt.toDouble())
                    .padding(pad).build()))
            if (t < 1f) ticker.postDelayed(this, if (hot()) 125 else 50)
        }
    }

    private var hotAt = 0L
    private var isHot = false

    /** 28/12 (Ricardo: celular quente): o Android diz que o aparelho está
     *  aquecendo -> o mapa do carro anda a 8 quadros/s em vez de 20 até
     *  esfriar. Confere a cada 10 s. */
    private fun hot(): Boolean {
        if (android.os.Build.VERSION.SDK_INT < 29) return false
        val now = android.os.SystemClock.uptimeMillis()
        if (hotAt == 0L || now - hotAt > 10_000) {
            hotAt = now
            isHot = runCatching {
                (context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager)
                    .currentThermalStatus >= android.os.PowerManager.THERMAL_STATUS_MODERATE
            }.getOrDefault(false)
        }
        return isHot
    }

    private var paddedNorthUp = false
    private var meView: android.widget.ImageView? = null
    private var meViewIcon = ""

    /** Veículo no centro da câmera: o mesmo ponto que [applyPadding] usa. */
    private fun placeMeView() {
        val iv = meView ?: return
        val r = visible ?: Rect(0, 0, width, height)
        val extraTop = extraTop(r)
        val cx = (r.left + extraLeft(r) + mapRight(r)) / 2f
        val cy = (r.top + extraTop + r.bottom) / 2f
        val lp = iv.layoutParams
        iv.translationX = cx - lp.width / 2f
        iv.translationY = cy - lp.height / 2f
        // Ícone "deitado" na estrada, acompanhando a inclinação do mapa
        // (17/11, como o carrinho do Google Maps no carro). Norte para cima:
        // mapa plano, ícone reto.
        iv.pivotX = lp.width / 2f
        iv.pivotY = lp.height / 2f
        iv.cameraDistance = 6000f * context.resources.displayMetrics.density
        iv.rotationX = if (CarState.northUp) 0f else CarLayout.iconTilt
        iv.visibility = android.view.View.VISIBLE
    }

    private val debuggable = (context.applicationInfo.flags and
        android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
    private var lastLogAt = 0L

    /** Só no UauGo2 (debug): de onde veio a posição e quanto foi encaixada. */
    private fun logPos(pos: LatLng, snapped: Boolean) {
        if (!debuggable) return
        val now = android.os.SystemClock.uptimeMillis()
        if (now - lastLogAt < 2000) return
        lastLogAt = now
        val k = Math.cos(Math.toRadians(pos.latitude))
        val dx = (CarState.lng - pos.longitude) * 111320.0 * k
        val dy = (CarState.lat - pos.latitude) * 111320.0
        val fromDart = System.currentTimeMillis() - CarState.lastDartUpdate < 3000
        // Diagnóstico B: onde o MAPA desenha a posição (centro da câmera)
        // e onde está o nosso ícone. Diferença = erro de desenho, não de GPS.
        val g = map
        val sp = shownPos ?: pos
        val onMap = g?.projection?.toScreenLocation(sp)
        val lineStart = routePts.firstOrNull()?.let { g?.projection?.toScreenLocation(it) }
        val iv = meView
        val icon = if (iv != null) "${(iv.translationX + iv.width / 2f).toInt()},${(iv.translationY + iv.height / 2f).toInt()}" else "-"
        android.util.Log.d("UauGoCarPos", "src=${if (fromDart) "celular" else "gps-carro"} " +
            "onRoute=${CarState.onRoute} snapped=$snapped desvio=${Math.hypot(dx, dy).toInt()}m " +
            "rota=${CarState.route.size}pts area=$visible mapaDesenha=${onMap?.x},${onMap?.y} icone=$icon inicioLinha=${lineStart?.x},${lineStart?.y} " +
            "mapView=${mapView?.width}x${mapView?.height} sentido=${CarState.bearing.toInt()} camera=${shownBearing.toInt()} " +
            "velocimetro=${overlay?.speedRect()} raiz=${overlay?.root?.width}x${overlay?.root?.height} v3d=${view3d != null}")
    }

    /** Área estreita (tela dividida do Android Auto): o velocímetro, o
     *  aviso de radar e os botões ocupam a coluna da esquerda e cobriam o
     *  veículo (painel, 16/11). Empurra o centro para a direita deles. */
    private fun extraLeft(r: Rect): Int = 0 // 01/12: sem botões do UauGo à esquerda

    /** Quanto o centro (e o veículo) desce na área livre. 17/11: como no
     *  Google Maps do carro, o veículo fica perto de baixo e a estrada à
     *  frente ocupa a tela (antes 0,35 = pouco abaixo do meio). Seguindo a
     *  direção; com o norte para cima, fica como antes. */
    private fun extraTop(r: Rect): Int {
        val h = r.height()
        if (CarState.northUp) return (h * 0.35f).toInt()
        // O veículo desce até logo acima da linha de botões do UauGo (56 dp
        // + margens): em tela baixa (800x480) a foto do piloto ficava atrás
        // dos botões (DHU, 17/11). Centro = (extraTop + h) / 2.
        val dens = context.resources.displayMetrics.density
        val lowest = h - 2 * ((CAR_BTN + 14 + 34) * dens).toInt()
        // 15/12: altura do veículo vinda do servidor (CarLayout.vehicleY).
        val want = ((2 * CarLayout.vehicleY - 1) * h).toInt()
        return maxOf(minOf(want, (h * 0.35f).toInt()), minOf(want, lowest))
    }

    /** Painel dos próximos passos (23/11): com rota, 40% da largura à
     *  direita, como no celular deitado. Tela dividida (estreita): sem painel. */
    private var lastPadR = -1

    private fun panelW(r: Rect): Int {
        // 01/12: sem o painel dos próximos passos desenhado no mapa (aviso da
        // Play): a manobra vai no componente do Android Auto.
        if (CarState.route.isNotEmpty()) return 0
        if (CarState.route.size < 2 || CarState.nav == null || r.width() < 560) return 0
        // 24/11: minimizado = aba fina (coluna do Android Auto + 48 dp).
        val dens = context.resources.displayMetrics.density
        // 01/12: minimizado, a aba só fica larga com a coluna do Android Auto
        // na tela; quando os botões dele somem, recua para a tira fina.
        val col = width - r.right
        return if (CarState.stepsMin) (if (col > (40 * dens).toInt()) col else 0) + (48 * dens).toInt()
        else (width * 0.4f).toInt()
    }

    /** Borda direita do mapa (antes do painel ou da coluna do Android Auto). */
    private fun mapRight(r: Rect): Int {
        val p = panelW(r)
        return if (p > 0) width - p else r.right
    }

    private var lastPanel = -1
    private var lastMin = false

    /** Liga/desliga o painel e ajusta mapa, veículo e 3D aos 60%. */
    private fun syncPanel() {
        val r = visible ?: Rect(0, 0, width, height)
        val p = panelW(r)
        // 26/11 noite: a coluna do Android Auto (lupa, sair, +/-) aparece e
        // some: o painel acompanha (antes guardava o espaço dela sempre).
        val padR = max(0, width - r.right)
        if (p == lastPanel && CarState.stepsMin == lastMin && padR == lastPadR) return
        lastPanel = p
        lastMin = CarState.stepsMin
        lastPadR = padR
        overlay?.setPanel(p, padR, CarState.stepsMin)
        view3d?.let { v ->
            val lp = v.view.layoutParams as? FrameLayout.LayoutParams
            if (lp != null) {
                lp.width = if (p > 0) width - p else -1
                lp.gravity = android.view.Gravity.START
                v.view.layoutParams = lp
            }
            v.area = Rect(r.left, r.top, mapRight(r), r.bottom)
        }
        applyPadding()
        placeMeView()
    }

    /** O centro do mapa fica na área livre, mais para baixo (vê à frente). */
    /** Margens da câmera (esq., cima, dir., baixo) em pixels. */
    private var pad = doubleArrayOf(0.0, 0.0, 0.0, 0.0)

    private fun applyPadding() {
        val g = map ?: return
        val r = visible ?: Rect(0, 0, width, height)
        val extraTop = extraTop(r)
        pad = doubleArrayOf((r.left + extraLeft(r)).toDouble(), (r.top + extraTop).toDouble(),
            max(0, width - mapRight(r)).toDouble(), max(0, height - r.bottom).toDouble())
        runCatching {
            g.moveCamera(CameraUpdateFactory.newCameraPosition(
                CameraPosition.Builder(g.cameraPosition).padding(pad).build()))
        }
    }

    /** Seta do piloto (branca com borda azul), sempre apontando para cima. */
    private fun arrowBitmap(): Bitmap {
        val s = 72
        val b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        val path = Path().apply {
            moveTo(s / 2f, 4f); lineTo(s - 10f, s - 8f); lineTo(s / 2f, s * 0.70f); lineTo(10f, s - 8f); close()
        }
        c.drawPath(path, Paint().apply { color = Color.rgb(26, 115, 232); isAntiAlias = true })
        c.drawPath(path, Paint().apply {
            color = Color.WHITE; style = Paint.Style.STROKE; strokeWidth = 6f; isAntiAlias = true
        })
        return b
    }

    /** A imagem mandada pelo celular; sem ela, o emoji do tipo do veículo. */
    private fun myVehicle(png: ByteArray?): Bitmap {
        val b = png?.let { android.graphics.BitmapFactory.decodeByteArray(it, 0, it.size) }
            ?: return navArrowBitmap().let { a ->
                val px = carVehiclePx()
                if (px == a.width) a else Bitmap.createScaledBitmap(a, px, px, true)
            }
        // 26/11 noite: a imagem do celular tem muita margem transparente (a
        // moto ocupava ~40% do quadrado e ficava minúscula). Recorta a parte
        // desenhada e encaixa no quadrado, sem distorcer.
        val t = trimTransparent(b)
        val s = carVehiclePx()
        val k = s.toFloat() / maxOf(t.width, t.height)
        val w = maxOf(1, (t.width * k).toInt()); val h = maxOf(1, (t.height * k).toInt())
        val out = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(Bitmap.createScaledBitmap(t, w, h, true),
            (s - w) / 2f, (s - h) / 2f, Paint(Paint.FILTER_BITMAP_FLAG))
        return out
    }

    /** Corta as bordas transparentes (alfa < 16). */
    private fun trimTransparent(b: Bitmap): Bitmap {
        val w = b.width; val h = b.height
        val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h)
        var l = w; var t = h; var r = -1; var bo = -1
        for (y in 0 until h) for (x in 0 until w) {
            if ((px[y * w + x] ushr 24) >= 16) {
                if (x < l) l = x; if (x > r) r = x; if (y < t) t = y; if (y > bo) bo = y
            }
        }
        if (r < l || bo < t) return b
        return Bitmap.createBitmap(b, l, t, r - l + 1, bo - t + 1)
    }

    /** Sem a imagem do celular (ainda não chegou): seta de navegação
     *  comum, laranja com borda branca (12/11: a moto emoji não deve aparecer). */
    private fun navArrowBitmap(): Bitmap {
        val px = 72
        val b = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        val path = android.graphics.Path().apply {
            moveTo(px / 2f, 8f)
            lineTo(px - 12f, px - 10f)
            lineTo(px / 2f, px - 24f)
            lineTo(12f, px - 10f)
            close()
        }
        c.drawPath(path, Paint().apply {
            color = Color.argb(70, 0, 0, 0); isAntiAlias = true
            maskFilter = android.graphics.BlurMaskFilter(5f, android.graphics.BlurMaskFilter.Blur.NORMAL)
        })
        c.drawPath(path, Paint().apply { color = Color.rgb(255, 122, 26); isAntiAlias = true })
        c.drawPath(path, Paint().apply {
            color = Color.WHITE; style = Paint.Style.STROKE; strokeWidth = 5f
            strokeJoin = Paint.Join.ROUND; isAntiAlias = true
        })
        return b
    }
}

/** Cópia da figura para a tela do carro, já na memória de vídeo e CONFERIDA:
 *  lê de volta e compara com a original (28/12: o veículo aparecia com as
 *  metades trocadas ou em pontos). Não bateu em 3 tentativas ou Android
 *  antigo: cópia comum nova. */
fun screenBitmap(b: Bitmap): Bitmap {
    if (android.os.Build.VERSION.SDK_INT >= 26) {
        val want = pixelsOf(b)
        repeat(3) {
            val hw = runCatching { b.copy(Bitmap.Config.HARDWARE, false) }.getOrNull()
            val back = hw?.let { h -> runCatching { h.copy(Bitmap.Config.ARGB_8888, false) }.getOrNull() }
            if (hw != null && back != null && samePicture(want, pixelsOf(back))) return hw
            android.util.Log.w("UauGoCar", "Figura do carro saiu estragada: refazendo")
        }
    }
    return b.copy(Bitmap.Config.ARGB_8888, false) ?: b
}

private fun pixelsOf(b: Bitmap) = IntArray(b.width * b.height).also {
    b.getPixels(it, 0, b.width, 0, 0, b.width, b.height)
}

/** Iguais, com folga para arredondamento (até 1% dos pontos diferentes). */
private fun samePicture(a: IntArray, b: IntArray): Boolean {
    if (a.size != b.size) return false
    var bad = 0
    for (i in a.indices) {
        val x = a[i]; val y = b[i]
        val ax = x ushr 24; val ay = y ushr 24
        if (Math.abs(ax - ay) > 8) { bad++; continue }
        if (ax < 128) continue // quase transparente: a cor arredonda muito
        if (Math.abs((x shr 16 and 255) - (y shr 16 and 255)) > 12 ||
            Math.abs((x shr 8 and 255) - (y shr 8 and 255)) > 12 ||
            Math.abs((x and 255) - (y and 255)) > 12) bad++
    }
    return bad <= a.size / 100
}

/** Ícone desenhado pelo UauGo sobre o mapa do carro (26/11). A posição na
 *  tela vem da projeção do próprio mapa. */
class CarPin(val view: android.widget.ImageView, var position: LatLng,
             private val ax: Float, private val ay: Float) {
    var isVisible = true
    private var shown: Bitmap? = null
    fun setIcon(b: Bitmap, renew: Boolean = false) {
        if (renew || shown !== b) view.setImageBitmap(screenBitmap(b))
        shown = b
        val lp = view.layoutParams
        if (lp != null && (lp.width != b.width || lp.height != b.height)) {
            lp.width = b.width; lp.height = b.height; view.layoutParams = lp
        }
    }
    fun remove() { (view.parent as? android.view.ViewGroup)?.removeView(view) }
    fun place(p: android.graphics.PointF) {
        val lp = view.layoutParams
        view.translationX = p.x - lp.width * ax
        view.translationY = p.y - lp.height * ay
    }
}
