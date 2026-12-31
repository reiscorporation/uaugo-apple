// ============================================================================
// CarBridge.kt — Ponte entre a navegação (Flutter) e a tela do carro
//
// O que faz: O celular continua sendo o "cérebro" (rota, alertas, voz). O
//   Dart manda para cá, pelo canal "uaugo/car", a próxima manobra, a chegada,
//   a rota e a posição; a tela do Android Auto (UauGoCarAppService.kt) lê
//   daqui. Os botões do carro (radar, perigo, encerrar) voltam para o Dart.
// Quem usa: MainActivity; lib/services/car_service.dart.
// ============================================================================

package helpaitech.comboio

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Estado da navegação mostrado no carro (lido pela tela do Android Auto). */
object CarState {
    data class Nav(
        val text: String,       // "Vire à direita na Rua X"
        val maneuver: String,   // "turn-right", "roundabout-left"... ("" = seguir)
        val meters: Double,     // até a manobra
        val remainingM: Double, // até o destino
        val etaMillis: Long,    // hora de chegada
        val alert: String?,     // "📸 80 em 450 m"
        val nextStop: String? = null, // "Próxima parada em 10,9 km ~ 16 min"
        val nextStopShort: String? = null,
    )

    @Volatile var nav: Nav? = null
    /** Próximas manobras (manobra, texto, metros), a 1ª é a atual (23/11). */
    @Volatile var steps: List<Triple<String, String, Int>> = emptyList()
    @Volatile var route: List<DoubleArray> = emptyList() // [lat, lng]
    /** Trechos da rota com trânsito: nível (0–2) e pontos [lat, lng]. */
    @Volatile var traffic: List<Pair<Int, List<DoubleArray>>> = emptyList()
    /** Radares (1–3) e postos policiais (4) perto: [lat, lng, tipo]. */
    @Volatile var pois: List<DoubleArray> = emptyList()
    /** Alertas da comunidade perto do piloto (mine = marcado por ele). */
    /** Colegas do comboio no mapa do carro (nome, posição). */
    data class Member(val name: String, val lat: Double, val lng: Double,
                      val color: Int = android.graphics.Color.rgb(255, 122, 26), val stale: Boolean = false)
    @Volatile var members: List<Member> = emptyList()
    /** Visão COMBOIO (todos do grupo na tela) ou SOLO (segue o piloto). */
    @Volatile var convoyView = false
    /** Capitão, ferrolho ou líder: "Pilotos do grupo" nos pedidos (08/12). */
    @Volatile var watchGroup = false
    /** Minimapa da expedição ligado no celular (08/12). */
    @Volatile var miniMap = false
    /** Ícones dos colegas (nome -> desenho do celular: foto ou veículo na cor). */
    @Volatile var memberIcons: Map<String, android.graphics.Bitmap> = emptyMap()

    data class Hazard(val id: String, val lat: Double, val lng: Double,
                      val emoji: String, val label: String, val mine: Boolean)
    @Volatile var hazards: List<Hazard> = emptyList()
    /** Em expedição: botões de SOS e pedidos, e a faixa do grupo (SOS, pedido). */
    @Volatile var groupOn = false
    @Volatile var groupText: String? = null
    @Volatile var groupAction: String? = null
    @Volatile var groupUrgent = false
    /** SOS tocado uma vez: o próximo toque em até 3 s envia. */
    @Volatile var sosArmed = false
    /** 24/11: próximos passos minimizados na tela do carro (só a aba fina). */
    @Volatile var stepsMin = false
    @Volatile var lat = 0.0
    @Volatile var lng = 0.0
    @Volatile var bearing = 0.0
    @Volatile var hasPosition = false
    /** O celular diz que está seguindo a rota (não saiu dela): o carro põe o
     *  veículo na linha azul mesmo com o GPS mais longe (15/11). */
    @Volatile var onRoute = false
    @Volatile var speedKmh = 0
    @Volatile var limitKmh = 0
    /** 24/11: acima do limite da via (velocímetro vermelho) e acima do
     *  limite do radar à frente (faixa pisca vermelho/amarelo). */
    @Volatile var speedOver = false
    @Volatile var radarOver = false
    /** Noite pela regra do celular (pôr do sol / opção do app). */
    @Volatile var appDark = false
    /** Contagem do radar ("📸 80 em 450 m") e faixa amarela de aviso. */
    @Volatile var alert: String? = null
    @Volatile var banner: String? = null
    /** Pergunta do celular para a tela do carro: (título, texto). A tela do
     *  carro abre quando houver uma ([askSink] ou ao montar). */
    @Volatile var pendingAsk: Ask? = null
    /** Pergunta sim/não: o código de cada resposta volta ao celular. */
    data class Ask(val title: String, val text: String, val yes: String, val no: String,
                   val yesLabel: String?, val noLabel: String?)
    /** Fechar a pergunta/opções abertas (o celular desistiu: passou o tempo). */
    @Volatile var closeAskSink: (() -> Unit)? = null

    /** Fecha a lista de alertas do carro (o alerta falado foi marcado). */
    @Volatile var closeAlertsSink: (() -> Unit)? = null
    /** Opções de velocidade pedidas pelo celular (toque na faixa amarela). */
    @Volatile var speedEditSink: ((SpeedEdit) -> Unit)? = null
    @Volatile var tollEditSink: ((TollEdit) -> Unit)? = null
    @Volatile var askSink: ((Ask) -> Unit)? = null
    /** Lugares achados pela busca por voz (01/12): (título, [(nome, info)]).
     *  Antes só a voz falava; a tela do carro não mostrava as opções. */
    /** [pick]: prefixo da resposta ("foundpick:N"; "arrivepick:N" = entrada do shopping...). */
    data class Found(val title: String, val items: List<Pair<String, String>>, val pick: String = "foundpick")
    @Volatile var foundSink: ((Found) -> Unit)? = null
    /** Resumo da viagem (06/12): título, linhas (rótulo, valor) e paradas (nome, info). */
    data class Summary(val title: String, val rows: List<Pair<String, String>>, val stops: List<Pair<String, String>>)
    @Volatile var summarySink: ((Summary) -> Unit)? = null
    /** Configurações do celular mostradas no ⚙ do carro (por seção). */
    data class CfgItem(val key: String, val title: String, val on: Boolean, val sub: String)
    data class CfgSection(val title: String, val items: List<CfgItem>)
    @Volatile var cfg: List<CfgSection> = emptyList()
    /** Veículo elétrico ou plug-in: eletropostos no carro. */
    @Volatile var ev = false
    /** 08/12 (Play, "Visual info on phone"): sem conta no celular não há
     *  alertas no carro (antes o botão pedia para entrar no celular). */
    @Volatile var account = true
    /** Nomes de lugares no mapa do carro (opção do usuário). */
    @Volatile var placeNames = true
    /** Emoji do veículo do piloto (🏍️ / 🚗 / 🚚). */
    @Volatile var vehicle = "🏍️"
    /** Textos da tela do carro em inglês (idioma do app, vem do celular). */
    @Volatile var en = java.util.Locale.getDefault().language.let { it != "pt" && it != "es" }
    /** Textos da tela do carro em espanhol (17/11). */
    @Volatile var es = java.util.Locale.getDefault().language == "es"
    /** Zoom escolhido pelo motorista nos botões +/− do carro (passos). */
    @Volatile var zoomOffset = 0f
    /** Destinos para escolher no carro: (nome, lat, lng). */
    @Volatile var destinations: List<Triple<String, Double, Double>> = emptyList()
    /** Comboios da pessoa para entrar pelo carro: (código, nome), 09/12. */
    @Volatile var expeditions: List<Pair<String, String>> = emptyList()
    /** Resultado da busca feita no carro: (id, nome, endereço). */
    @Volatile var searchResults: List<Triple<String, String, String>> = emptyList()
    @Volatile var searching = false
    /** Tela de busca aberta no carro (atualiza ao chegar o resultado). */
    @Volatile var onSearchResults: (() -> Unit)? = null
    /** Destino falado: a tela de busca aberta procura esse texto. */
    @Volatile var onVoiceSearch: ((String) -> Unit)? = null
    /** Pedidos do carro que chegaram antes de o app (Dart) estar pronto. */
    val pending = java.util.concurrent.ConcurrentLinkedQueue<String>()
    @Volatile var dartReady = false
    /** Bússola do carro: norte sempre para cima (sem inclinar o mapa). */
    @Volatile var northUp = false
    /** Tamanho do veículo no mapa do carro: 0 = P, 1 = M, 2 = G (11/12). */
    @Volatile var vehicleSize = 1

    /** Contato de emergência (Configurações do celular), para o SOS do carro. */
    @Volatile var emergencyName: String? = null
    @Volatile var emergencyPhone: String? = null
    /** Números do SOS do país atual (número, nome), do servidor pelo Dart. */
    @Volatile var emergencyNumbers: List<Pair<String, String>> = emptyList()
    /** Estrada em 3D no carro: 0 = só mapa, 1 = nas saídas, 2 = sempre. */
    @Volatile var mode3d = 0
    /** Celular sem internet (26/11): o mapa do Google sai e fica a estrada
     *  da rota desenhada pelo UauGo, com o aviso "Sem internet".
     *  01/12: o carro ficava em "Sem internet" com o celular navegando
     *  normal: o aviso vinha só do teste do Dart, que podia ficar preso
     *  (mapa fechado ou celular travado: o teste para e o último "sem
     *  internet" fica valendo; ou a cópia do app em segundo plano, com a
     *  rede limitada pelo Android, dizia "sem" e a da tela não desmentia).
     *  Agora só vale se o próprio Android também disser que a rede não tem
     *  internet ([netValidated]). */
    val offline: Boolean get() = dartOffline && !netValidated
    /** O teste do celular (Dart, a cada 10 s) diz que está sem internet. */
    @Volatile var dartOffline = false
    /** Sem internet, mas com o mapa do estado baixado: o fundo continua. */
    @Volatile var offlineMap = false
    /** O Android diz que a rede do celular tem internet (rede validada). */
    @Volatile var netValidated = false
    private var netWatching = false

    /** Acompanha a rede do celular pelo Android (uma vez só no app). */
    fun watchNetwork(ctx: android.content.Context) {
        if (netWatching || android.os.Build.VERSION.SDK_INT < 24) return
        val cm = ctx.getSystemService(android.content.Context.CONNECTIVITY_SERVICE)
            as? android.net.ConnectivityManager ?: return
        netWatching = true
        fun set(v: Boolean) {
            if (v == netValidated) return
            netValidated = v
            changed()
        }
        runCatching {
            set(cm.getNetworkCapabilities(cm.activeNetwork)
                ?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true)
            cm.registerDefaultNetworkCallback(object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(n: android.net.Network, c: android.net.NetworkCapabilities) =
                    set(c.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED))
                override fun onLost(n: android.net.Network) = set(false)
            })
        }.onFailure { netWatching = false }
    }
    /** Imagem do veículo (PNG), a mesma do mapa do celular. */
    @Volatile var vehicleImage: ByteArray? = null
    /** Cena 3D: último comando de cada tipo ("sim3d.update" -> js) e quem executa. */
    val sim3dLast = java.util.concurrent.ConcurrentHashMap<String, String>()
    @Volatile var sim3dSink: ((String) -> Unit)? = null

    /** A tela do carro está aberta (o Dart mantém o GPS e a voz). */
    @Volatile var connected = false

    /** Hora do último envio do celular (Dart). Sem envio recente, a tela do
     *  carro usa o GPS direto (CarLocation) para o mapa e a velocidade. */
    @Volatile var lastDartUpdate = 0L

    /** Ponto da rota mais perto de (lat, lng), se estiver a até [maxM]
     *  metros dela; senão null. O GPS nativo (quando o celular atrasa)
     *  usa isto para o veículo não sair da linha azul (14/11). */
    fun snapToRoute(lat: Double, lng: Double, maxM: Double = 100.0): DoubleArray? {
        val pts = route
        if (pts.size < 2) return null
        val k = Math.cos(Math.toRadians(lat))
        var best: DoubleArray? = null
        var bestD = maxM * maxM
        for (i in 0 until pts.size - 1) {
            val ax = (pts[i][1] - lng) * 111320.0 * k
            val ay = (pts[i][0] - lat) * 111320.0
            val bx = (pts[i + 1][1] - lng) * 111320.0 * k
            val by = (pts[i + 1][0] - lat) * 111320.0
            val dx = bx - ax
            val dy = by - ay
            val len2 = dx * dx + dy * dy
            val t = if (len2 == 0.0) 0.0 else (-(ax * dx + ay * dy) / len2).coerceIn(0.0, 1.0)
            val px = ax + t * dx
            val py = ay + t * dy
            val d = px * px + py * py
            if (d < bestD) {
                bestD = d
                best = doubleArrayOf(pts[i][0] + t * (pts[i + 1][0] - pts[i][0]),
                    pts[i][1] + t * (pts[i + 1][1] - pts[i][1]))
            }
        }
        return best
    }

    /** Aviso curto na tela do carro ("Alerta de radar enviado"). */
    var toastSink: ((String) -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private val listeners = mutableSetOf<() -> Unit>()

    /** Botão do carro -> Dart ("radar", "hazard", "stop"). */
    var actionSink: ((String) -> Unit)? = null
    // 23/11: uma lista, não um só: o app pode ter duas cópias do Flutter (a do
    // celular e a que atende o carro em segundo plano). Com um só, o aviso
    // "carro desligou" ia para a última e a tela do celular ficava presa em
    // "UauGo está na tela do carro".
    val connectedSinks = java.util.concurrent.CopyOnWriteArrayList<(Boolean) -> Unit>()

    /** 08/12: o UauGo está APARECENDO na tela do carro (não só conectado).
     *  Saiu para outro app ou para a tela do carro: a trava do celular solta. */
    @Volatile var visible = false
    /** Sessão do carro aberta: o microfone do carro (CarAudioRecord) sai dela. */
    @Volatile var carContext: androidx.car.app.CarContext? = null
    val visibleSinks = java.util.concurrent.CopyOnWriteArrayList<(Boolean) -> Unit>()

    fun updateVisible(on: Boolean) {
        visible = on
        main.post { visibleSinks.forEach { s -> runCatching { s(on) } } }
    }

    fun listen(l: () -> Unit) = synchronized(listeners) { listeners.add(l) }
    fun unlisten(l: () -> Unit) = synchronized(listeners) { listeners.remove(l) }

    fun changed() = main.post {
        val copy = synchronized(listeners) { listeners.toList() }
        copy.forEach { it() }
    }

    fun updateConnected(on: Boolean) {
        connected = on
        main.post { connectedSinks.forEach { s -> runCatching { s(on) } } }
    }
}

class CarBridge(messenger: BinaryMessenger, private val ctx: android.content.Context) {
    private val channel = MethodChannel(messenger, "uaugo/car")

    init {
        CarState.watchNetwork(ctx)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val a = call.arguments as? Map<*, *>
                    if (a != null) {
                        CarState.lat = (a["lat"] as? Number)?.toDouble() ?: CarState.lat
                        CarState.lng = (a["lng"] as? Number)?.toDouble() ?: CarState.lng
                        CarState.bearing = (a["bearing"] as? Number)?.toDouble() ?: CarState.bearing
                        CarState.speedKmh = (a["speedKmh"] as? Number)?.toInt() ?: 0
                        CarState.limitKmh = (a["limitKmh"] as? Number)?.toInt() ?: 0
                        CarState.speedOver = a["speedOver"] as? Boolean ?: false
                        CarState.radarOver = a["radarOver"] as? Boolean ?: false
                        CarState.appDark = a["dark"] as? Boolean ?: false
                        CarState.hasPosition = true
                        CarState.lastDartUpdate = System.currentTimeMillis()
                        CarState.alert = a["alert"] as? String
                        CarState.banner = a["banner"] as? String
                        (a["vehicle"] as? String)?.let { CarState.vehicle = it }
                        (a["lang"] as? String)?.let { CarState.en = it == "en"; CarState.es = it == "es" }
                        (a["placeNames"] as? Boolean)?.let { CarState.placeNames = it }
                        (a["convoy"] as? Boolean)?.let { CarState.convoyView = it }
                        CarState.onRoute = a["onRoute"] == true
                        (a["ev"] as? Boolean)?.let { CarState.ev = it }
                        (a["account"] as? Boolean)?.let { CarState.account = it }
                        (a["watch"] as? Boolean)?.let { CarState.watchGroup = it }
                        (a["mini"] as? Boolean)?.let { CarState.miniMap = it }
                        (a["cfg"] as? List<*>)?.let { l ->
                            CarState.cfg = l.mapNotNull { sec ->
                                val m = sec as? Map<*, *> ?: return@mapNotNull null
                                CarState.CfgSection(m["t"] as? String ?: "",
                                    (m["i"] as? List<*>).orEmpty().mapNotNull { it2 ->
                                        val i = it2 as? Map<*, *> ?: return@mapNotNull null
                                        CarState.CfgItem(i["k"] as? String ?: return@mapNotNull null,
                                            i["t"] as? String ?: "", i["v"] == true, i["s"] as? String ?: "")
                                    })
                            }
                        }
                        CarState.steps = (a["steps"] as? List<*>).orEmpty().mapNotNull { st ->
                            val l = st as? List<*> ?: return@mapNotNull null
                            Triple(l.getOrNull(0) as? String ?: "", l.getOrNull(1) as? String ?: "",
                                (l.getOrNull(2) as? Number)?.toInt() ?: 0)
                        }
                        val text = a["text"] as? String
                        CarState.nav = if (text == null) null else CarState.Nav(
                            text = text,
                            maneuver = a["maneuver"] as? String ?: "",
                            meters = (a["meters"] as? Number)?.toDouble() ?: 0.0,
                            remainingM = (a["remainingM"] as? Number)?.toDouble() ?: 0.0,
                            etaMillis = (a["eta"] as? Number)?.toLong() ?: 0L,
                            alert = a["alert"] as? String,
                            nextStop = a["nextStop"] as? String,
                            nextStopShort = a["nextStopShort"] as? String,
                        )
                        CarState.changed()
                    }
                    result.success(null)
                }
                "route" -> {
                    val flat = (call.arguments as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }
                        ?: emptyList()
                    CarState.route = flat.chunked(2).filter { it.size == 2 }
                        .map { doubleArrayOf(it[0], it[1]) }
                    CarState.changed()
                    result.success(null)
                }
                "traffic" -> {
                    val f = (call.arguments as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }
                        ?: emptyList()
                    val runs = ArrayList<Pair<Int, List<DoubleArray>>>()
                    var i = 0
                    while (i + 1 < f.size) {
                        val n = f[i + 1].toInt()
                        val end = i + 2 + n * 2
                        if (end > f.size) break
                        runs.add(f[i].toInt() to (0 until n).map {
                            doubleArrayOf(f[i + 2 + it * 2], f[i + 3 + it * 2])
                        })
                        i = end
                    }
                    CarState.traffic = runs
                    CarState.changed()
                    result.success(null)
                }
                "clear" -> {
                    CarState.nav = null
                    CarState.route = emptyList()
                    CarState.traffic = emptyList()
                    CarState.changed()
                    result.success(null)
                }
                "visible" -> result.success(CarState.connected && CarState.visible)
                "connected" -> {
                    result.success(CarState.connected)
                    // O app acabou de subir: entrega o que o carro já pediu.
                    CarState.dartReady = true
                    Handler(Looper.getMainLooper()).post {
                        while (true) {
                            val a = CarState.pending.poll() ?: break
                            channel.invokeMethod("action", a)
                        }
                    }
                }
                "searchResults" -> {
                    val l = call.arguments as? List<*> ?: emptyList<Any>()
                    CarState.searchResults = l.mapNotNull { e ->
                        val m = e as? Map<*, *> ?: return@mapNotNull null
                        Triple(m["id"] as? String ?: return@mapNotNull null,
                            m["n"] as? String ?: "", m["s"] as? String ?: "")
                    }
                    CarState.searching = false
                    CarState.onSearchResults?.invoke()
                    result.success(null)
                }
                "voiceSearch" -> {
                    (call.arguments as? String)?.let { CarState.onVoiceSearch?.invoke(it) }
                    result.success(null)
                }
                "destinations" -> {
                    val l = call.arguments as? List<*> ?: emptyList<Any>()
                    CarState.destinations = l.mapNotNull { e ->
                        val m = e as? Map<*, *> ?: return@mapNotNull null
                        val n = m["n"] as? String ?: return@mapNotNull null
                        val la = (m["la"] as? Number)?.toDouble() ?: return@mapNotNull null
                        val lo = (m["lo"] as? Number)?.toDouble() ?: return@mapNotNull null
                        Triple(n, la, lo)
                    }
                    result.success(null)
                }
                "expeditions" -> {
                    val l = call.arguments as? List<*> ?: emptyList<Any>()
                    CarState.expeditions = l.mapNotNull { e ->
                        val m = e as? Map<*, *> ?: return@mapNotNull null
                        val c = m["c"] as? String ?: return@mapNotNull null
                        Pair(c, (m["n"] as? String) ?: c)
                    }
                    result.success(null)
                }
                "emergency" -> {
                    val m = call.arguments as? Map<*, *>
                    CarState.emergencyName = m?.get("name") as? String
                    CarState.emergencyPhone = m?.get("phone") as? String
                    CarState.emergencyNumbers = (m?.get("numbers") as? List<*>).orEmpty().mapNotNull {
                        val l = it as? List<*>
                        val n = l?.getOrNull(0) as? String ?: return@mapNotNull null
                        n to (l.getOrNull(1) as? String ?: "")
                    }
                    result.success(null)
                }
                // 01/12: o teste de internet do Dart falha com o celular
                // travado (Android limita a rede do app em segundo plano) e
                // o 3D do carro parava; o Dart pergunta ao Android também.
                "netValidated" -> {
                    CarState.watchNetwork(ctx)
                    result.success(if (android.os.Build.VERSION.SDK_INT >= 24) CarState.netValidated else null)
                }
                "offlineMap" -> {
                    CarState.offlineMap = call.arguments == true
                    CarState.changed()
                    result.success(null)
                }
                "offline" -> {
                    CarState.dartOffline = call.arguments == true
                    CarState.changed()
                    result.success(null)
                }
                "mode3d" -> {
                    (call.arguments as? Int)?.let { CarState.mode3d = it }
                    CarState.changed()
                    result.success(null)
                }
                "vehicleImage" -> {
                    CarState.vehicleImage = call.arguments as? ByteArray
                    CarState.changed()
                    result.success(null)
                }
                "sim3d" -> {
                    // Comando da cena 3D (a mesma do celular).
                    val js = call.arguments as? String
                    if (js != null) {
                        CarState.sim3dLast[js.substringBefore('(')] = js
                        CarState.sim3dSink?.invoke(js)
                    }
                    result.success(null)
                }
                "pois" -> {
                    // Pins de radares e postos policiais: [lat, lng, tipo, ...].
                    val flat = (call.arguments as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }
                        ?: emptyList()
                    CarState.pois = flat.chunked(3).filter { it.size == 3 }
                        .map { doubleArrayOf(it[0], it[1], it[2]) }
                    CarState.changed()
                    result.success(null)
                }
                "hazards" -> {
                    // Alertas: [id, lat, lng, emoji, nome, meu, ...].
                    CarState.hazards = (call.arguments as? List<*>).orEmpty().chunked(6)
                        .filter { it.size == 6 }
                        .map {
                            CarState.Hazard(it[0] as String, (it[1] as Number).toDouble(),
                                (it[2] as Number).toDouble(), it[3] as String,
                                it[4] as String, it[5] == true)
                        }
                    CarState.changed()
                    result.success(null)
                }
                "members" -> {
                    // 08/12: [nome, lat, lng, cor, sem sinal] (cor e sinal: minimapa).
                    CarState.members = (call.arguments as? List<*>).orEmpty().chunked(5)
                        .filter { it.size == 5 }
                        .map { CarState.Member(it[0] as String, (it[1] as Number).toDouble(), (it[2] as Number).toDouble(),
                            (it[3] as Number).toInt() or (0xFF shl 24), it[4] == true) }
                    CarState.changed()
                    result.success(null)
                }
                "memberIcons" -> {
                    val m = call.arguments as? Map<*, *>
                    CarState.memberIcons = m.orEmpty().mapNotNull { (k, v) ->
                        val b = v as? ByteArray ?: return@mapNotNull null
                        val raw = android.graphics.BitmapFactory.decodeByteArray(b, 0, b.size) ?: return@mapNotNull null
                        // 15/12: acompanha o tamanho P/M/G do nosso veículo
                        // (no P não encolhe demais, senão o nome some).
                        val k2 = (carVehiclePx() / CAR_VEHICLE_PX.toFloat()).coerceIn(0.8f, 1.3f)
                        val bmp = if (k2 == 1f) raw else android.graphics.Bitmap.createScaledBitmap(
                            raw, (raw.width * k2).toInt(), (raw.height * k2).toInt(), true)
                        (k as? String ?: return@mapNotNull null) to bmp
                    }.toMap()
                    CarState.changed()
                    result.success(null)
                }
                "group" -> {
                    val a = call.arguments as? Map<*, *>
                    CarState.groupOn = a?.get("on") == true
                    CarState.groupText = a?.get("text") as? String
                    CarState.groupAction = a?.get("action") as? String
                    CarState.groupUrgent = a?.get("urgent") == true
                    CarState.changed()
                    result.success(null)
                }
                "carLayout" -> {
                    // 15/12: câmera e margens do carro vindas do servidor.
                    val json = call.arguments as? String
                    if (json != null) {
                        CarLayout.save(ctx, json)
                        android.os.Handler(android.os.Looper.getMainLooper()).post { CarLayout.onChanged?.invoke() }
                    }
                    result.success(null)
                }
                "mapStyle" -> {
                    // 08/12: estilo do mapa próprio (o do celular) para o carro.
                    val m = call.arguments as? Map<*, *>
                    val day = m?.get("day") as? String
                    val night = m?.get("night") as? String
                    if (day != null && night != null) {
                        CarMapStyle.save(ctx, day, night)
                        CarState.changed()
                    }
                    result.success(null)
                }
                "clearNav" -> {
                    // Navegação encerrada: some a manobra e a rota da tela do carro.
                    CarState.nav = null
                    CarState.route = emptyList()
                    CarState.changed()
                    result.success(null)
                }
                "tollEdit" -> {
                    val m = call.arguments as? Map<*, *>
                    val q = TollEdit(m?.get("title") as? String ?: "",
                        (m?.get("cents") as? Number)?.toInt() ?: 0)
                    CarState.tollEditSink?.let { s -> Handler(Looper.getMainLooper()).post { s(q) } }
                    result.success(null)
                }
                "speedEdit" -> {
                    val m = call.arguments as? Map<*, *>
                    val q = SpeedEdit(m?.get("title") as? String ?: "",
                        (m?.get("current") as? Number)?.toInt(), m?.get("radar") == true)
                    CarState.speedEditSink?.let { s -> Handler(Looper.getMainLooper()).post { s(q) } }
                    result.success(null)
                }
                "ask" -> {
                    val m = call.arguments as? Map<*, *>
                    val q = CarState.Ask(m?.get("title") as? String ?: "", m?.get("text") as? String ?: "",
                        m?.get("yes") as? String ?: "resume:yes", m?.get("no") as? String ?: "resume:no",
                        m?.get("yesLabel") as? String, m?.get("noLabel") as? String)
                    CarState.pendingAsk = q
                    CarState.askSink?.let { s -> Handler(Looper.getMainLooper()).post { s(q) } }
                    result.success(null)
                }
                "found" -> {
                    val m = call.arguments as? Map<*, *>
                    val l = (m?.get("items") as? List<*>).orEmpty().mapNotNull { e ->
                        val x = e as? Map<*, *> ?: return@mapNotNull null
                        Pair(x["n"] as? String ?: return@mapNotNull null, x["s"] as? String ?: "")
                    }
                    val q = CarState.Found(m?.get("title") as? String ?: "", l, m?.get("pick") as? String ?: "foundpick")
                    if (l.isNotEmpty()) CarState.foundSink?.let { s -> Handler(Looper.getMainLooper()).post { s(q) } }
                    result.success(null)
                }
                "summary" -> {
                    val m = call.arguments as? Map<*, *>
                    fun pairs(k: String, a: String, b: String) = (m?.get(k) as? List<*>).orEmpty().mapNotNull { e ->
                        val x = e as? Map<*, *> ?: return@mapNotNull null
                        Pair(x[a] as? String ?: return@mapNotNull null, x[b] as? String ?: "")
                    }
                    val q = CarState.Summary(m?.get("title") as? String ?: "", pairs("rows", "l", "v"), pairs("stops", "n", "s"))
                    CarState.summarySink?.let { s -> Handler(Looper.getMainLooper()).post { s(q) } }
                    result.success(null)
                }
                "closeAsk" -> {
                    CarState.pendingAsk = null
                    CarState.closeAskSink?.let { s -> Handler(Looper.getMainLooper()).post { s() } }
                    result.success(null)
                }
                "closeAlerts" -> {
                    CarState.closeAlertsSink?.let { s -> Handler(Looper.getMainLooper()).post { s() } }
                    result.success(null)
                }
                // Resposta falada fora da orientação de trajeto: canal do
                // assistente (01/12, aviso da Play). Volta quando termina.
                "assistSpeak" -> {
                    val m = call.arguments as? Map<*, *>
                    AssistVoice.speak(ctx, m?.get("text") as? String ?: "", m?.get("lang") as? String ?: "pt-BR",
                        m?.get("voice") as? String, (m?.get("rate") as? Number)?.toFloat() ?: 0.5f) { ok ->
                        result.success(ok)
                    }
                }
                "assistStop" -> { AssistVoice.stop(); result.success(null) }
                // Voz do celular (flutter_tts): foco no canal de navegação.
                "navFocus" -> {
                    if (call.arguments == true) NavAudioFocus.request(ctx) else NavAudioFocus.abandon(ctx)
                    result.success(null)
                }
                "toast" -> {
                    val t = call.arguments as? String
                    if (t != null) CarState.toastSink?.let { s -> Handler(Looper.getMainLooper()).post { s(t) } }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        CarState.actionSink = { a ->
            if (CarState.dartReady) channel.invokeMethod("action", a) else CarState.pending.add(a)
        }
        CarState.connectedSinks.add { on -> channel.invokeMethod("connected", on) }
        CarState.visibleSinks.add { on -> channel.invokeMethod("visible", on) }
    }
}

/** Pedido de confirmar/corrigir velocidade na tela do carro. */
data class SpeedEdit(val title: String, val current: Int?, val radar: Boolean)
data class TollEdit(val title: String, val currentCents: Int)
