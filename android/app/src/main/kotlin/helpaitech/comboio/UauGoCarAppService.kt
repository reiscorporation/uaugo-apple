// ============================================================================
// UauGoCarAppService.kt — Modo carro (Android Auto)
//
// O que faz: Tela de navegação na central do carro: próxima manobra (seta e
//   distância), chegada e distância que falta, botões (Radar, Perigo,
//   Encerrar) e o desenho do trajeto com a posição do piloto. Os dados vêm do
//   celular (CarState, alimentado pelo Dart). A rota é escolhida no celular
//   (ou por voz: "UauGo, ir para").
// Quem usa: o Android Auto (serviço declarado no AndroidManifest.xml).
// Onde mexer: Mapa: CarMapView.kt (Google Maps; MapRenderer é o desenho
//   simples de reserva). Ícones das manobras:
//   res/drawable/car_*.xml.
// ============================================================================

package helpaitech.comboio

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.view.Surface
import androidx.car.app.AppManager
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.CarToast
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.SurfaceCallback
import androidx.car.app.SurfaceContainer
import androidx.car.app.model.Action
import androidx.car.app.model.ActionStrip
import androidx.car.app.model.CarIcon
import androidx.car.app.model.DateTimeWithZone
import androidx.car.app.model.Distance
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.MessageTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.Destination
import androidx.car.app.navigation.model.Maneuver
import androidx.car.app.navigation.model.MessageInfo
import androidx.car.app.navigation.model.NavigationTemplate
import androidx.car.app.navigation.model.RoutingInfo
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.TravelEstimate
import androidx.car.app.validation.HostValidator
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import java.util.TimeZone
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin


/** Verde do cartão da manobra (o mesmo da barra do celular, 04/12). */
private const val NAV_GREEN = 0xFF1E6B3C.toInt()

class UauGoCarAppService : CarAppService() {
    // Teste (versão de depuração): aceita qualquer central. Na loja, só as
    // centrais conhecidas (lista do Google).
    override fun createHostValidator(): HostValidator =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
        }

    override fun onCreateSession(): Session = UauGoSession()
}

class UauGoSession : Session() {
    override fun onCreateScreen(intent: Intent): Screen {
        // Celular bloqueado e app fechado: liga o app sem tela para atender.
        UauGoEngine.ensureForCar(carContext)
        CarState.updateConnected(true)
        CarState.carContext = carContext
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            // 08/12 (Ricardo): saindo do UauGo no carro o celular ficava
            // travado; a trava vale só com o UauGo na tela do carro.
            override fun onStart(owner: LifecycleOwner) = CarState.updateVisible(true)
            override fun onStop(owner: LifecycleOwner) = CarState.updateVisible(false)
            override fun onDestroy(owner: LifecycleOwner) {
                CarState.updateVisible(false)
                CarState.updateConnected(false)
                if (CarState.carContext === carContext) CarState.carContext = null
            }
        })
        handleNavigate(intent)
        return NavScreen(carContext)
    }

    // Já aberto no carro e o motorista pede outro destino ao Assistente.
    override fun onNewIntent(intent: Intent) {
        // 31/12: uma pergunta ou lista aberta ("Continuar a rota?") ficava por
        // cima da rota nova; o pedido novo volta para o mapa.
        if (intent.action == CarContext.ACTION_NAVIGATE) {
            CarState.pendingAsk = null
            runCatching {
                carContext.getCarService(androidx.car.app.ScreenManager::class.java).popToRoot()
            }
        }
        handleNavigate(intent)
    }

    // Dia/noite do carro mudou: a tela refaz o modelo e troca o estilo do mapa.
    override fun onCarConfigurationChanged(newConfiguration: android.content.res.Configuration) {
        runCatching { carContext.getCarService(androidx.car.app.ScreenManager::class.java).top.invalidate() }
    }

    /** "Navegue até X" (Assistente/Gemini): manda o destino para o celular,
     *  que traça a rota e inicia sozinho (como o "UauGo, ir para"). */
    private fun handleNavigate(intent: Intent) {
        if (intent.action != CarContext.ACTION_NAVIGATE) return
        val geo = intent.dataString ?: return
        UauGoEngine.send(carContext, "navigate:$geo")
    }
}

/** Tela de navegação do carro. */
class NavScreen(ctx: CarContext) : Screen(ctx), SurfaceCallback {
    private val renderer = MapRenderer()
    // Mapa do Google na tela do carro; se não abrir, fica o desenho simples.
    private val carMap = CarMapView(ctx)

    init {
        CarState.northUp = ctx.getSharedPreferences("car", android.content.Context.MODE_PRIVATE)
            .getBoolean("northUp", false)
        CarState.vehicleSize = ctx.getSharedPreferences("car", android.content.Context.MODE_PRIVATE)
            .getInt("vehicleSize", 1)
        CarLayout.load(ctx)
        CarLayout.onChanged = { carMap.layoutChanged() }
        carMap.onMode = { setMode3d(it) }
        carMap.onPanChanged = { invalidate() }
        // Pergunta do celular (ex.: "Continuar a rota?") na tela do carro.
        CarState.askSink = { q -> showAsk(q) }
        CarState.closeAskSink = {
            if (screenManager.top is AskScreen || screenManager.top is SpeedEditScreen ||
                screenManager.top is FoundScreen) screenManager.popToRoot()
        }
        CarState.foundSink = { q ->
            if (screenManager.top is FoundScreen) screenManager.pop()
            screenManager.push(FoundScreen(carContext, q))
        }
        CarState.summarySink = { q ->
            if (screenManager.top is SummaryScreen) screenManager.pop()
            screenManager.push(SummaryScreen(carContext, q))
        }
        CarState.speedEditSink = { q -> screenManager.push(SpeedEditScreen(carContext, q)) }
        CarState.tollEditSink = { q -> screenManager.push(TollEditScreen(carContext, q)) }
        // Depois de a tela do mapa entrar (no init ela ainda não está na pilha).
        CarState.pendingAsk?.let { q ->
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ showAsk(q) }, 800)
        }
    }

    private fun showAsk(q: CarState.Ask) {
        CarState.pendingAsk = null
        if (screenManager.top is AskScreen) screenManager.pop()
        screenManager.push(AskScreen(carContext, q))
    }

    /** 0 = mapa, 2 = 3D sempre. Vale também no celular (11/11). */
    private fun setMode3d(m: Int) {
        CarState.mode3d = m
        CarState.actionSink?.invoke(if (m == 2) "view:3d" else "view:map")
        if (carMap.running) carMap.update()
        invalidate()
    }
    private var navigating = false

    /** Noite: a do carro OU a do celular (pôr do sol / opção do app). Muitos
     *  carros (ou o Android Auto em "sempre dia") não avisam a noite. */
    private fun isNight() = carContext.isDarkMode || CarState.appDark
    private val nav: NavigationManager = ctx.getCarService(NavigationManager::class.java)
    private val onChange: () -> Unit = {
        carMap.setDark(isNight())
        if (carMap.running) carMap.update() else renderer.draw()
        updateNavigationState()
        invalidate()
    }

    // GPS direto do celular: o mapa do carro abre onde o piloto está, com a
    // velocidade, mesmo sem o mapa aberto no celular. Quando o celular
    // (Dart) está mandando a posição, ela tem prioridade.
    private val gps = LocationListener { loc: Location ->
        if (System.currentTimeMillis() - CarState.lastDartUpdate < 3000) return@LocationListener
        // 02/12: leitura absurda (km de erro / altitude de avião): descarta.
        if (loc.accuracy > 5000f || (loc.hasAltitude() && loc.altitude > 9000.0 && loc.accuracy > 100f)) return@LocationListener
        // Navegando: em cima da rota (como a posição que o celular manda);
        // o GPS cru deixava o veículo ao lado da estrada (14/11).
        val snap = if (CarState.route.size >= 2) CarState.snapToRoute(loc.latitude, loc.longitude, 50.0) else null
        CarState.lat = snap?.get(0) ?: loc.latitude
        CarState.lng = snap?.get(1) ?: loc.longitude
        if (loc.hasBearing() && loc.speed > 1.5f) CarState.bearing = loc.bearing.toDouble()
        CarState.speedKmh = (loc.speed * 3.6f).toInt()
        // 28/12 (foto do Ricardo: 45 em vermelho numa via de 60): sem os
        // dados do celular, o vermelho e a placa ficavam os últimos que ele
        // mandou. O vermelho segue a velocidade de agora; a placa some
        // depois de 15 s (já pode ser outra via).
        if (System.currentTimeMillis() - CarState.lastDartUpdate > 15000) CarState.limitKmh = 0
        CarState.speedOver = CarState.limitKmh > 0 && CarState.speedKmh > CarState.limitKmh
        CarState.hasPosition = true
        CarState.changed()
    }

    private fun startGps() {
        val lm = carContext.getSystemService(android.content.Context.LOCATION_SERVICE) as LocationManager
        try {
            lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)?.let { gps.onLocationChanged(it) }
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, gps, Looper.getMainLooper())
        } catch (_: SecurityException) {
            // Sem permissão de localização: o mapa espera o celular.
        } catch (_: Exception) {}
    }

    private fun toast(t: String) = runCatching {
        CarToast.makeText(carContext, t, CarToast.LENGTH_LONG).show()
    }

    init {
        // 26/11: carro desligado/cabo puxado bem na hora de abrir a tela: o
        // Android Auto já foi embora e a chamada fechava o app inteiro
        // ("Accessed the car host after it became invalidated").
        runCatching { ctx.getCarService(AppManager::class.java).setSurfaceCallback(this) }
        startGps()
        CarState.toastSink = { t -> toast(t) }
        runCatching { nav.setNavigationManagerCallback(object : NavigationManagerCallback {
            // O carro pediu para parar (ex.: outro app de navegação começou).
            // Não é o motorista tocando em "Encerrar": o carro desligou ou outro
            // app pediu. A rota fica guardada e o celular pergunta ao voltar
            // (testador perdeu a rota ao descer no posto, 12/11).
            override fun onStopNavigation() {
                navigating = false
                CarState.actionSink?.invoke("carstop")
            }

            // "Test drive" do Android Auto (exigência da Play, 11/11): o
            // carro pede para simular a direção; o celular anda sozinho pela
            // rota (simulação), sem GPS de verdade.
            override fun onAutoDriveEnabled() {
                UauGoEngine.send(carContext, "autodrive")
            }
        }) }
        CarState.listen(onChange)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                CarState.unlisten(onChange)
                runCatching {
                    (carContext.getSystemService(android.content.Context.LOCATION_SERVICE) as LocationManager)
                        .removeUpdates(gps)
                }
                CarState.toastSink = null
                CarState.askSink = null
                CarState.closeAskSink = null
                CarState.speedEditSink = null
                CarState.tollEditSink = null
                carMap.stop()
                if (navigating) runCatching { nav.navigationEnded() }
            }
        })
    }

    /** Avisa o carro quando a navegação começa/termina (painel, foco). */
    private fun updateNavigationState() {
        val active = CarState.nav != null
        if (active != navigating) {
            navigating = active
            runCatching { if (active) nav.navigationStarted() else nav.navigationEnded() }
        }
        updateTripInfo()
    }

    private var lastTripAt = 0L

    /** Próxima manobra e chegada para o painel do carro (cluster) e o
     *  Android Auto (exigência da Play, 11/11). No máximo 1 vez por segundo. */
    private fun updateTripInfo() {
        val n = CarState.nav ?: return
        if (!navigating) return
        val now = android.os.SystemClock.uptimeMillis()
        if (now - lastTripAt < 1000) return
        lastTripAt = now
        runCatching {
            val tz = TimeZone.getDefault()
            val etaMs = if (n.etaMillis > 0) n.etaMillis else System.currentTimeMillis()
            val eta = DateTimeWithZone.create(etaMs, tz)
            val left = ((etaMs - System.currentTimeMillis()) / 1000).coerceAtLeast(0)
            val step = Step.Builder(n.text.ifBlank { tx("Continue", "Siga em frente") })
                .setManeuver(maneuverOf(n.maneuver))
                .build()
            val stepEst = TravelEstimate.Builder(distance(n.meters), eta).build()
            val destEst = TravelEstimate.Builder(distance(n.remainingM), eta)
                .setRemainingTimeSeconds(left).build()
            val dest = Destination.Builder()
                .setName(tx("Destination", "Destino")).build()
            nav.updateTrip(androidx.car.app.navigation.model.Trip.Builder()
                .addStep(step, stepEst)
                .addDestination(dest, destEst)
                .build())
        }.onFailure { android.util.Log.w("UauGoCar", "updateTrip: $it") }
    }

    private fun icon(res: Int) = CarIcon.Builder(IconCompat.createWithResource(carContext, res)).build()

    private fun maneuverOf(m: String): Maneuver {
        val (type, res) = when {
            m.startsWith("uturn") -> Maneuver.TYPE_U_TURN_LEFT to R.drawable.car_uturn
            m.startsWith("roundabout-left") -> Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW to R.drawable.car_turn_left
            m.startsWith("roundabout") -> Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW to R.drawable.car_turn_right
            m == "turn-sharp-left" -> Maneuver.TYPE_TURN_SHARP_LEFT to R.drawable.car_turn_left
            m == "turn-sharp-right" -> Maneuver.TYPE_TURN_SHARP_RIGHT to R.drawable.car_turn_right
            m == "turn-slight-left" -> Maneuver.TYPE_TURN_SLIGHT_LEFT to R.drawable.car_slight_left
            m == "turn-slight-right" -> Maneuver.TYPE_TURN_SLIGHT_RIGHT to R.drawable.car_slight_right
            m == "ramp-left" -> Maneuver.TYPE_ON_RAMP_SLIGHT_LEFT to R.drawable.car_slight_left
            m == "ramp-right" -> Maneuver.TYPE_ON_RAMP_SLIGHT_RIGHT to R.drawable.car_slight_right
            m == "fork-left" -> Maneuver.TYPE_FORK_LEFT to R.drawable.car_slight_left
            m == "fork-right" -> Maneuver.TYPE_FORK_RIGHT to R.drawable.car_slight_right
            m == "keep-left" -> Maneuver.TYPE_KEEP_LEFT to R.drawable.car_slight_left
            m == "keep-right" -> Maneuver.TYPE_KEEP_RIGHT to R.drawable.car_slight_right
            m == "merge" -> Maneuver.TYPE_MERGE_SIDE_UNSPECIFIED to R.drawable.car_straight
            m.contains("left") -> Maneuver.TYPE_TURN_NORMAL_LEFT to R.drawable.car_turn_left
            m.contains("right") -> Maneuver.TYPE_TURN_NORMAL_RIGHT to R.drawable.car_turn_right
            else -> Maneuver.TYPE_STRAIGHT to R.drawable.car_straight
        }
        val b = Maneuver.Builder(type).setIcon(icon(res))
        if (type == Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW ||
            type == Maneuver.TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW) {
            b.setRoundaboutExitNumber(1)
        }
        return b.build()
    }

    private fun distance(m: Double): Distance =
        if (m >= 1000) Distance.create(m / 1000.0, Distance.UNIT_KILOMETERS)
        else Distance.create((m / 10).toInt() * 10.0, Distance.UNIT_METERS)

    override fun onGetTemplate(): Template {
        // Modo noturno do carro: mapa escuro (exigência da Play, 11/11).
        carMap.setDark(isNight())
        fun action(title: String, code: String) = Action.Builder()
            .setTitle(title)
            .setOnClickListener {
                // Sem o app rodando no celular, liga o app (sem tela) e entrega.
                UauGoEngine.send(carContext, code)
            }
            .build()
        fun icon(res: Int) = CarIcon.Builder(IconCompat.createWithResource(carContext, res)).build()
        // Alerta e radar móvel ficam desenhados no mapa, iguais aos do celular
        // (a barra do Android Auto pinta os ícones de uma cor só). Carro sem
        // toque no mapa (API < 5): continuam aqui.
        // 01/12 (Play, "Navigation functionality"): os botões são os do
        // Android Auto (como no Waze), não desenhados no mapa. Em cima: lupa,
        // configurações, SOS e sair.
        val sb = ActionStrip.Builder()
        sb.addAction(Action.Builder()
            .setIcon(icon(R.drawable.car_search))
            .setOnClickListener { screenManager.push(DestinationsScreen(carContext)) }
            .build())
        // Expedição (01/12): Solo/Comboio e Pedidos ao lado da lupa; as
        // configurações ficam no celular e o "sair" vai para a coluna da
        // direita (o Android Auto aceita 4 botões por barra).
        val group = CarState.groupOn
        if (group) {
            // Ícones (com texto o SOS ficava cortado ao lado do cartão de
            // manobra): 👥 = ver o comboio, 👤 = voltar ao solo; 📢 = pedidos.
            sb.addAction(Action.Builder()
                .setIcon(icon(if (CarState.convoyView) R.drawable.car_person else R.drawable.car_group))
                .setOnClickListener { CarState.actionSink?.invoke("toggleview") }
                .build())
            sb.addAction(Action.Builder()
                .setIcon(icon(R.drawable.car_requests))
                .setOnClickListener { screenManager.push(GroupRequestScreen(carContext)) }
                .build())
        } else {
            sb.addAction(Action.Builder()
                .setIcon(icon(R.drawable.car_settings))
                .setOnClickListener { screenManager.push(CarSettingsScreen(carContext)) }
                .build())
        }
        sb.addAction(Action.Builder()
            .setTitle("SOS")
            .setOnClickListener { sosTap() }
            .build())
        val exit = Action.Builder()
            .setIcon(CarIcon.Builder(IconCompat.createWithResource(carContext, R.drawable.car_exit))
                .setTint(androidx.car.app.model.CarColor.RED).build())
            // 01/12: pergunta antes (o toque sem querer encerrava a rota).
            .setOnClickListener { screenManager.push(ConfirmExitScreen(carContext)) }
            .build()
        // 08/12 (Play): "Encerrar" só com navegação em andamento.
        if (!group && CarState.nav != null) sb.addAction(exit)
        val strip = sb.build()
        // Zoom do mapa do carro: o motorista escolhe (+/−).
        fun zoom(res: Int, step: Float) = Action.Builder()
            .setIcon(icon(res))
            .setOnClickListener {
                CarState.zoomOffset = (CarState.zoomOffset + step).coerceIn(-4f, 3f)
                if (carMap.running) carMap.update()
            }
            .build()
        // Estrada em 3D: mapa <-> 3D sempre ("nas saídas" oculto por enquanto).
        val view3d = Action.Builder()
            .setIcon(icon(if (CarState.mode3d == 2 && CarState.route.size >= 2 && CarState.nav != null)
                R.drawable.car_map else R.drawable.car_3d_text))
            .setOnClickListener {
                val shown3d = CarState.mode3d == 2 && CarState.route.size >= 2 && CarState.nav != null
                setMode3d(if (shown3d) 0 else 2)
                // 08/12: na expedição o celular começa a navegar e sai do
                // Comboio (como o botão 3D dele); o 3D entra quando chegar.
                if (!shown3d && CarState.groupOn && CarState.route.size >= 2) {
                    toast(tx("3D always", "3D sempre"))
                    return@setOnClickListener
                }
                if (!shown3d && (CarState.route.size < 2 || CarState.nav == null)) {
                    toast(tx("3D opens when navigating", "O 3D abre ao navegar", "El 3D se abre al navegar"))
                    return@setOnClickListener
                }
                toast(when (CarState.mode3d) {
                    0 -> tx("Map view", "Só mapa")
                    1 -> tx("3D at exits", "3D nas saídas")
                    else -> tx("3D always", "3D sempre")
                })
            }
            .build()
        // Bússola: o motorista escolhe norte para cima ou o mapa girando com o carro.
        val compass = Action.Builder()
            .setIcon(icon(R.drawable.car_compass))
            .setOnClickListener { toggleNorthUp() }
            .build()
        // 3D primeiro: em tela baixa o último botão ficava escondido embaixo.
        // Bússola e zoom só no mapa: no 3D não mudam nada (14 e 15/11).
        // 23/11: com toque no mapa (API 5+), o 3D e a bússola são os botões
        // do UauGo, nos mesmos lugares do celular; aqui fica só o zoom (no
        // mapa). Carro sem toque no mapa: continuam aqui.
        val touch = carContext.carAppApiLevel >= 5
        // 01/12: sem rota não há 3D (fica o mapa): a coluna é a do mapa (zoom,
        // arrastar). Antes ficava só o botão "mapa" e sumiam zoom e arrastar.
        val in3d = CarState.mode3d == 2 && CarState.route.size >= 2 && CarState.nav != null
        // Coluna da direita (máx. 4): alerta, radar móvel, 3D/mapa (ou voltar
        // ao veículo, arrastando) e arrastar. Zoom: pinça; sem toque, +/-.
        val mapStrip = ActionStrip.Builder()
            .apply {
                // 02/12 (Ricardo): bússola junto dos botões do Android Auto, no
                // lugar do ✋ (arrastar segue pelo dedo e pinça). Só no mapa e
                // fora da expedição (lá o 4º é o "sair").
                // 12/12 (Ricardo): bússola saiu da coluna (fica em Configurações >
                // Tela do carro > Norte para cima); no mapa 2D, fora da
                // expedição, o radar vai para a lista do Alerta e entram + e −
                // (muitas centrais não aceitam bem o zoom de dois dedos).
                val zoomCol = touch && !in3d && !group
                // 08/12 (Play): sem conta, sem alerta e radar no carro.
                if (CarState.account) addAction(Action.Builder()
                    .setIcon(icon(R.drawable.car_alert))
                    .setOnClickListener { openAlerts() }
                    .build())
                if (CarState.account && !zoomCol) addAction(Action.Builder()
                    .setIcon(icon(R.drawable.car_radar))
                    .setOnClickListener {
                        val sink = CarState.actionSink
                        if (sink == null) toast(carStartingMsg(carContext)) else sink("radar")
                    }
                    .build())
                if (touch && !in3d) {
                    if (carMap.panning) addAction(Action.Builder()
                        .setIcon(icon(R.drawable.car_recenter))
                        .setOnClickListener { carMap.recenter() }
                        .build())
                    else addAction(view3d)
                    // Na expedição o 4º é o "sair"; fora dela, o zoom.
                    if (group) addAction(exit)
                    if (zoomCol) {
                        addAction(zoom(R.drawable.car_zoom_in, 1f))
                        addAction(zoom(R.drawable.car_zoom_out, -1f))
                    }
                } else if (touch) {
                    addAction(view3d)
                    if (group) addAction(exit)
                } else {
                    addAction(zoom(R.drawable.car_zoom_in, 1f))
                    addAction(zoom(R.drawable.car_zoom_out, -1f))
                }
            }
            .build()
        val b = NavigationTemplate.Builder().setActionStrip(strip).setMapActionStrip(mapStrip)
            // 04/12 (foto de referência do Ricardo): cartão da manobra VERDE,
            // igual ao celular; o Android Auto põe a letra branca.
            .setBackgroundColor(androidx.car.app.model.CarColor.createCustom(NAV_GREEN, NAV_GREEN))
        // Manobra e chegada nos componentes do Android Auto (antes desenhadas
        // no mapa: aviso da Play de 25/11).
        CarState.nav?.let { n ->
            runCatching {
                val etaMs = if (n.etaMillis > 0) n.etaMillis else System.currentTimeMillis()
                val eta = DateTimeWithZone.create(etaMs, TimeZone.getDefault())
                val step = Step.Builder(n.text.ifBlank { tx("Continue", "Siga em frente") })
                    .setManeuver(maneuverOf(n.maneuver)).build()
                b.setNavigationInfo(RoutingInfo.Builder()
                    .setCurrentStep(step, distance(n.meters)).build())
                // Cartão da chegada: o tempo que falta em verde (04/12).
                b.setDestinationTravelEstimate(TravelEstimate.Builder(distance(n.remainingM), eta)
                    .setRemainingTimeSeconds(((etaMs - System.currentTimeMillis()) / 1000).coerceAtLeast(0))
                    .setRemainingTimeColor(androidx.car.app.model.CarColor.GREEN)
                    .apply {
                        // 28/12 (Ricardo): próxima parada também no carro.
                        val stop = n.nextStop
                        if (stop != null && carContext.carAppApiLevel >= 5) {
                            setTripText(androidx.car.app.model.CarText.Builder(stop)
                                .addVariant(n.nextStopShort ?: stop).build())
                        }
                    }
                    .build())
            }
        }
        if (touch) b.setPanModeListener { /* o gesto chega em onScroll */ }
        // A manobra, a chegada e os avisos são desenhados no mapa (CarOverlay),
        // com o visual do celular; o Android Auto mostra só os botões.
        return b.build()
    }

    // ---- SurfaceCallback: o desenho do trajeto na tela do carro
    override fun onSurfaceAvailable(c: SurfaceContainer) {
        val s = c.surface ?: return
        if (carMap.start(s, c.width, c.height, c.dpi)) {
            // 15/12 (foto do Ricardo: tela dividida, 1ª vez, velocímetro atrás
            // do cartão de baixo): a área livre chegava antes de o mapa existir
            // e se perdia; só valia na próxima troca de tela.
            lastVisible?.let { carMap.setVisibleArea(it) }
            return
        }
        renderer.surface = s
        renderer.width = c.width
        renderer.height = c.height
        renderer.draw()
    }

    private var lastVisible: Rect? = null

    override fun onVisibleAreaChanged(visibleArea: Rect) {
        lastVisible = Rect(visibleArea)
        if (carMap.running) {
            carMap.setVisibleArea(visibleArea)
        } else {
            renderer.visible = visibleArea
            renderer.draw()
        }
    }

    // 01/12: arrastar e pinça no mapa do carro (antes o mapa não se mexia).
    override fun onScroll(distanceX: Float, distanceY: Float) {
        if (carMap.running) carMap.pan(distanceX, distanceY)
    }

    override fun onScale(focusX: Float, focusY: Float, scaleFactor: Float) {
        if (carMap.running) carMap.scale(scaleFactor)
    }

    private fun openAlerts() = screenManager.push(AlertListScreen(carContext))

    private val sosTimer = android.os.Handler(android.os.Looper.getMainLooper())
    private val sosDisarm = Runnable {
        CarState.sosArmed = false
        CarState.changed()
    }

    /** Bússola: norte para cima ou o mapa girando com o carro. */
    private fun toggleNorthUp() {
        CarState.northUp = !CarState.northUp
        carContext.getSharedPreferences("car", android.content.Context.MODE_PRIVATE)
            .edit().putBoolean("northUp", CarState.northUp).apply()
        toast(if (CarState.northUp) {
            tx("North up", "Norte para cima")
        } else {
            tx("Map follows the car", "Mapa na direção do carro")
        })
        if (carMap.running) carMap.update()
        CarState.changed()
    }

    /** No carro não existe "segurar": 1º toque pede confirmação, o 2º envia.
     *  Sozinho (sem comboio): abre os telefones de emergência no carro e o
     *  celular começa a compartilhar a localização em tempo real. */
    private fun sosTap() {
        if (!CarState.groupOn) {
            // 01/12: abre a tela de emergência; o SOS (localização ao vivo e
            // mensagem) só sai ao tocar na 1ª linha (antes, 1 toque já ligava).
            screenManager.push(EmergencyScreen(carContext))
            return
        }
        sosTimer.removeCallbacks(sosDisarm)
        if (CarState.sosArmed) {
            CarState.sosArmed = false
            val sink = CarState.actionSink
            if (sink == null) toast(carStartingMsg(carContext)) else sink("sos")
        } else {
            CarState.sosArmed = true
            sosTimer.postDelayed(sosDisarm, 3000)
            // O botão agora é o da barra do Android Auto (não mostra o texto).
            toast(tx("Tap SOS again to send", "Toque de novo no SOS para enviar", "Toca SOS de nuevo para enviar"))
        }
        CarState.changed()
    }

    /** Toque no mapa: os botões de alerta e radar, iguais aos do celular. */
    override fun onClick(x: Float, y: Float) {
        val hit = carMap.tap(x, y)
        when {
            hit == "alert" -> openAlerts()
            hit == "radar" -> {
                val sink = CarState.actionSink
                if (sink == null) toast(carStartingMsg(carContext)) else sink("radar")
            }
            hit == "to3d" -> setMode3d(2)
            hit == "tomap" -> setMode3d(0)
            hit == "requests" -> screenManager.push(GroupRequestScreen(carContext))
            hit == "sos" -> sosTap()
            hit == "compass" -> toggleNorthUp()
            hit?.startsWith("do:") == true -> CarState.actionSink?.invoke(hit.removePrefix("do:"))
            hit == "toggleview" -> CarState.actionSink?.invoke("toggleview")
            hit == "mini" -> {} // o minimapa já mostrou o nome
            // 08/12: ✕ do minimapa esconde; o botãozinho 🗺️ mostra de novo.
            hit == "miniclose" || hit == "minishow" -> CarState.actionSink?.invoke("minimap")
            // 24/11: minimizar/restaurar os próximos passos.
            hit == "stepsmin" || hit == "stepsrestore" -> {
                CarState.stepsMin = hit == "stepsmin"
                carMap.update()
            }
            // ♪ abre/fecha o mini player no próprio mapa (como no celular).
            hit == "music" -> carMap.toggleMusic()
            hit == "mprev" || hit == "mtoggle" || hit == "mnext" -> {
                CarMedia.command(carContext, when (hit) { "mprev" -> "previous"; "mnext" -> "next"; else -> "toggle" })
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ carMap.update() }, 500)
            }
            hit == "settings" -> screenManager.push(CarSettingsScreen(carContext))
            hit == "bannertap" || hit == "roadspeed" -> {
                val sink = CarState.actionSink
                if (sink == null) toast(carStartingMsg(carContext)) else sink(hit)
            }
            hit != null -> screenManager.push(RemoveAlertScreen(carContext, hit.removePrefix("hazard:")))
        }
    }

    override fun onSurfaceDestroyed(c: SurfaceContainer) {
        carMap.stop()
        renderer.surface = null
    }
}

/**
 * Desenho simples do trajeto (sem mapa de fundo): a rota em laranja girada
 * na direção do piloto, a seta dele, a velocidade e o limite. A escala abre
 * com a velocidade (vê mais longe na rodovia).
 */
class MapRenderer {
    @Volatile var surface: Surface? = null
    @Volatile var width = 0
    @Volatile var height = 0
    @Volatile var visible: Rect? = null

    private val route = Paint().apply {
        color = Color.rgb(255, 122, 26); strokeWidth = 14f; style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND; isAntiAlias = true
    }
    private val arrow = Paint().apply { color = Color.WHITE; isAntiAlias = true }
    private val text = Paint().apply { color = Color.WHITE; textSize = 34f; isAntiAlias = true; isFakeBoldText = true }
    private val sign = Paint().apply { color = Color.RED; style = Paint.Style.STROKE; strokeWidth = 8f; isAntiAlias = true }
    private val signFill = Paint().apply { color = Color.WHITE; isAntiAlias = true }
    private val signText = Paint().apply {
        color = Color.BLACK; textSize = 34f; isAntiAlias = true; isFakeBoldText = true; textAlign = Paint.Align.CENTER
    }

    @Synchronized
    fun draw() {
        val s = surface ?: return
        if (width <= 0 || height <= 0 || !s.isValid) return
        val canvas: Canvas = try { s.lockCanvas(null) } catch (_: Exception) { return }
        try {
            canvas.drawColor(Color.rgb(15, 27, 45))
            val area = visible ?: Rect(0, 0, width, height)
            val cx = area.centerX().toFloat()
            val cy = area.top + area.height() * 0.70f
            if (CarState.hasPosition) {
                // Metros por pixel: ~700 m de altura parado, até ~3 km na rodovia.
                val span = min(3000.0, max(700.0, CarState.speedKmh * 25.0))
                val mpp = span / max(1, area.height())
                val lat0 = CarState.lat
                val lng0 = CarState.lng
                val kx = 111320.0 * cos(Math.toRadians(lat0))
                val rot = if (CarState.northUp) 0.0 else Math.toRadians(-CarState.bearing)
                val path = Path()
                var first = true
                for (p in CarState.route) {
                    val x = (p[1] - lng0) * kx
                    val y = (p[0] - lat0) * 110540.0
                    // Gira para "frente = para cima" e passa para pixels.
                    val rx = x * cos(rot) - y * sin(rot)
                    val ry = x * sin(rot) + y * cos(rot)
                    val px = (cx + rx / mpp).toFloat()
                    val py = (cy - ry / mpp).toFloat()
                    if (first) { path.moveTo(px, py); first = false } else path.lineTo(px, py)
                }
                if (!first) canvas.drawPath(path, route)
            }
            // Seta do piloto.
            val a = Path().apply {
                moveTo(cx, cy - 34f); lineTo(cx + 24f, cy + 24f); lineTo(cx, cy + 12f); lineTo(cx - 24f, cy + 24f); close()
            }
            canvas.drawPath(a, arrow)
            // Velocidade e placa do limite (canto de baixo à esquerda).
            val bx = area.left + 40f
            val by = area.bottom - 40f
            canvas.drawText("${CarState.speedKmh} km/h", bx, by, text)
            if (CarState.limitKmh > 0) {
                val r = 38f
                val sx = bx + r
                val sy = by - 90f
                canvas.drawCircle(sx, sy, r, signFill)
                canvas.drawCircle(sx, sy, r, sign)
                canvas.drawText("${CarState.limitKmh}", sx, sy + 12f, signText)
            }
            CarState.nav?.alert?.let { canvas.drawText(it, area.left + 40f, area.top + 60f, text) }
        } finally {
            s.unlockCanvasAndPost(canvas)
        }
    }
}

/** Falar no lugar de digitar (31/12, Ricardo: andando, o carro bloqueia o
 *  teclado e nem sempre havia microfone). Sem a permissão, o toque pede (a
 *  janela abre no celular); [auto] (tela abrindo) não pede nada. */
fun carListen(ctx: CarContext, action: String, auto: Boolean = false) {
    val mic = android.Manifest.permission.RECORD_AUDIO
    fun go() {
        val sink = CarState.actionSink
        if (sink != null) sink(action)
        else if (!auto) CarToast.makeText(ctx, carStartingMsg(ctx), CarToast.LENGTH_LONG).show()
    }
    if (androidx.core.content.ContextCompat.checkSelfPermission(ctx, mic) ==
        android.content.pm.PackageManager.PERMISSION_GRANTED) return go()
    if (auto) return
    CarToast.makeText(ctx, tx("Allow the microphone on your phone", "Permita o microfone no celular",
        "Permite el micrófono en el celular"), CarToast.LENGTH_LONG).show()
    runCatching { ctx.requestPermissions(listOf(mic)) { ok, _ -> if (mic in ok) go() } }
}

/** Botão "🎤 Falar" no alto da tela: sempre visível, também andando. */
fun speakStrip(ctx: CarContext, action: String): ActionStrip = ActionStrip.Builder()
    .addAction(Action.Builder()
        .setIcon(CarIcon.Builder(IconCompat.createWithResource(ctx, R.drawable.car_mic)).build())
        .setTitle(tx("Speak", "Falar", "Hablar"))
        .setOnClickListener { carListen(ctx, action) }
        .build())
    .build()

/** Busca de destino novo no carro: o app (Dart) procura e devolve a lista. */
class SearchPlaceScreen(ctx: CarContext) : Screen(ctx) {
    private var query = ""

    init {
        CarState.searchResults = emptyList()
        CarState.onSearchResults = { invalidate() }
        CarState.onVoiceSearch = { submit(it) }
        // A lupa podia estar ouvindo: solta o microfone e já ouve o destino.
        CarState.actionSink?.invoke("hazard:voicecancel")
        carListen(carContext, "destvoice:auto", auto = true)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                CarState.actionSink?.invoke("hazard:voicecancel")
                CarState.onVoiceSearch = null
            }
        })
    }

    /** Texto digitado ou falado: o app (Dart) procura. */
    private fun submit(text: String) {
        val t = text.trim()
        if (t.length < 3) return
        query = t
        CarState.searching = true
        CarState.searchResults = emptyList()
        invalidate()
        val sink = CarState.actionSink
        if (sink == null) {
            CarState.searching = false
            CarToast.makeText(carContext, carStartingMsg(carContext), CarToast.LENGTH_LONG).show()
        } else {
            sink("search:$t")
        }
    }

    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        val res = CarState.searchResults
        if (res.isEmpty()) {
            list.setNoItemsMessage(when {
                CarState.searching -> tx("Searching…", "Buscando…")
                query.isNotEmpty() -> tx("Nothing found", "Nada encontrado")
                else -> tx("Say the place, or tap Speak. When parked you can also type", "Fale o lugar ou toque em Falar. Parado, também dá para digitar", "Di el lugar o toca Hablar. Detenido, también puedes escribir")
            })
        }
        for ((id, name, addr) in res.take(6)) {
            val row = Row.Builder().setTitle(name)
            if (addr.isNotEmpty()) row.addText(addr)
            row.setOnClickListener {
                val sink = CarState.actionSink
                if (sink == null) {
                    CarToast.makeText(carContext,
                        carStartingMsg(carContext),
                        CarToast.LENGTH_LONG).show()
                } else {
                    sink("place:$id|$name")
                    CarToast.makeText(carContext,
                        // Navegando: o app pergunta se é parada ou destino novo.
                        if (CarState.nav != null) tx("One moment…", "Um momento…", "Un momento…")
                        else tx("Calculating route…", "Calculando a rota…"),
                        CarToast.LENGTH_SHORT).show()
                }
                CarState.onSearchResults = null
                screenManager.popToRoot()
            }
            list.addItem(row.build())
        }
        return SearchTemplate.Builder(object : SearchTemplate.SearchCallback {
            override fun onSearchTextChanged(searchText: String) {}
            override fun onSearchSubmitted(searchText: String) {
                CarState.actionSink?.invoke("hazard:voicecancel")
                submit(searchText)
            }
        })
            .setHeaderAction(Action.BACK)
            .setSearchHint(query.ifEmpty { tx("Place or coordinates", "Lugar ou coordenadas", "Lugar o coordenadas") })
            // O teclado abre ao tocar na caixa; por cima, ele escondia o "Falar".
            .setShowKeyboardByDefault(false)
            .setActionStrip(speakStrip(carContext, "destvoice"))
            .setItemList(list.build())
            .setLoading(false)
            .build()
    }
}

/** Destinos para escolher no carro (casa, salvos, recentes). */
class DestinationsScreen(ctx: CarContext) : Screen(ctx) {
    init {
        // 26/11: a lupa já abre ouvindo o que procurar, como a lista de
        // alertas (31/12: sempre, não só com os comandos "UauGo" ligados).
        carListen(carContext, "findvoice:auto", auto = true)
        CarState.closeAlertsSink = {
            if (screenManager.top === this) screenManager.pop()
        }
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                CarState.actionSink?.invoke("hazard:voicecancel")
                CarState.closeAlertsSink = null
            }
        })
    }

    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        // Destino novo: busca pelo nome (teclado ou voz do carro).
        list.addItem(Row.Builder()
            .setTitle(tx("Search a place or coordinates", "Buscar destino ou coordenadas", "Buscar destino o coordenadas"))
            .setOnClickListener { screenManager.push(SearchPlaceScreen(carContext)) }
            .build())
        // Navegando: paradas no caminho (o destino continua o mesmo, 12/11).
        val navigating = CarState.nav != null
        if (navigating) {
            list.addItem(Row.Builder()
                .setTitle(tx("📍 Add a stop on the way", "📍 Parada no caminho"))
                .addText(tx("Gas, food, coffee… keeps the destination", "Posto, comida, café… o destino continua"))
                .setOnClickListener { screenManager.push(StopKindsScreen(carContext)) }
                .build())
            // 08/12 (Ricardo): cancelar uma parada pela tela do carro.
            list.addItem(Row.Builder()
                .setTitle(tx("❌ Cancel a stop", "❌ Cancelar parada", "❌ Cancelar parada"))
                .addText(tx("The destination stays the same", "O destino continua o mesmo", "El destino sigue igual"))
                .setOnClickListener { UauGoEngine.send(carContext, "stops:cancel") }
                .build())
        }
        // 09/12 (Ricardo): entrar num comboio pelo carro (lista ou código na busca).
        list.addItem(Row.Builder()
            .setTitle(tx("👥 Join a convoy", "👥 Entrar num comboio", "👥 Unirse a un convoy"))
            .addText(tx("Your expeditions or type the code in the search",
                "Suas expedições ou digite o código na busca",
                "Tus expediciones o escribe el código en la búsqueda"))
            .setOnClickListener { screenManager.push(ConvoysScreen(carContext)) }
            .build())
        // Casa e Trabalho vêm primeiro (o celular manda nessa ordem).
        val all = CarState.destinations
        for ((name, lat, lng) in all.take(if (navigating) 2 else 4)) {
            list.addItem(Row.Builder()
                .setTitle(name)
                .setOnClickListener {
                    // Navegando: perguntar se é parada no caminho ou destino novo.
                    if (navigating) {
                        screenManager.push(StopOrGoScreen(carContext, name, lat, lng))
                        return@setOnClickListener
                    }
                    val geo = "geo:$lat,$lng?q=" + android.net.Uri.encode(name.replace("(", " ").replace(")", " "))
                    UauGoEngine.send(carContext, "navigate:$geo")
                    CarToast.makeText(carContext,
                        tx("Calculating route…", "Calculando a rota…"),
                        CarToast.LENGTH_SHORT).show()
                    screenManager.pop()
                }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Go to", "Destinos"))
            .setHeaderAction(Action.BACK)
            .setActionStrip(speakStrip(carContext, "findvoice"))
            .setSingleList(list.build())
            .build()
    }
}

/** Comboios da pessoa (09/12): um toque entra; o celular confere a conta e,
 *  se já estiver em outro comboio, pergunta antes de trocar. */
class ConvoysScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        val all = CarState.expeditions
        if (all.isEmpty()) {
            list.setNoItemsMessage(tx(
                "No expeditions yet. Type the convoy code in the search",
                "Nenhuma expedição ainda. Digite o código do comboio na busca",
                "Ninguna expedición aún. Escribe el código del convoy en la búsqueda"))
        }
        for ((code, name) in all.take(6)) {
            list.addItem(Row.Builder()
                .setTitle(name)
                .addText(tx("Code $code", "Código $code", "Código $code"))
                .setOnClickListener {
                    UauGoEngine.send(carContext, "joinexp:$code")
                    screenManager.popToRoot()
                }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Join a convoy", "Entrar num comboio", "Unirse a un convoy"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Confirmar/corrigir velocidade ou radar (toque na faixa amarela), como no
 *  celular. O carro limita listas a ~6 linhas: velocidades em duas páginas. */
class SpeedEditScreen(ctx: CarContext, private val q: SpeedEdit,
                      private val page: Int = 0) : Screen(ctx) {
    private fun pick(v: Int) {
        CarState.actionSink?.invoke("speedpick:$v")
        screenManager.popToRoot()
    }

    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        fun row(t: String, sub: String? = null, click: () -> Unit) {
            val r = Row.Builder().setTitle(t)
            if (sub != null) r.addText(sub)
            list.addItem(r.setOnClickListener(click).build())
        }
        when (page) {
            0 -> {
                if (q.current != null) row(tx("✅ Confirm ${q.current} km/h", "✅ Confirmar ${q.current} km/h", "✅ Confirmar ${q.current} km/h")) { pick(q.current) }
                if (q.radar) row(tx("🚫 Radar does not exist", "🚫 Radar não existe")) { pick(0) }
                row(tx("Correct to 20 – 60 km/h", "Corrigir para 20 a 60 km/h")) {
                    screenManager.push(SpeedEditScreen(carContext, q, 1))
                }
                row(tx("Correct to 70 – 120 km/h", "Corrigir para 70 a 120 km/h")) {
                    screenManager.push(SpeedEditScreen(carContext, q, 2))
                }
            }
            else -> {
                val vs = if (page == 1) listOf(20, 30, 40, 50, 60) else listOf(70, 80, 90, 100, 110, 120)
                for (v in vs) row("$v km/h") { pick(v) }
            }
        }
        return ListTemplate.Builder()
            .setTitle(if (page == 0) q.title else (tx("Correct speed", "Corrigir velocidade")))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Corrigir o valor do pedágio na tela do carro (23/11): o motorista não
 *  digita dirigindo, então escolhe primeiro os reais e depois os centavos
 *  (28/12: antes só ia até R$ 2,00 do valor atual). O carro mostra no mínimo
 *  6 linhas e aceita poucas telas seguidas: aqui são no máximo 4.
 *  page: 0 início, 1 reais menores, 2 reais maiores, 3 centavos, 4 mais centavos. Resposta: "tollpick:<centavos>". */
class TollEditScreen(ctx: CarContext, private val q: TollEdit,
                     private val page: Int = 0, private val reais: Int = 0) : Screen(ctx) {
    private fun pick(cents: Int) {
        CarState.actionSink?.invoke("tollpick:$cents")
        screenManager.popToRoot()
    }

    private fun money(c: Int) = "R$ %d,%02d".format(c / 100, c % 100)

    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        fun row(t: String, click: () -> Unit) =
            list.addItem(Row.Builder().setTitle(t).setOnClickListener(click).build())
        val cur = q.currentCents
        val max = runCatching {
            carContext.getCarService(androidx.car.app.constraints.ConstraintManager::class.java)
                .getContentLimit(androidx.car.app.constraints.ConstraintManager.CONTENT_LIMIT_TYPE_LIST)
        }.getOrDefault(6).coerceAtLeast(6)
        fun reaisRow(v: Int) = row(tx("R\$ $v.__", "R\$ $v,__", "R\$ $v,__")) {
            screenManager.push(TollEditScreen(carContext, q, 3, v))
        }
        // 0,00 é "Isento", na primeira página.
        val cents = (0..9).map { reais * 100 + it * 10 }.filter { it > 0 }
        val split = cents.size > max
        when (page) {
            0 -> {
                if (cur > 0) row(tx("✅ Confirm ${money(cur)}", "✅ Confirmar ${money(cur)}", "✅ Confirmar ${money(cur)}")) { pick(cur) }
                row(tx("Lower value", "Valor menor", "Valor menor")) { screenManager.push(TollEditScreen(carContext, q, 1)) }
                row(tx("Higher value", "Valor maior", "Valor mayor")) { screenManager.push(TollEditScreen(carContext, q, 2)) }
                row(tx("Free (exempt)", "Isento (grátis)", "Exento (gratis)")) { pick(0) }
            }
            1 -> for (v in (cur / 100 downTo 0).take(max)) reaisRow(v)
            2 -> for (v in cur / 100 until cur / 100 + minOf(max, 30)) reaisRow(v)
            3 -> {
                for (c in if (split) cents.take(5) else cents) row(money(c)) { pick(c) }
                if (split) row(tx("More cents", "Mais centavos", "Más centavos")) {
                    screenManager.push(TollEditScreen(carContext, q, 4, reais))
                }
            }
            else -> for (c in cents.drop(5)) row(money(c)) { pick(c) }
        }
        return ListTemplate.Builder()
            .setTitle(if (page == 0) q.title else tx("Correct toll", "Corrigir pedágio", "Corregir peaje"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** SOS sozinho: telefones de emergência; tocar liga pelo carro (viva-voz).
 *  O celular já começou a compartilhar a localização em tempo real. */
class EmergencyScreen(ctx: CarContext) : Screen(ctx) {
    private var sent = false

    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        fun call(num: String) {
            runCatching {
                carContext.startCarApp(Intent(Intent.ACTION_DIAL, android.net.Uri.fromParts("tel", num, null)))
            }.onFailure {
                CarToast.makeText(carContext, tx("Emergency: $num", "Emergência: $num", "Emergencia: $num"),
                    CarToast.LENGTH_LONG).show()
            }
        }
        if (!sent) {
            list.addItem(Row.Builder()
                .setTitle(tx("Send SOS (live location)", "Enviar SOS (localização ao vivo)", "Enviar SOS (ubicación en vivo)"))
                .addText(tx("Opens the SOS message for your emergency contact", "Abre a mensagem de SOS para o seu contato de emergência",
                    "Abre el mensaje de SOS para tu contacto de emergencia"))
                .setOnClickListener {
                    sent = true
                    CarState.actionSink?.invoke("soslive")
                    invalidate()
                }.build())
        }
        val name = CarState.emergencyName
        val phone = CarState.emergencyPhone
        if (!name.isNullOrBlank() && !phone.isNullOrBlank()) {
            list.addItem(Row.Builder().setTitle((tx("Call ", "Ligar para ")) + name)
                .addText(tx("Emergency contact", "Contato de emergência"))
                .setOnClickListener { call(phone) }.build())
        }
        // Do país onde está (servidor); sem nada ainda, o 112 dos celulares.
        // Telas do carro mostram no mínimo 6 linhas: 2 acima + 4 números.
        for ((num, label) in CarState.emergencyNumbers.take(4).ifEmpty {
            listOf("112" to tx("Emergency", "Emergência", "Emergencias")) }) {
            list.addItem(Row.Builder().setTitle("$num · $label")
                .setOnClickListener { call(num) }.build())
        }
        return ListTemplate.Builder()
            .setTitle(if (sent) tx("Emergency · live location on", "Emergência · localização ao vivo ligada")
                else tx("Emergency", "Emergência", "Emergencia"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Configurações no carro (⚙): as mesmas do celular, em seções. */
class CarSettingsScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        // 06/12: resumo da viagem (o mesmo do celular), pedido ao app.
        if (CarState.route.size >= 2) {
            list.addItem(Row.Builder().setTitle(tx("📋 Trip summary", "📋 Resumo da viagem", "📋 Resumen del viaje"))
                .setBrowsable(true)
                .setOnClickListener { sendToApp(carContext, "summary") }
                .build())
        }
        // 29/12 (Ricardo): compartilhar a viagem pelo carro. O app responde com
        // a lista (acompanhar ao vivo, viajar junto) e depois as pessoas.
        list.addItem(Row.Builder().setTitle(tx("📤 Share trip", "📤 Compartilhar viagem", "📤 Compartir viaje"))
            .setBrowsable(true)
            .setOnClickListener { sendToApp(carContext, "share") }
            .build())
        for ((idx, sec) in CarState.cfg.withIndex()) {
            list.addItem(Row.Builder().setTitle(sec.title)
                .setBrowsable(true)
                .setOnClickListener { screenManager.push(CarSettingsSection(carContext, idx)) }
                .build())
        }
        list.addItem(Row.Builder().setTitle(tx("Car screen", "Tela do carro"))
            .setBrowsable(true)
            .setOnClickListener { screenManager.push(CarSettingsSection(carContext, -1)) }
            .build())
        if (CarState.cfg.isEmpty()) list.setNoItemsMessage(carStartingMsg(carContext))
        return ListTemplate.Builder()
            .setTitle(tx("Settings", "Configurações"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Uma seção das configurações; -1 = só do carro (norte para cima). */
class CarSettingsSection(ctx: CarContext, private val idx: Int) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        fun refresh() = android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ invalidate() }, 1200)
        val title: String
        if (idx < 0) {
            title = tx("Car screen", "Tela do carro")
            list.addItem(Row.Builder().setTitle(tx("North up", "Norte para cima"))
                .addText(tx("Off: map turns with the car", "Desligado: o mapa gira com o carro"))
                .setToggle(androidx.car.app.model.Toggle.Builder { v ->
                    CarState.northUp = v
                    carContext.getSharedPreferences("car", android.content.Context.MODE_PRIVATE)
                        .edit().putBoolean("northUp", v).apply()
                }.setChecked(CarState.northUp).build()).build())
            // 11/12: tamanho do veículo/foto no mapa (cada central mostra de
            // um jeito): P, M ou G, tocar marca o escolhido.
            val sizes = listOf(
                tx("Vehicle size: S (small)", "Tamanho do veículo: P (pequeno)", "Tamaño del vehículo: P (pequeño)"),
                tx("Vehicle size: M (medium)", "Tamanho do veículo: M (médio)", "Tamaño del vehículo: M (mediano)"),
                tx("Vehicle size: L (large)", "Tamanho do veículo: G (grande)", "Tamaño del vehículo: G (grande)"))
            for ((i, name) in sizes.withIndex()) {
                list.addItem(Row.Builder()
                    .setTitle((if (CarState.vehicleSize == i) "✓  " else "     ") + name)
                    .setOnClickListener {
                        CarState.vehicleSize = i
                        carContext.getSharedPreferences("car", android.content.Context.MODE_PRIVATE)
                            .edit().putInt("vehicleSize", i).apply()
                        invalidate()
                    }.build())
            }
        } else {
            val sec = CarState.cfg.getOrNull(idx)
            title = sec?.title ?: ""
            for (it in sec?.items.orEmpty()) {
                val choice = it.key.contains('=')
                val r = Row.Builder().setTitle(it.title)
                if (it.sub.isNotEmpty()) r.addText(it.sub)
                if (choice) {
                    // Escolha entre várias: tocar marca esta (✓ na marcada).
                    r.setTitle((if (it.on) "✓  " else "     ") + it.title)
                    r.setOnClickListener {
                        CarState.actionSink?.invoke("cfg:${it.key}:1")
                        refresh()
                    }
                } else {
                    r.setToggle(androidx.car.app.model.Toggle.Builder { v ->
                        CarState.actionSink?.invoke("cfg:${it.key}:${if (v) 1 else 0}")
                        refresh()
                    }.setChecked(it.on).build())
                }
                list.addItem(r.build())
            }
        }
        return ListTemplate.Builder()
            .setTitle(title)
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Música (botão ♪ do carro): o que toca no celular e os comandos. */
class MusicScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        val now = CarMedia.now(carContext)
        when {
            !CarMedia.hasAccess(carContext) -> list.setNoItemsMessage(
                tx("Music controls are not available right now.", "Os comandos de música não estão disponíveis agora.", "Los controles de música no están disponibles ahora."))
            now == null -> list.setNoItemsMessage(
                tx("Nothing playing. Start music in your music app.", "Nada tocando. Abra seu app de música (Spotify, YouTube Music...)."))
            else -> {
                fun row(t: String, cmd: String) = list.addItem(Row.Builder().setTitle(t)
                    .setOnClickListener {
                        CarMedia.command(carContext, cmd)
                        android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ invalidate() }, 600)
                    }.build())
                list.addItem(Row.Builder()
                    .setTitle(now.title.ifEmpty { now.app })
                    .addText(listOf(now.artist, now.app).filter { it.isNotEmpty() }.joinToString(" · "))
                    .build())
                row(if (now.playing) (tx("⏸  Pause", "⏸  Pausar")) else (tx("▶  Play", "▶  Tocar")), "toggle")
                row(tx("⏭  Next", "⏭  Próxima"), "next")
                row(tx("⏮  Previous", "⏮  Anterior"), "previous")
            }
        }
        return ListTemplate.Builder()
            .setTitle(tx("Music", "Música"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Pergunta Sim/Não vinda do celular (ex.: continuar a rota ao voltar ao carro). */
class AskScreen(ctx: CarContext, private val q: CarState.Ask) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        fun answer(code: String) {
            CarState.actionSink?.invoke(code)
            screenManager.pop()
        }
        return MessageTemplate.Builder(q.text)
            .setTitle(q.title)
            .setHeaderAction(Action.APP_ICON)
            .addAction(Action.Builder()
                .setTitle(q.yesLabel ?: tx("Yes, continue", "Sim, continuar"))
                .setFlags(Action.FLAG_PRIMARY)
                .setOnClickListener { answer(q.yes) }
                .build())
            .apply {
                // Aviso (sem resposta "não"): um botão só.
                if (q.no.isNotEmpty()) addAction(Action.Builder()
                    .setTitle(q.noLabel ?: tx("No", "Não"))
                    .setOnClickListener { answer(q.no) }
                    .build())
            }
            .build()
    }
}

/** Opções da busca por voz (01/12): a mesma lista que a voz lê. Tocar é o
 *  mesmo que dizer "sim" para aquela opção. */
class FoundScreen(ctx: CarContext, private val q: CarState.Found) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        q.items.take(6).forEachIndexed { i, (name, info) ->
            val row = Row.Builder().setTitle(name)
            if (info.isNotEmpty()) row.addText(info)
            row.setOnClickListener {
                if (sendToApp(carContext, "${q.pick}:$i")) {
                    CarToast.makeText(carContext,
                        if (q.pick == "searchpick" && i == 0) tx("Adding stop…", "Incluindo a parada…", "Agregando la parada…")
                        else if (q.pick == "sharepick") tx("One moment…", "Um momento…", "Un momento…")
                        else if ((q.pick == "arrivepick" || q.pick == "foundpick") && CarState.nav != null) tx("One moment…", "Um momento…", "Un momento…")
                        else tx("Calculating route…", "Calculando a rota…", "Calculando la ruta…"),
                        CarToast.LENGTH_SHORT).show()
                }
                screenManager.popToRoot()
            }
            list.addItem(row.build())
        }
        return ListTemplate.Builder()
            .setTitle(q.title)
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Resumo da viagem (06/12): distância, tempo, combustível, pedágios, custo e paradas. */
class SummaryScreen(ctx: CarContext, private val q: CarState.Summary) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        for ((label, value) in q.rows) {
            list.addItem(Row.Builder().setTitle(label).addText(value).build())
        }
        for ((name, info) in q.stops) {
            val row = Row.Builder().setTitle(name)
            if (info.isNotEmpty()) row.addText(info)
            list.addItem(row.build())
        }
        return ListTemplate.Builder()
            .setTitle(q.title.ifEmpty { tx("Trip summary", "Resumo da viagem", "Resumen del viaje") })
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Porta vermelha do carro: confirma antes de encerrar a navegação. */
class ConfirmExitScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template =
        MessageTemplate.Builder(tx("End navigation?", "Encerrar a navegação?", "¿Terminar la navegación?"))
            .setTitle("UauGo")
            .setHeaderAction(Action.APP_ICON)
            .addAction(Action.Builder()
                .setTitle(tx("Keep going", "Continuar", "Continuar"))
                .setFlags(Action.FLAG_PRIMARY)
                .setOnClickListener { screenManager.pop() }
                .build())
            .addAction(Action.Builder()
                .setTitle(tx("End", "Encerrar", "Terminar"))
                .setOnClickListener {
                    screenManager.pop()
                    // 08/12 (Play: "End Navigation does not stop"): o carro
                    // para NA HORA, sem esperar o celular responder.
                    CarState.nav = null
                    CarState.route = emptyList()
                    CarState.traffic = emptyList()
                    CarState.changed()
                    UauGoEngine.send(carContext, "stop")
                }
                .build())
            .build()
}

/** Tipos de parada oferecidos no carro: (categoria do app, nome pt, nome en). */
val STOP_KINDS = listOf(
    Triple("fuel", "⛽ Posto", "⛽ Gas station"),
    Triple("food", "🍽️ Restaurante", "🍽️ Restaurant"),
    Triple("cafe", "☕ Café", "☕ Coffee"),
    Triple("pharmacy", "💊 Farmácia", "💊 Pharmacy"),
    Triple("tire", "🛞 Borracharia", "🛞 Tire repair"),
    Triple("lodging", "🛏️ Hospedagem", "🛏️ Lodging"),
)

/** Que tipo de parada procurar à frente na rota. */
class StopKindsScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        // Elétrico/plug-in: eletroposto em primeiro (12/11).
        val kinds = if (CarState.ev) listOf(Triple("charger", "⚡ Eletroposto", "⚡ EV charger")) + STOP_KINDS.take(5) else STOP_KINDS
        for ((cat, pt, en) in kinds) {
            val t = tx(en, pt)
            list.addItem(Row.Builder()
                .setTitle(t)
                .setOnClickListener { screenManager.push(FindStopScreen(carContext, cat, t)) }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Stop on the way", "Parada no caminho"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Envia ao app (celular) ou avisa para abrir o UauGo. */
private fun sendToApp(ctx: CarContext, code: String): Boolean {
    val sink = CarState.actionSink
    if (sink == null) {
        CarToast.makeText(ctx,
            carStartingMsg(ctx),
            CarToast.LENGTH_LONG).show()
        return false
    }
    sink(code)
    return true
}

/** Lugares de um tipo à frente na rota; tocar inclui como próxima parada. */
class FindStopScreen(ctx: CarContext, private val cat: String, private val title: String) : Screen(ctx) {
    init {
        CarState.searchResults = emptyList()
        CarState.searching = true
        CarState.onSearchResults = { invalidate() }
        if (!sendToApp(ctx, "findstop:$cat")) CarState.searching = false
    }

    override fun onGetTemplate(): Template {
        val list = ItemList.Builder()
        val res = CarState.searchResults
        if (res.isEmpty() && !CarState.searching) {
            list.setNoItemsMessage(tx("Nothing found ahead", "Nada encontrado à frente"))
        }
        for ((id, name, info) in res.take(6)) {
            val row = Row.Builder().setTitle(name)
            if (info.isNotEmpty()) row.addText(info)
            row.setOnClickListener {
                if (sendToApp(carContext, "stopat:$id|$name")) {
                    CarToast.makeText(carContext,
                        tx("Adding stop…", "Incluindo a parada…"),
                        CarToast.LENGTH_SHORT).show()
                }
                CarState.onSearchResults = null
                screenManager.popToRoot()
            }
            list.addItem(row.build())
        }
        return ListTemplate.Builder()
            .setTitle(title)
            .setHeaderAction(Action.BACK)
            .apply { if (CarState.searching && res.isEmpty()) setLoading(true) else setSingleList(list.build()) }
            .build()
    }
}

/** Destino salvo escolhido navegando: parada no caminho ou novo destino. */
class StopOrGoScreen(ctx: CarContext, private val name: String,
                     private val lat: Double, private val lng: Double) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val list = ItemList.Builder()
        list.addItem(Row.Builder()
            .setTitle(tx("📍 Add as a stop on the way", "📍 Parar no caminho"))
            .addText(tx("Keeps the current destination", "O destino atual continua"))
            .setOnClickListener {
                if (sendToApp(carContext, "stopat:$lat,$lng|$name")) {
                    CarToast.makeText(carContext,
                        tx("Adding stop…", "Incluindo a parada…"),
                        CarToast.LENGTH_SHORT).show()
                }
                screenManager.popToRoot()
            }
            .build())
        list.addItem(Row.Builder()
            .setTitle(tx("🏁 Go there instead", "🏁 Ir direto para lá"))
            .addText(tx("Replaces the destination", "Troca o destino"))
            .setOnClickListener {
                val geo = "geo:$lat,$lng?q=" + android.net.Uri.encode(name.replace("(", " ").replace(")", " "))
                UauGoEngine.send(carContext, "navigate:$geo")
                CarToast.makeText(carContext,
                    tx("Calculating route…", "Calculando a rota…"),
                    CarToast.LENGTH_SHORT).show()
                screenManager.popToRoot()
            }
            .build())
        return ListTemplate.Builder()
            .setTitle(name)
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

class AlertListScreen(ctx: CarContext) : Screen(ctx) {
    init {
        // 26/11: como no celular, a lista já abre com o microfone ouvindo
        // ("tem óleo na pista"); tocar num alerta ou voltar para a escuta.
        carListen(carContext, "hazard:voice:auto", auto = true)
        CarState.closeAlertsSink = {
            if (screenManager.top === this) screenManager.pop()
        }
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                CarState.actionSink?.invoke("hazard:voicecancel")
                CarState.closeAlertsSink = null
            }
        })
    }

    override fun onGetTemplate(): Template {
        val en = CarState.en
        // Mesmo nome dos tipos do app (HazardType no Dart).
        // 23/11: a mesma ordem da tela de alertas do celular (alertSheetOrder).
        // 12/12 (Ricardo): o botão de radar saiu da coluna (deu lugar ao
        // zoom); o radar móvel vem primeiro aqui.
        val types = listOf(
            Triple("radar", "📷", tx("Mobile speed camera", "Radar móvel", "Radar móvil")),
            Triple("police", "🚓", tx("Police", "Polícia", "Policía")),
            Triple("fixedRadar", "📸", tx("Fixed speed camera", "Radar fixo", "Radar fijo")),
            Triple("oil", "🛢️", tx("Oil / sand", "Óleo / areia", "Aceite / arena")),
            Triple("animal", "🐄", tx("Animal on the road", "Animal na pista", "Animal en la vía")),
            Triple("kite", "🪁", tx("Kites / cutting line", "Pipas / cerol", "Cometas / hilo cortante")),
            Triple("pothole", "🕳️", tx("Pothole", "Buraco", "Bache")),
            Triple("danger", "⚠️", tx("Road hazard", "Risco na pista", "Peligro en la vía")),
            Triple("roadworks", "👷", tx("Roadworks", "Obras na pista", "Obras en la vía")),
            Triple("risk", "🚨", tx("Risk area", "Área de risco", "Zona de riesgo")),
            Triple("accident", "💥", tx("Accident", "Acidente", "Accidente")),
            Triple("fog", "🌫️", tx("Fog", "Neblina", "Niebla")),
        )
        val list = ItemList.Builder()
        // Alerta falado (26/11): ao abrir já ouve; tocar aqui ouve de novo.
        list.addItem(Row.Builder()
            .setTitle(tx("🎤  Say the alert", "🎤  Falar o alerta", "🎤  Decir la alerta"))
            .addText(tx("Listening when it opens. E.g. \"oil on the road\". Tap to speak again",
                "Já abre ouvindo. Ex.: \"óleo na pista\". Toque para falar de novo",
                "Ya abre escuchando. Ej.: \"aceite en la vía\". Toca para hablar de nuevo"))
            .setOnClickListener {
                carListen(carContext, "hazard:voice")
            }
            .build())
        if (CarState.hazards.any { it.mine }) {
            list.addItem(Row.Builder()
                .setTitle(tx("🗑️  Remove my alert", "🗑️  Remover meu alerta"))
                .setBrowsable(true)
                .setOnClickListener { screenManager.push(RemoveAlertScreen(carContext)) }
                .build())
        }
        for ((code, emoji, label) in types) {
            list.addItem(Row.Builder()
                .setTitle("$emoji  $label")
                .setOnClickListener {
                    val sink = CarState.actionSink
                    if (sink == null) {
                        CarToast.makeText(carContext,
                            carStartingMsg(carContext),
                            CarToast.LENGTH_SHORT).show()
                    } else {
                        sink("hazard:$code")
                    }
                    screenManager.pop()
                }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Report on the road", "O que tem na pista?"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Alertas marcados pelo próprio piloto, do mais perto ao mais longe. */
class RemoveAlertScreen(ctx: CarContext, private val only: String? = null) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val k = cos(Math.toRadians(CarState.lat))
        fun meters(h: CarState.Hazard): Double {
            val x = (h.lng - CarState.lng) * 111320.0 * k
            val y = (h.lat - CarState.lat) * 110540.0
            return Math.hypot(x, y)
        }
        val list = ItemList.Builder()
        for (h in CarState.hazards.filter { it.mine && (only == null || it.id == only) }.sortedBy { meters(it) }.take(6)) {
            val m = meters(h)
            list.addItem(Row.Builder()
                .setTitle("${h.emoji}  ${h.label}")
                .addText(if (m < 1000) "${m.toInt()} m" else "${"%.1f".format(m / 1000)} km")
                .setOnClickListener {
                    val sink = CarState.actionSink
                    if (sink == null) {
                        CarToast.makeText(carContext,
                            carStartingMsg(carContext),
                            CarToast.LENGTH_SHORT).show()
                    } else {
                        sink("unhazard:${h.id}")
                    }
                    screenManager.popToRoot()
                }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Remove my alert", "Remover meu alerta"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/** Pedidos ao grupo (os mesmos do celular, GroupRequest no Dart). */
class GroupRequestScreen(ctx: CarContext) : Screen(ctx) {
    override fun onGetTemplate(): Template {
        val en = CarState.en
        val kinds = listOf(
            Triple("fuel", "⛽", tx("I need to refuel", "Preciso abastecer")),
            Triple("restroom", "🚻", tx("Restroom stop", "Parada para banheiro")),
            Triple("rest", "☕", tx("I need a rest", "Preciso descansar")),
            Triple("problem", "🔧", tx("Vehicle problem", "Problema no veículo")),
            Triple("behind", "🐢", tx("Wait, I fell behind", "Esperem, fiquei para trás")),
        )
        val list = ItemList.Builder()
        // 08/12 (Ricardo): opções do capitão no carro: os pilotos do grupo
        // (quem saiu do trajeto primeiro) e traçar rota até um deles.
        // 08/12: liga/desliga o minimapa da expedição (vale no celular também).
        list.addItem(Row.Builder()
            .setTitle("🗺️  " + if (CarState.miniMap) tx("Hide mini map", "Esconder o minimapa", "Ocultar el minimapa")
                else tx("Show mini map", "Mostrar o minimapa", "Mostrar el minimapa"))
            .setOnClickListener {
                screenManager.pop()
                CarState.actionSink?.invoke("minimap")
            }
            .build())
        if (CarState.watchGroup) {
            list.addItem(Row.Builder()
                .setTitle("👥  " + tx("Group riders", "Pilotos do grupo", "Pilotos del grupo"))
                .setOnClickListener {
                    screenManager.pop()
                    CarState.actionSink?.invoke("pilots")
                }
                .build())
        }
        for ((code, emoji, label) in kinds) {
            list.addItem(Row.Builder()
                .setTitle("$emoji  $label")
                .setOnClickListener {
                    val sink = CarState.actionSink
                    if (sink == null) {
                        CarToast.makeText(carContext,
                            carStartingMsg(carContext),
                            CarToast.LENGTH_SHORT).show()
                    } else {
                        sink("group:$code")
                    }
                    screenManager.pop()
                }
                .build())
        }
        return ListTemplate.Builder()
            .setTitle(tx("Request to the group", "Pedido ao grupo"))
            .setHeaderAction(Action.BACK)
            .setSingleList(list.build())
            .build()
    }
}

/**
 * 08/12 (rejeição da Play, "Visual info on phone"): a tela do carro nunca
 * manda mexer no celular. Sem o app pronto ainda (motor do Flutter
 * iniciando), pede para tentar de novo e já liga o motor.
 */
fun carStartingMsg(ctx: CarContext): String {
    runCatching { UauGoEngine.ensureForCar(ctx) }
    return tx("UauGo is starting… try again in a moment", "O UauGo está iniciando… tente de novo em instantes",
        "UauGo se está iniciando… inténtalo de nuevo en un momento")
}
