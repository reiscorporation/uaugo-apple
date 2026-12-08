// Minimapa da expedição na tela do carro (08/12, pedido do Ricardo): a rota
// inteira, como no mapa de corrida dos jogos, com um pontinho por piloto.
// Tocar num pontinho mostra o nome por 4 s. Igual ao do celular
// (lib/widgets/expedition_minimap.dart).
package helpaitech.comboio

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.View

class CarExpMiniMap(ctx: Context) : View(ctx) {
    private val d = ctx.resources.displayMetrics.density
    private var shown: String? = null
    private var shownUntil = 0L

    private val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(217, 15, 27, 45) }
    private val border = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeWidth = 1.5f * d; color = Color.argb(150, 255, 255, 255)
    }
    private val roadOut = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeWidth = 7f * d; color = Color.rgb(58, 42, 0)
        strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val road = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeWidth = 4f * d; color = Color.rgb(255, 212, 0)
        strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val xPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; color = Color.rgb(15, 27, 45); strokeCap = Paint.Cap.ROUND
    }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.BLACK; textSize = 13f * d; isFakeBoldText = true
    }

    private data class Dot(val id: String, val name: String, val lat: Double, val lng: Double,
                           val color: Int, val me: Boolean, val stale: Boolean)

    private fun dots(): List<Dot> {
        val out = CarState.members.mapIndexed { i, m ->
            Dot("m$i:${m.name}", m.name, m.lat, m.lng, m.color, false, m.stale)
        }.toMutableList()
        if (CarState.hasPosition) out.add(Dot("me", tx("You", "Você", "Tú"), CarState.lat, CarState.lng,
            Color.rgb(255, 122, 26), true, false))
        return out
    }

    /** Rota com no máximo ~300 pontos. */
    private var routeOf: List<DoubleArray>? = null
    private var simple: List<DoubleArray> = emptyList()
    private fun route(): List<DoubleArray> {
        val r = CarState.route
        if (r !== routeOf) {
            routeOf = r
            val step = maxOf(1, r.size / 300)
            simple = (r.indices step step).map { r[it] } + listOfNotNull(r.lastOrNull())
        }
        return simple
    }

    private class Frame(val minLat: Double, val minLng: Double, val k: Double, val scale: Double,
                        val ox: Double, val oy: Double) {
        fun x(lng: Double) = (ox + (lng - minLng) * k * scale).toFloat()
        fun y(lat: Double) = (oy - (lat - minLat) * scale).toFloat()
    }

    private fun frame(route: List<DoubleArray>, dots: List<Dot>): Frame {
        var s = 90.0; var n = -90.0; var w = 180.0; var e = -180.0
        fun add(la: Double, lo: Double) { s = minOf(s, la); n = maxOf(n, la); w = minOf(w, lo); e = maxOf(e, lo) }
        route.forEach { add(it[0], it[1]) }
        dots.forEach { add(it.lat, it.lng) }
        if (s > n) { s = 0.0; n = 0.0; w = 0.0; e = 0.0 }
        val k = Math.cos(Math.toRadians((s + n) / 2))
        val pad = 12.0 * d
        val spanX = maxOf((e - w) * k, 1e-5)
        val spanY = maxOf(n - s, 1e-5)
        val scale = minOf((width - 2 * pad) / spanX, (height - 2 * pad) / spanY)
        val ox = (width - spanX * scale) / 2
        val oy = (height - spanY * scale) / 2 + spanY * scale
        return Frame(s, w, k, scale, ox, oy)
    }

    /** Botão ✕ (08/12): canto de cima à direita, esconde o minimapa. */
    private fun closeX() = width - 15f * d
    private fun closeY() = 15f * d

    /** Toque (coordenadas da própria vista): true = tocou no ✕ (esconder);
     *  senão mostra o nome do pontinho mais perto. */
    fun tapAt(x: Float, y: Float): Boolean {
        if (Math.hypot((x - closeX()).toDouble(), (y - closeY()).toDouble()) < 24 * d) return true
        val ds = dots()
        val f = frame(route(), ds)
        val best = ds.minByOrNull { Math.hypot((f.x(it.lng) - x).toDouble(), (f.y(it.lat) - y).toDouble()) }
        val near = best != null &&
            Math.hypot((f.x(best.lng) - x).toDouble(), (f.y(best.lat) - y).toDouble()) < 26 * d
        shown = if (near) best!!.id else null
        shownUntil = android.os.SystemClock.uptimeMillis() + 4000
        invalidate()
        postDelayed({ invalidate() }, 4100)
        return false
    }

    override fun onDraw(c: Canvas) {
        val r = 12f * d
        c.drawRoundRect(RectF(0f, 0f, width.toFloat(), height.toFloat()), r, r, bg)
        c.drawRoundRect(RectF(0f, 0f, width.toFloat(), height.toFloat()), r, r, border)
        val rt = route()
        val ds = dots()
        val f = frame(rt, ds)
        if (rt.size >= 2) {
            val p = Path()
            p.moveTo(f.x(rt[0][1]), f.y(rt[0][0]))
            for (i in 1 until rt.size) p.lineTo(f.x(rt[i][1]), f.y(rt[i][0]))
            c.drawPath(p, roadOut)
            c.drawPath(p, road)
            // Chegada quadriculada.
            val ex = f.x(rt.last()[1]); val ey = f.y(rt.last()[0]); val h = 4f * d
            fill.color = Color.WHITE; c.drawRect(ex - h, ey - h, ex + h, ey + h, fill)
            fill.color = Color.BLACK; c.drawRect(ex - h, ey - h, ex, ey, fill); c.drawRect(ex, ey, ex + h, ey + h, fill)
        }
        val ordered = ds.filter { !it.me } + ds.filter { it.me }
        for (o in ordered) {
            val x = f.x(o.lng); val y = f.y(o.lat)
            val rad = (if (o.me) 6.5f else 5f) * d
            fill.color = Color.WHITE; c.drawCircle(x, y, rad + 1.8f * d, fill)
            fill.color = if (o.stale) Color.GRAY else o.color; c.drawCircle(x, y, rad, fill)
        }
        // ✕ para esconder.
        val cx = closeX(); val cy = closeY(); val cr = 10f * d
        fill.color = Color.argb(230, 255, 255, 255); c.drawCircle(cx, cy, cr, fill)
        xPaint.strokeWidth = 2.2f * d
        val k = 4f * d
        c.drawLine(cx - k, cy - k, cx + k, cy + k, xPaint)
        c.drawLine(cx - k, cy + k, cx + k, cy - k, xPaint)
        if (android.os.SystemClock.uptimeMillis() < shownUntil) {
            ordered.firstOrNull { it.id == shown }?.let { o ->
                val label = o.name.take(18)
                val tw = text.measureText(label)
                val th = text.textSize
                val x = (f.x(o.lng) - tw / 2 - 5 * d).coerceIn(2 * d, width - tw - 12 * d)
                var y = f.y(o.lat) - 12 * d - th - 6 * d
                if (y < 2 * d) y = f.y(o.lat) + 12 * d
                fill.color = Color.WHITE
                c.drawRoundRect(RectF(x, y, x + tw + 10 * d, y + th + 6 * d), 6 * d, 6 * d, fill)
                c.drawText(label, x + 5 * d, y + th, text)
            }
        }
    }
}
