// ============================================================================
// map_screen.dart — Mapa e navegação — o coração do app
//
// O que faz: Uma tela para 3 modos: expedição (com grupo), navegação sozinho e
//   simulação. A cada leitura do GPS (_onPosition): limite da via,
//   lombadas/postos/pedágios, câmera, gravação, envio ao grupo, radares e
//   narração. Veja docs/ARQUITETURA.md, seção 4.
// Quem usa: Home, Roteiro, Minhas viagens.
// Onde mexer: Cada assunto tem uma seção marcada com "// ----" (radares,
//   navegação, trânsito, histórico, lombadas/chuva, bateria).
// ============================================================================

import 'dart:convert' show base64Encode, jsonEncode;
import 'dart:async';
import 'dart:io' show HttpClient, Platform;
import 'dart:math';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../map/offline_map.dart';
import '../map/uau_map.dart';
import '../map/map_source.dart';
import '../services/offline_route_service.dart';
import '../services/emergency_service.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../logic/gps_speed.dart';
import '../logic/route_traffic.dart';
import '../logic/alert_intent.dart';
import '../logic/voice_commands.dart';
import '../logic/group_requests.dart';
import '../logic/find_places.dart';
import '../logic/open_status.dart';
import '../widgets/open_status_text.dart';
import '../logic/costs.dart' show formatMoney, totalOf, tripEnergy;
import '../logic/tolls.dart';
import '../logic/rodizio.dart';
import '../services/toll_service.dart';
import '../logic/shared_place.dart' show isAddStop;
import '../logic/spoken_place.dart';
import '../services/places_service.dart';
import '../services/car_service.dart';
import '../services/car_settings.dart';
import '../services/analytics_service.dart';
import '../widgets/place_search.dart';
import '../services/saved_places_service.dart';
import '../services/shared_place_service.dart';
import '../logic/ahead_path.dart';
import '../logic/geo.dart';
import '../models/bike.dart';
import '../models/expedition.dart';
import '../models/hazard.dart';
import '../services/expedition_service.dart';
import '../services/hazard_service.dart';
import '../services/live_sos.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/auth_service.dart';
import '../services/club_service.dart';
import '../services/profile_service.dart';
import '../services/user_service.dart';
import '../widgets/safe_sheet.dart';
import '../widgets/club_nearby_sheet.dart';
import '../widgets/bike_marker.dart';
import '../widgets/vehicle_sprite.dart' show screenDir;
import '../widgets/emoji_marker.dart';
import '../widgets/compass_button.dart';
import '../widgets/speedometer.dart';
import '../logic/itinerary.dart' show formatDistance, formatDuration, formatTime;
import '../logic/lane_watch.dart';
import '../logic/navigation.dart';
import '../logic/radars.dart';
import '../logic/pois.dart';
import '../logic/road_snapper.dart';
import '../logic/simulation.dart';
import '../logic/track.dart';
import '../logic/weather.dart';
import '../logic/map_style.dart';
import '../services/battery_service.dart';
import '../services/poi_service.dart';
import '../services/weather_service.dart';
import '../models/trip.dart';
import '../models/trip_record.dart';
import '../services/history_service.dart';
import '../services/simulated_drive.dart';
import '../services/trip_service.dart';
import '../logic/speech.dart';
import '../logic/speed.dart';
import '../services/radar_service.dart';
import '../services/speed_service.dart';
import '../services/speed_fix_service.dart';
import '../services/voice_command_service.dart';
import '../services/voice_service.dart';
import '../services/app_settings.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'plan_screen.dart';
import 'na_rota_screen.dart';
import 'login_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';
import '../l10n/i18n.dart';
import '../widgets/toll_confirm_sheet.dart';
import '../services/media_service.dart';
import '../widgets/sim3d_view.dart';
import '../widgets/vehicle_sprite.dart';
import '../services/directions_service.dart';
import '../services/route_engine_service.dart';
import '../services/minimized_trip.dart';
import '../services/live_trip.dart';
import '../services/companion_service.dart';
import '../logic/trip_remaining.dart';
import '../widgets/share_pending_sheet.dart';
import 'share_trip_screen.dart';
import '../services/vias_service.dart';
import '../services/mini_map_service.dart';
import '../services/usage_service.dart';
import '../widgets/expedition_minimap.dart';

/// Tela de mapa/navegação. Três usos:
/// - expedição em grupo: [code] preenchido;
/// - navegação sozinho (tipo Waze): [code] nulo, com ou sem [trip];
/// - simulação da viagem: [simulate] = true com uma [trip] (nada é enviado).
class MapScreen extends StatefulWidget {
  const MapScreen({
    super.key,
    this.code,
    required this.uid,
    required this.userName,
    this.trip,
    this.simulate = false,
    this.simStart,
    this.startNavigation = false,
    this.resumed = false,
  });

  final String? code;
  final String uid;
  final String userName;
  final Trip? trip;
  final bool simulate;

  /// Simulação retomada depois de o Android fechar o app: ponto (0 a 1).
  final double? simStart;

  /// Rota retomada ao reabrir o app (o Android tinha fechado o UauGo): com o
  /// carro conectado, pergunta na tela dele se continua.
  final bool resumed;

  /// Expedição aberta pelo "Iniciar" do roteiro: liga a navegação assim
  /// que a rota do grupo chegar.
  final bool startNavigation;

  /// Azul da rota (o mesmo do Google Maps) e a borda escura em volta, para
  /// destacar sobre as vias coloridas da camada de trânsito.
  static const routeBlue = Color(0xFF1A73E8);
  static const routeBorder = Color(0xFF0B3D91);

  /// Rota no mapa noturno (01/12, pedido do Ricardo): ciano neon com
  /// contorno escuro, no celular (em pé e deitado), Android Auto e CarPlay.
  static const routeNeon = Color(0xFF00E5FF);
  static const routeNeonBorder = Color(0xFF00262B);

  @override
  State<MapScreen> createState() => _MapScreenState();
}

/// Estado da tela do mapa. Os campos e métodos estão agrupados por assunto
/// em seções "// ----" (bateria, radares, navegação, trânsito, histórico...).
class _MapScreenState extends State<MapScreen> with WidgetsBindingObserver {
  // ---- Bateria
  StreamSubscription<Position>? _gpsSub;
  bool _saving = false; // economia de bateria ligada agora
  bool _inBackground = false; // tela apagada / app minimizado

  /// GPS com o app fora da tela (minimizado ou tela apagada) só no comboio
  /// e com a opção "Compartilhar posição em segundo plano" ligada (o grupo
  /// continua vendo o piloto). Fora disso — navegando sozinho, "Só dirigir",
  /// simulação ou opção desligada — o GPS para ao sair do app e volta ao
  /// abrir: o app não gasta bateria esquecido. Navegando, a tela fica
  /// sempre ligada (_applyWakelock), então a navegação não depende disso.
  bool get _keepGpsInBackground =>
      _sim == null &&
      (LiveSos.active.value != null ||
          LiveTrip.active.value != null ||
          (_isExpedition && AppSettings.instance.backgroundShare.value) ||
          // 01/12: com o Android Auto, mesmo sem rota (o mapa do carro segue).
          CarService.instance.connected.value);

  /// Fora da tela E sem carro: só então o app economiza (para voz, alertas
  /// do Firestore, relógios). 01/12, regra do Ricardo: com o Android Auto
  /// conectado, nenhuma economia de segundo plano vale (o celular fica
  /// bloqueado no bolso e a tela é a do carro).
  bool get _bgIdle => _inBackground && !CarService.instance.connected.value;

  /// [_pauseWork] em vigor (desfeito por [_syncBackgroundWork]).
  bool _workPaused = false;

  /// Liga/desliga a economia conforme a tela e o carro.
  void _syncBackgroundWork() {
    final idle = _bgIdle;
    if (idle && !_workPaused) {
      _workPaused = true;
      _voiceCmd.stop();
      _pauseWork();
    } else if (!idle && _workPaused) {
      _workPaused = false;
      _resumeWork();
      _voiceCmd.start();
    }
  }


  /// O GPS atual roda no serviço com notificação fixa ("UauGo ativo")?
  bool _bgGps = false;

  /// Parado há tanto tempo em segundo plano = o piloto esqueceu o app aberto:
  /// o GPS desliga (volta sozinho ao abrir o app).
  static const _idleBackgroundLimit = Duration(minutes: 15);
  DateTime? _idleSince;

  /// (Re)inicia o GPS (1 s, ou 2 s na economia). Quando o GPS deve seguir
  /// com o app fora da tela ([_keepGpsInBackground]), já nasce no serviço com
  /// notificação fixa, AINDA COM O APP NA TELA: no Android 14+ o serviço de
  /// localização só pode começar com o app visível — ligado na saída do app
  /// ("inactive"), o Android recusava (SecurityException) e o grupo deixava
  /// de ver o piloto. Por isso ele também não é reiniciado ao sair.
  void _startGps() {
    // 09/12 (Ricardo: "celular bloqueado, o CarPlay para a rota e o GPS"):
    // no iPhone fora da tela o GPS desligado não volta (o iOS só deixa ligar
    // com o app na tela). Religar aqui (rota retomada pelo carro, carro
    // conectando, economia...) matava o GPS que estava funcionando. Fora da
    // tela mantém o que já está ligado; o modo é trocado ao voltar à tela.
    if (Platform.isIOS && _inBackground && _gpsSub != null) {
      _bgGps = _keepGpsInBackground;
      return;
    }
    _gpsSub?.cancel();
    _idleSince = null;
    final service = _keepGpsInBackground;
    _bgGps = service;
    _gpsSub = LocationService.track(
      saving: _saving,
      background: service,
      economical: false,
      notificationText: LiveSos.active.value != null
          ? tr('SOS: compartilhando sua localização em tempo real')
          : LiveTrip.active.value != null
              ? tr('Viagem compartilhada: quem tem o link vê sua posição')
          : tr('Compartilhando sua localização com o comboio'),
    ).listen((p) {
      _appGpsAt = DateTime.now();
      _onPosition(p);
    }, onError: (e) => _snack('GPS: $e'));
  }

  /// Última leitura do GPS do próprio app.
  DateTime _appGpsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 09/12 (Ricardo: o CarPlay parava com o iPhone bloqueado; no Android
  /// funcionava): o GPS do app pode parar com o celular bloqueado (o iOS
  /// não deixa religar fora da tela). O GPS da cena do CarPlay continua; sem
  /// leitura do app há 2,5 s, a navegação segue com ele.
  void _onCarGps(Position p) {
    if (!mounted || _sim != null) return;
    if (DateTime.now().difference(_appGpsAt) < const Duration(milliseconds: 2500)) return;
    _onPosition(p);
  }

  /// O SOS em tempo real ligou/desligou: o GPS entra ou sai do serviço com a
  /// notificação fixa, ainda com o app na tela.
  void _onLiveSos() {
    if (mounted && _sim == null && !_inBackground) _startGps();
  }

  /// A viagem ao vivo ligou/desligou: o GPS e o ícone do cartão da chegada.
  void _onLiveTrip() {
    _onLiveSos();
    if (mounted) setState(() {});
  }

  /// Fora da tela, o GPS precisa seguir: no iPhone o que já está ligado
  /// continua (o iOS não deixa religar com o app fora da tela); no Android
  /// liga no serviço.
  void _keepGpsGoing() {
    if (Platform.isIOS && _gpsSub != null) {
      _bgGps = true;
      return;
    }
    _startGps();
  }

  /// Desliga o GPS (e o serviço com a notificação fixa).
  void _stopGps() {
    _gpsSub?.cancel();
    _gpsSub = null;
    _bgGps = false;
  }

  /// Em segundo plano: desliga o GPS se o piloto está parado há muito tempo.
  void _checkIdleInBackground(Position p) {
    // Com o carro conectado o GPS nunca desliga (parado no trânsito com o
    // celular bloqueado, o CarPlay/Android Auto ficava sem posição).
    if (!_inBackground || LiveSos.active.value != null || LiveTrip.active.value != null ||
        CarService.instance.connected.value) {
      _idleSince = null;
      return;
    }
    if (p.speed > 1.5) {
      _idleSince = null;
      return;
    }
    _idleSince ??= DateTime.now();
    if (DateTime.now().difference(_idleSince!) > _idleBackgroundLimit) {
      debugPrint('GPS desligado: parado em segundo plano há 15 min');
      _stopGps();
    }
  }

  /// A economia de bateria ligou/desligou: refaz o GPS e o mapa.
  void _onSavingChanged() {
    final s = BatteryService.instance.saving.value;
    if (s == _saving || !mounted) return;
    setState(() => _saving = s);
    if (_sim == null && !_inBackground) _startGps();
    if (s) _snack(tr('🔋 Economia de bateria ligada'));
  }

  /// App fora da tela (minimizado ou tela apagada): para tudo que gasta
  /// bateria — GPS (salvo no comboio com a opção ligada, aí econômico),
  /// relógios (chuva, trânsito, bateria, gravação) e escutas do Firestore.
  /// Volta tudo ao abrir o app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasBackground = _inBackground;
    _inBackground = state != AppLifecycleState.resumed;
    // Comandos de voz: com o app na tela ou com o Android Auto (01/12: o
    // carro mantém o app em primeiro plano; antes o celular bloqueado
    // desligava a escuta e o comunicador).
    if (!_bgIdle) _voiceCmd.start();
    if (_sim == null) {
      // Saiu da tela: o GPS só continua se já está no serviço (comboio com
      // a opção ligada, ou Android Auto); senão, desliga.
      final left = state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden;
      // Android Auto navegando mas o GPS ainda no modo "só com a tela" (o
      // carro conectou com o celular já guardado): passa para o serviço em
      // vez de desligar. Sem isso o GPS parava e a rota não recalculava no
      // carro (relato de testador, 12/11).
      if (left && !_bgGps) _keepGpsInBackground ? _keepGpsGoing() : _stopGps();
      // De volta à tela: religa, ou troca de modo se a situação mudou.
      if (state == AppLifecycleState.resumed &&
          (_gpsSub == null || _bgGps != _keepGpsInBackground)) {
        _startGps();
      }
    }
    _syncBackgroundWork();
    if (!_inBackground && wasBackground) {
      _showPending();
      // Sem GPS em segundo plano, a última leitura ficou velha: o 3D não
      // continua "fora da rota" por causa dela (voltava sem a rota, 08/11).
      _off3d = false;
      _off3dCount = 0;
      final p = _me;
      if (mounted) setState(() {});
      if (p != null) _updateCamera(p, force: true);
    }
  }

  bool _simSaved = false;

  void _clearSimSaved() {
    if (_simSaved) ActiveTrip.clear();
    _simSaved = false;
  }

  /// Saiu da tela: para relógios e escutas do Firestore (e guarda a viagem).
  void _pauseWork() {
    // Sem serviço em segundo plano, o Android pode fechar o app na simulação.
    final sim = _sim, trip = _trip;
    if (sim != null && trip != null && MinimizedTrip.trip.value == null) {
      _simSaved = true;
      ActiveTrip.save(trip, simAt: sim.progress.value);
    }
    MediaService.instance.stop();
    _ticker?.cancel();
    // 26/11: com o carro conectado (celular travado) continua vendo se tem
    // internet: o carro avisa e troca o mapa pela estrada da rota.
    if (!CarService.instance.connected.value) _onlineTimer?.cancel();
    // 25/11: com o Android Auto/CarPlay o celular costuma ficar travado no
    // bolso; chuva e trânsito à frente continuam (no carro vale o mesmo que
    // no celular). O relógio da chuva nunca para: _checkRain decide (sem
    // carro e fora da tela, não consulta).
    if (!CarService.instance.connected.value) {
      _routeTrafficTimer?.cancel();
      _trafficTimer?.cancel();
    }
    _autosave?.cancel();
    _saveRecord();
    BatteryService.instance.stop();
    for (final s in _fireSubs) {
      s.cancel();
    }
    _fireSubs.clear();
    _hazardSub?.cancel();
    _hazardSub = null;
    _hazardCell = null;
  }

  /// Voltou à tela: religa relógios e escutas.
  void _resumeWork() {
    _clearSimSaved();
    if (AppSettings.instance.mediaControls.value) MediaService.instance.start();
    _listenExpedition();
    _startTimers();
    BatteryService.instance.start();
    if (_recorder != null) {
      _autosave?.cancel();
      _autosave =
          Timer.periodic(const Duration(minutes: 2), (_) => _saveRecord());
    }
  }

  /// Mapa escuro: pela opção ou, no automático, depois do pôr do sol.
  bool get _darkMap {
    final t = AppSettings.instance.mapTheme.value;
    if (t != MapTheme.auto) return t == MapTheme.night;
    final p = _me;
    return p == null
        ? DateTime.now().hour >= 18 || DateTime.now().hour < 6
        : isNight(DateTime.now(), p.latitude, p.longitude);
  }

  // Envio da posição ao grupo: no máximo 1 vez por minuto (o GPS só avisa
  // quando a moto anda 25 m, então parado não envia nada). Cada envio é
  // cobrado como 1 gravação + 1 leitura por membro no Firestore.
  static const _sendInterval = Duration(seconds: 10);

  final _svc = ExpeditionService.instance;
  final List<StreamSubscription> _subs = [];

  /// Escutas do Firestore da expedição (param com o app fora da tela).
  final List<StreamSubscription> _fireSubs = [];
  UauMapController? _map;
  Timer? _ticker;

  Expedition? _exp;
  List<Member> _members = [];
  List<Stop> _stops = [];
  List<SosAlert> _alerts = [];
  final Set<String> _seenAlerts = {};
  bool _alertsLoaded = false;

  List<LatLng> _route = [];
  String _routeSig = '';

  Position? _me;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- Alertas públicos (polícia, buraco, perigo, radar...). A distância
  // do aviso depende do tipo (radar: 1.000 m; demais: 500 m).
  final _hazardSvc = HazardService.instance;
  final _voice = VoiceService.instance;
  final _voiceCmd = VoiceCommandService.instance;
  // Último alerta marcado por voz (para "UauGo, cancelar").
  ({HazardType type, double lat, double lng, DateTime at})? _lastVoiceReport;

  // ---- Paradas do roteiro já anunciadas por voz
  final Set<String> _stopNearAnnounced = {};
  final Set<String> _stopArrived = {};

  // ---- Radares fixos (oficiais) e trechos de radar portátil da PRF
  final _radarSvc = RadarService.instance;
  String? _radarCell;
  List<FixedRadar> _radarsAround = []; // ~33 km em volta, para os avisos
  List<FixedRadar> _radarMarkers = []; // os mais próximos, para o mapa
  List<PrfStretch> _stretchesAround = [];
  final Map<int, int> _radarSpoken = {}; // radar -> avisos já falados
  DateTime _lastRadarAlert = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<int> _stretchAnnounced = {};
  final Map<RadarKind, BitmapDescriptor> _radarIcons = {};

  /// Postos policiais rodoviários perto (pins no mapa, como os radares).
  List<Poi> _policeMarkers = [];
  BitmapDescriptor? _policeIcon;
  /// Semáforos perto do piloto (só com "Semáforos" ligado nas configurações).
  List<(double, double)> _signalMarkers = [];
  BitmapDescriptor? _signalIcon;
  ({String emoji, String text, bool Function(Position) passed, VoidCallback? onTap, (double, double)? at})? _radarBanner;

  // ---- Visualização do mapa
  // Comboio: vista de cima (só a minha moto ou o grupo todo).
  // Solo: primeira pessoa, câmera inclinada atrás da moto, girando com ela.
  _MapView _view = _MapView.convoy;
  // 08/12: Comboio = sempre o grupo todo (o Solo mostra só o seu veículo).
  final bool _showAll = true;
  bool _follow = true; // a câmera acompanha (desliga ao arrastar o mapa)

  /// 24/11: próximos passos minimizados (deitado). O mapa ocupa a largura
  /// toda e os botões da borda vão junto; uma aba fina na direita restaura.
  /// Estático: vale até fechar o app, mesmo saindo e voltando ao mapa.
  Offset? _touchStart;
  double _bearing = 0;
  Position? _bearingFrom;
  DateTime _lastFit = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- Velocímetro e limite da via
  final _speedSvc = SpeedService.instance;
  final _limitTracker = LimitTracker();

  /// Correção da via levada adiante pela estrada (FixCarry, 01/12).
  final _fixCarry = FixCarry();
  final _speedAlerter = SpeedAlerter();
  RoadLimit? _roadLimit;
  double _speedMs = 0; // velocidade usada no velocímetro e nos alertas
  final _gpsGate = GpsGate();

  /// Posição de EXIBIÇÃO do veículo (road snapping). [_me] continua sendo a
  /// leitura original do GPS; esta só decide onde desenhar o ícone e o
  /// sentido da câmera (requisito 11).
  final _snapper = RoadSnapper();

  /// Relógio de 1 s: sem GPS (túnel), o ícone segue estimado.
  Timer? _drTimer;
  PositionSource? _lastShownSource;
  Position? _prevPos;
  Position? _limitsCheckedAt;
  Position? _radarMarkersAt;
  Position? _lastSentPos;
  List<(double, double)> _routeRecs = [];

  /// A rota é só a ligação das paradas em linha reta (roteiro sem traçado).
  /// 19/12 (revisão da Play): essa linha não segue as ruas, então não vai
  /// para a tela do carro como rota.
  bool _routeStraight = false;

  /// O que a tela do carro recebe como rota: nada quando é linha reta.
  List<(double, double)> get _carRoute =>
      _routeStraight ? const [] : _routeRecs;

  double? _riderAlong; // quanto já percorreu da rota (m)
  ({double along, double offset, double bearing})? _proj;

  // ---- Narração do trajeto (curva a curva)
  TurnByTurn? _nav;
  String _navSig = '';
  bool _navSynced = false;
  int _offRouteCount = 0;
  bool _offRoute = false;

  /// 09/12: 1ª leitura boa do GPS da rota já conferida (a saída da rota
  /// pode ter vindo de uma posição velha ou da rede, longe de onde está).
  bool _startChecked = false;
  StreamSubscription? _hazardSub;
  String? _hazardCell;
  List<Hazard> _hazards = [];
  final Map<HazardType, BitmapDescriptor> _hazardIcons = {};
  final Map<String, int> _announced = {}; // alerta -> avisos já falados
  final Set<String> _voted = {}; // já votados por este usuário
  Hazard? _shownHazard;
  bool _shownManually = false;
  // "Ainda está lá?": alertas por onde o piloto passou perto (< 150 m), os
  // que já foram perguntados e a pergunta na tela agora.
  final Set<String> _passedNear = {};
  final Set<String> _askedHazards = {};
  Hazard? _askHazard;

  /// Radar da base sem limite e sem sentido (não é falado): ao passar por
  /// ele navegando, pergunta se existe (pedido de 04/11, feito em 08/11).
  FixedRadar? _askRadar;
  final _radarNear = <int>{};
  final _radarAsked = <int>{};
  /// Quando foi a última pergunta "o radar existe?" (no máximo 1 a cada
  /// [_radarAskGap] e [_radarAskMax] por viagem, para não perguntar em todo
  /// radar de uma cidade sem limite cadastrado).
  DateTime? _radarAskAt;
  int _radarAskCount = 0;
  static const _radarAskGap = Duration(minutes: 15);
  static const _radarAskMax = 2;
  Timer? _askRadarTimer;
  Timer? _askTimer;

  // ---- Clube
  String? _clubId;
  NearbyMember? _passingSuggestion;
  Position? _lastClubCheckPos;
  final Set<String> _suggestedMembers = {};

  // ---- Ícones das motos
  BikeProfile _myBike = const BikeProfile();
  final Map<String, BitmapDescriptor> _bikeIcons = {};
  final Set<String> _bikePending = {};

  List<Hazard> get _activeHazards =>
      _hazards.where((h) => h.isActive).toList();

  String get _code => widget.code ?? '';

  /// Expedição em grupo de verdade (envia posição, SOS, membros...).
  bool get _isExpedition => widget.code != null && !widget.simulate;

  // ---- Viagem sem expedição (navegação sozinho) ou simulação
  Trip? _trip;
  SimulatedDrive? _sim;
  RouteWalker? _walker;

  // Sem rota: a via em que o piloto está, à frente (ahead_path.dart). Os
  // avisos valem só sobre ela, como se fosse a rota; no túnel a estimativa
  // de posição segue o desenho dela (03/12).
  RouteWalker? _aheadPath;
  ({double along, double offset, double bearing})? _aheadProj;
  bool _aheadBusy = false;
  DateTime _aheadAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _rerouting = false;
  DateTime _lastReroute = DateTime.fromMillisecondsSinceEpoch(0);
  double _zoomOffset = 0; // botões + e − (somam ao zoom de acompanhamento)
  /// Zoom do mapa navegando (2D). Era 20 (o mais perto, 08/11): com a
  /// inclinação de 65° mostrava só ~100 m de rua. 23/11: começa em 18,5,
  /// que mostra cerca de 3x mais área em volta (quarteirões e a próxima
  /// conversão) sem perder o nome das ruas; o + ainda chega a 20. Um valor só
  /// para todos os modos do mapa 2D (o 3D não usa este zoom).
  static const _navZoomMax = 20.0;
  static const _navZoomBase = 18.5;

  // v2: estrada em 3D, em primeira pessoa, por cima do mapa. Pinça para
  // afastar volta ao mapa de cima; zoom bem perto no mapa volta para o 3D.
  final _sim3d = Sim3DController();
  bool _show3d = false;
  String _sim3dSig = '';

  // Trecho da rota enviado ao 3D (rotas acima de [_win3dLimit] m).
  static const _win3dLimit = 90000.0;
  int _win3dFrom = 0, _win3dTo = 0;
  double _win3dStart = 0, _win3dEnd = 0;
  RouteWalker? _win3dWalker;
  /// v2: 3D sempre, só mapa, ou mapa que vira 3D perto de saídas/bifurcações.
  /// Começa no híbrido; depois vale sempre a escolha salva do piloto.
  _Mode3d _mode3d = _Mode3d.map;
  /// Pinça/zoom do piloto: o modo "nas saídas" não troca sozinho por um tempo.
  DateTime _manual3dUntil = DateTime(0);
  DateTime _alerts3dAt = DateTime(0);

  /// Navegação ativa (narração, painel de manobras, recálculo). Na
  /// expedição começa desligada e o piloto toca em "Iniciar navegação".
  bool _navigating = false;
  bool _simStarted = false;

  @override
  void initState() {
    super.initState();
    OfflineMap.active.addListener(_onOfflineMap);
    LiveSos.active.addListener(_onLiveSos);
    LiveTrip.active.addListener(_onLiveTrip);
    CompanionService.instance.load().then((_) {
      if (!AuthService.isAnonymous) CompanionService.instance.refresh().catchError((_) {});
    });
    CompanionService.instance.pending.addListener(_showPending);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showPending());
    if (AppSettings.instance.mediaControls.value) MediaService.instance.start();
    if (_isExpedition) {
      _listenExpedition();
    } else {
      _trip = widget.trip;
      if (_trip != null) _onStops(_trip!.stops);
      if (_trip != null && !widget.simulate) ActiveTrip.save(_trip!);
      // Navegando sozinho, a câmera começa em primeira pessoa e a navegação
      // já está ativa (o piloto tocou em "Iniciar" na prévia).
      _view = _MapView.solo;
      if (!widget.simulate) {
        _navigating = true;
        // A narração fica como o piloto deixou (antes religava a cada rota
        // e "toda rota tem que tirar o som", testador 16/11).
      }
    }
    final trip = _trip;
    if (widget.simulate && trip != null && trip.plan.polyline.isNotEmpty) {
      final sim = SimulatedDrive(
        RouteWalker([
          for (final p in decodePolyline(trip.plan.polyline))
            (p.latitude, p.longitude)
        ]),
        speedMs: trip.averageSpeed,
        // Velocidade de cada trecho pelo limite da via (como um piloto real).
        // Com a direção da moto: evita pegar o limite da via marginal.
        targetSpeedAt: (lat, lng, bearing) {
          final l = _speedSvc.lookup(lat, lng, bearing, 20);
          if (l == null) {
            // Sem limite conhecido: perto de manobras (cidade) anda a 45 km/h;
            // com a média da viagem (82 km/h numa rota de rodovia) a
            // simulação passava a 82 nas ruas e a voz vinha cedo demais (09/11).
            final steps = _nav?.steps ?? const <NavStep>[];
            final city = steps.any((s) =>
                !s.isSilent && distanceMeters(lat, lng, s.lat, s.lng) < 700);
            return city ? min(trip.averageSpeed, 45 / 3.6) : trip.averageSpeed;
          }
          return l.kmh / 3.6 * (l.estimated ? 0.85 : 0.95);
        },
      );
      _sim = sim;
      _subs.add(sim.positions.listen(_onPosition));
      // Começa parada no ponto de saída: o piloto toca em "Iniciar simulação".
      sim.paused.value = true;
      sim.start();
      if (widget.simStart != null) {
        sim.seek(widget.simStart!);
        _simStarted = true;
        sim.paused.value = false;
      }
      // Voz acompanha a velocidade da simulação (fala mais rápido e não
      // acumula frases atrasadas).
      _voice.setFastMode(sim.multiplier.value);
      sim.multiplier.addListener(() => _voice.setFastMode(sim.multiplier.value));
    } else {
      // GPS: normal ou econômico (refeito quando a economia liga/desliga).
      _startGps();
      BatteryService.instance.saving.addListener(_onSavingChanged);
    }
    BatteryService.instance.start();
    WidgetsBinding.instance.addObserver(this);
    _startTimers();
    _loadHazardIcons();
    _voice.init();
    // Comandos de voz (opcional, Configurações → Acessibilidade).
    _subs.add(_voiceCmd.commands.listen((c) {
      CarService.instance.keepScreensMoving();
      _onVoiceCommand(c);
    }));
    // Botões da tela do carro (Android Auto).
    _subs.add(CarService.instance.actions.listen(_onCarAction));
    _subs.add(CarService.instance.carGps.listen(_onCarGps));
    CarService.instance.connected.addListener(_onCarConnected);
    // Rota retomada depois de o Android fechar o app: pergunta no carro.
    if (widget.resumed && !widget.simulate) {
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted && CarService.instance.connected.value) _askResumeOnCar();
      });
    }
    _voiceCmd.mapOpen = true;
    _voiceCmd.start();
    _radarSvc.index.addListener(_onRadarIndex);
    PoiService.instance.loaded.addListener(_onPoisLoaded);
    _radarSvc.init();
    SpeedFixService.instance.start();
    SpeedFixService.instance.fixes.addListener(_onSpeedFixes);
    _sim3d.shown.addListener(_onShown3d);
    // Minimapa do 3D: começa ligado; a escolha do piloto fica guardada.
    SharedPreferences.getInstance().then((p) => _sim3d.mini(p.getBool('mini3d') ?? true));
    _sim3d.onMini = (on) =>
        SharedPreferences.getInstance().then((p) => p.setBool('mini3d', on));
    _speedSvc.loadSettings();
    // "Minhas viagens": grava o caminho e as estatísticas no celular.
    _startRecording();
    // Tela: sempre ligada navegando; no resto, pela opção (Configurações → Tela).
    _applyWakelock();
    AppSettings.instance.keepScreenOn.addListener(_applyWakelock);
    AppSettings.instance.maxBrightnessNav.addListener(_applyWakelock);
    SharedPreferences.getInstance().then((prefs) {
      // "Mapa + 3D nas saídas" está oculto por enquanto: quem tinha escolhido
      // volta para o mapa.
      final m = _Mode3d.shown.where((x) => x.name == prefs.getString('mode3d'));
      if (mounted) _setMode3d(m.isNotEmpty ? m.first : _Mode3d.map, save: false);
    });
    if (_isExpedition) {
      SharedPreferences.getInstance().then((prefs) {
        if (prefs.getString('mapView') == _MapView.solo.name && mounted) {
          setState(() => _view = _MapView.solo);
        }
        final mini = prefs.getBool('expMiniMap');
        if (mini != null && mounted) {
          setState(() => _miniMapOn = mini);
        }
      });
    }
    ProfileService.load().then((b) {
      if (mounted) setState(() => _myBike = b);
      // 08/12 (Ricardo): quem compartilhou a viagem aparecia para os outros
      // com o veículo padrão (moto amarela): o veículo só era publicado ao
      // entrar pela tela inicial. Agora sempre que abre a expedição.
      if (_isExpedition) _svc.updateBike(_code, widget.uid, b);
    });
    // Tabela de pedágios (valor e regra da moto por praça, para a voz).
    TollService.instance.table().then((t) => _tollTable = t);
    UserService.loadClubId().then((id) {
      if (mounted) setState(() => _clubId = id);
    });
  }

  /// A cada ~10 km rodados, verifica se há um membro do clube por perto
  /// (até 25 km) que aceita avisos de passagem, e sugere avisá-lo.
  Future<void> _checkClubPassing(Position p) async {
    if (_clubId == null || _passingSuggestion != null || _sim != null) return;
    final last = _lastClubCheckPos;
    if (last != null &&
        Geolocator.distanceBetween(
                last.latitude, last.longitude, p.latitude, p.longitude) <
            10000) {
      return;
    }
    _lastClubCheckPos = p;
    try {
      final list = await ClubService.instance.nearby(
        clubId: _clubId!,
        lat: p.latitude,
        lng: p.longitude,
        purpose: ClubPurpose.passing,
      );
      for (final m in list) {
        if (m.distanceKm <= 25 && _suggestedMembers.add(m.uid)) {
          if (mounted) setState(() => _passingSuggestion = m);
          break;
        }
      }
    } catch (_) {
      // Sem sinal: tenta de novo nos próximos 10 km.
      _lastClubCheckPos = null;
    }
  }

  /// Ações do clube (pedir ajuda, avisar passagem).
  void _showClubActions() {
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(Icons.sos, color: Colors.red),
            title: Text(tr('Pedir ajuda ao membro mais próximo')),
            onTap: () {
              Navigator.pop(ctx);
              showClubNearbySheet(context,
                  clubId: _clubId!, purpose: ClubPurpose.help, position: _me);
            },
          ),
          ListTile(
            leading: Icon(Icons.waving_hand_outlined),
            title: Text(tr('Avisar membros que estou passando')),
            onTap: () {
              Navigator.pop(ctx);
              showClubNearbySheet(context,
                  clubId: _clubId!,
                  purpose: ClubPurpose.passing,
                  position: _me);
            },
          ),
        ]),
      ),
    );
  }

  /// Gera (uma vez) e guarda o marcador com a foto/ícone da moto.
  /// [heading] (membros): rumo do veículo, para a vista do desenho sem foto.
  BitmapDescriptor? _bikeIcon(String name, BikeProfile bike,
      {bool isMe = false, double? heading}) {
    final dir = heading == null || bike.photoUrl != null
        ? 0
        : screenDir(heading, _mapBearing.value);
    final key = '$name|${bike.cacheKey}|$isMe|$dir';
    final cached = _bikeIcons[key];
    if (cached != null) return cached;
    if (_bikePending.add(key)) {
      bikeMarker(name: name, bike: bike, isMe: isMe, dir: dir).then((icon) {
        if (mounted) setState(() => _bikeIcons[key] = icon);
      }).catchError((_) {});
    }
    return null;
  }

  /// Abre "Meu veículo" e atualiza o ícone no mapa.
  Future<void> _editBike({bool view3d = false}) async {
    final b = await Navigator.of(context).push<BikeProfile>(
        MaterialPageRoute(builder: (_) => ProfileScreen(showView3d: view3d)));
    if (b == null) return;
    setState(() => _myBike = b);
    _svc.updateBike(_code, widget.uid, b);
  }

  /// Prepara os ícones dos alertas da comunidade (emoji em círculo colorido).
  Future<void> _loadHazardIcons() async {
    for (final t in HazardType.values) {
      try {
        _hazardIcons[t] = await emojiMarker(t.emoji, t.color);
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _autoRecenterTimer?.cancel();
    // Saiu do mapa por vontade própria; o Android fechar o app não passa aqui.
    if (!_isExpedition && _sim == null) ActiveTrip.clear();
    // Simulação retomada e encerrada: apaga a guardada (senão reabria sozinha).
    if (widget.simulate && MinimizedTrip.trip.value == null) ActiveTrip.clear();
    _clearSimSaved();
    LiveSos.active.removeListener(_onLiveSos);
    LiveTrip.active.removeListener(_onLiveTrip);
    CompanionService.instance.pending.removeListener(_showPending);
    LiveTrip.mapClosed();
    OfflineMap.active.removeListener(_onOfflineMap);
    _onlineTimer?.cancel();
    // 01/12: o teste de internet para com o mapa fechado; o último "sem
    // internet" não pode ficar preso na tela do carro.
    CarService.instance.offline(false);
    CarService.instance.upcoming.value = const [];
    _routeTrafficTimer?.cancel();
    CarService.instance.connected.removeListener(_onCarConnected);
    _askTollTimer?.cancel();
    _blinkTimer?.cancel();
    MediaService.instance.stop();
    _glideTimer?.cancel();
    _drTimer?.cancel();
    for (final s in [..._subs, ..._fireSubs]) {
      s.cancel();
    }
    _voiceCmd.cancelDestination();
    _voiceCmd.mapOpen = false;
    // Outro mapa já aberto (troca de mapa): a escuta continua para ele.
    if (!_voiceCmd.mapOpen) _voiceCmd.stop();
    CarService.instance.clear();
    _gpsSub?.cancel();
    BatteryService.instance.saving.removeListener(_onSavingChanged);
    BatteryService.instance.stop();
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _memberTimer?.cancel();
    _hazardSub?.cancel();
    _askTimer?.cancel();
    _askRadarTimer?.cancel();
    _radarSvc.index.removeListener(_onRadarIndex);
    SpeedFixService.instance.fixes.removeListener(_onSpeedFixes);
    _sim3d.shown.removeListener(_onShown3d);
    PoiService.instance.loaded.removeListener(_onPoisLoaded);
    _sim?.dispose();
    if (_sim != null) {
      _voice.stop();
      _voice.setFastMode(1);
    }
    AppSettings.instance.keepScreenOn.removeListener(_applyWakelock);
    AppSettings.instance.maxBrightnessNav.removeListener(_applyWakelock);
    WakelockPlus.disable();
    _setMaxBrightness(false);
    _trafficTimer?.cancel();
    _trafficBannerTimer?.cancel();
    _autosave?.cancel();
    _rainTimer?.cancel();
    _saveRecord(); // guarda a viagem ao sair do mapa
    super.dispose();
  }

  /// Escuta a expedição no Firestore: dados, membros, paradas e SOS.
  void _listenExpedition() {
    if (!_isExpedition || _fireSubs.isNotEmpty) return;
    _fireSubs
      ..add(_svc.watchExpedition(_code).listen((e) {
        if (e != null) {
          _hadExpedition = true;
        } else if (_hadExpedition) {
          _onExpeditionEnded(); // o líder encerrou para todos
          return;
        }
        final oldCaptain = _exp?.captainId;
        setState(() => _exp = e);
        if (e != null && oldCaptain != null && oldCaptain != e.captainId) {
          _onCaptainChanged(e.captainId);
        }
        _updateRoute();
        _maybeUpgradeRoute();
      }))
      ..add(_svc.members(_code).listen(_onMembers))
      ..add(_svc.stops(_code).listen((s) {
        _onStops(s);
        _stopsLoaded = true;
        _maybeUpgradeRoute();
      }))
      ..add(_svc.activeAlerts(_code).listen(_onAlerts))
      ..add(_svc.requests(_code).listen(_onRequests))
      ..add(_svc.helps(_code).listen(_onHelps));
  }

  /// Relógios da tela: textos "há X min", chuva e trânsito (só com o app
  /// na tela; param em _pauseWork).
  void _startTimers() {
    _onlineTimer?.cancel();
    // A cada 10 s: o aviso "sem conexão" aparece em 10-20 s e some na
    // primeira resposta (antes 30 s, até 1 min para perceber).
    _onlineTimer =
        Timer.periodic(const Duration(seconds: 10), (_) => _checkOnline());
    _checkOnline();
    _routeTrafficTimer?.cancel();
    _routeTrafficTimer =
        Timer.periodic(const Duration(minutes: 5), (_) => _refreshRouteTraffic());
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    // Chuva à frente (opção): no intervalo do servidor (config.json "chuva",
    // padrão 5 min; a 1ª em 20 s, com o GPS estável). O relógio bate a cada
    // minuto para uma troca de intervalo no servidor valer na hora.
    _rainTimer?.cancel();
    _rainTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (DateTime.now().difference(_lastRainCheck) >=
          Duration(minutes: MapSource.rain.everyMin) - const Duration(seconds: 5)) {
        _checkRain();
      }
    });
    Future.delayed(const Duration(seconds: 20), _checkRain);
    // Navegando sozinho (opção de trânsito): a cada 5 min (a 1ª em 30 s).
    _trafficTimer?.cancel();
    // Com o motor próprio, quem chama é o trânsito da rota (_onRouteDelay).
    if (!_isExpedition && !widget.simulate && _trip != null &&
        !RouteEngineService.enabled) {
      _trafficTimer =
          Timer.periodic(const Duration(minutes: 5), (_) => _checkTraffic());
      Future.delayed(const Duration(seconds: 30), _checkTraffic);
    }
  }

  /// Hora (deste celular) em que chegou a última posição de cada piloto: a
  /// estimativa anda a partir daí (o relógio de cada celular pode diferir).
  final _memberSeen = <String, (double, double, DateTime)>{};
  Timer? _memberTimer;
  int _memberTick = 0;

  void _onMembers(List<Member> list) {
    final now = DateTime.now();
    for (final m in list) {
      if (!m.hasLocation) continue;
      final o = _memberSeen[m.uid];
      if (o == null || o.$1 != m.lat || o.$2 != m.lng) {
        _memberSeen[m.uid] = (m.lat!, m.lng!, now);
      }
    }
    setState(() => _members = list);
    // Enquanto alguém do grupo anda, redesenha a cada 2 s com a posição
    // estimada (a moto não fica parada esperando o próximo envio).
    _memberTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || _inBackground) return;
      if (_members.any((m) => m.uid != widget.uid && _memberMoving(m))) {
        setState(() => _memberTick++);
      }
    });
  }

  bool _memberMoving(Member m) => m.hasLocation && !m.isStale && m.speed >= 2;

  /// Posição estimada do piloto: a última recebida, avançada pela velocidade
  /// e pelo rumo dele desde que chegou, por até 30 s.
  LatLng _memberPos(Member m) {
    final raw = LatLng(m.lat!, m.lng!);
    final seen = _memberSeen[m.uid];
    if (!_memberMoving(m) || seen == null) return raw;
    final secs = DateTime.now().difference(seen.$3).inMilliseconds / 1000;
    if (secs <= 0) return raw;
    final d = m.speed * min(secs, 30.0);
    final h = m.heading * pi / 180;
    final dLat = d * cos(h) / 111320;
    final dLng = d * sin(h) / (111320 * cos(m.lat! * pi / 180));
    return LatLng(m.lat! + dLat, m.lng! + dLng);
  }

  /// Tipo do veículo desenhado na pista 3D (veja vehicle() na página).
  static String _vehicle3d(BikeStyle s) => switch (s) {
        BikeStyle.tricycle => 'trike',
        BikeStyle.car || BikeStyle.suv || BikeStyle.jeep => 'car',
        BikeStyle.pickup => 'pickup',
        BikeStyle.motorhome => 'van',
        BikeStyle.bus => 'bus',
        BikeStyle.truck || BikeStyle.bitrain => 'truck',
        _ => 'moto',
      };

  /// Outros pilotos para a pista 3D (a cada 2 s, com a posição estimada).
  DateTime _riders3dAt = DateTime(0);
  void _feedRiders3d() {
    if (!_isExpedition) return;
    final now = DateTime.now();
    if (now.difference(_riders3dAt).inMilliseconds < 2000) return;
    _riders3dAt = now;
    _sim3d.riders([
      for (final m in _members)
        if (m.uid != widget.uid && m.hasLocation && !m.isStale)
          () {
            final p = _memberPos(m);
            return <String, Object?>{
              'id': m.uid,
              'n': m.name,
              'c': m.bike.color & 0xFFFFFF,
              'v': _vehicle3d(m.bike.style),
              'la': p.latitude,
              'lo': p.longitude,
            };
          }()
    ]);
  }

  /// Tela sempre ligada navegando (a navegação não roda com o app fora da
  /// tela) ou na simulação; no resto, conforme a configuração.
  /// Também aplica o brilho máximo ao navegar (Configurações → Tela).
  void _applyWakelock() {
    // 08/12 (Ricardo: o iPhone esquentava muito com o CarPlay): com o
    // CarPlay ligado a navegação roda pela tela do carro; o celular não
    // precisa ficar aceso no brilho máximo desenhando um segundo mapa.
    final car = Platform.isIOS && CarService.instance.connected.value;
    final nav = (_navigating || _sim != null) && !car;
    AppSettings.instance.keepScreenOn.value || nav
        ? WakelockPlus.enable()
        : WakelockPlus.disable();
    _setMaxBrightness(nav && AppSettings.instance.maxBrightnessNav.value);
  }

  bool? _maxBright;

  /// Brilho só da janela do UauGo: não mexe no ajuste do celular e volta
  /// sozinho ao sair do app.
  void _setMaxBrightness(bool on) {
    if (_maxBright == on) return;
    _maxBright = on;
    final b = ScreenBrightness.instance;
    (on ? b.setApplicationScreenBrightness(1.0) : b.resetApplicationScreenBrightness())
        .catchError((_) {});
  }

  // ------------------------------------------------------------ eventos

  /// Nova posição do GPS (ou da simulação): tudo que depende da posição
  /// acontece aqui, nesta ordem. Veja docs/ARQUITETURA.md, seção 4.
  void _onPosition(Position p) {
    // 02/12: leitura absurda (erro de quilômetros: GPS dentro de casa deu
    // um ponto no oceano a 17 km de altitude): descarta, sempre. Antes, sem
    // posição anterior, ela virava a posição e a rota nem era calculada.
    // Altitude estranha sozinha não descarta (alguns GPS erram só ela).
    if (_sim == null && (p.accuracy > 5000 || (p.altitude > 9000 && p.accuracy > 100))) return;
    if (_sim == null) LiveSos.push(p);
    if (_sim == null) LiveTrip.push(p, _liveInfo);
    // Leitura ruim com o veículo parado (local coberto): a posição anda
    // sozinha e inventa velocidade. Mantém o último lugar e mostra 0.
    if (_sim == null && _me != null &&
        !_gpsGate.accept(p.accuracy, DateTime.now(),
            navigating: _navigating || _isExpedition)) {
      if (_speedMs != 0) setState(() => _speedMs = 0);
      // 15/12 (foto do Ricardo: CarPlay com a rota e sem o cartão da
      // manobra, parado dentro de casa): GPS ruim parado descartava todas as
      // leituras e o carro nunca recebia o estado da navegação. Manda a
      // última posição boa (no máximo 1 vez por segundo).
      _sendToCar(_me!);
      return;
    }
    if (_sim == null) _checkIdleInBackground(p);
    // Mudou a situação com o app na tela (entrou no comboio, ligou o Android
    // Auto...): troca o GPS para/do serviço agora, enquanto o Android deixa.
    if (_sim == null && !_inBackground && _bgGps != _keepGpsInBackground) {
      Future.microtask(() {
        if (mounted && !_inBackground) _startGps();
      });
    }
    // Road snapping primeiro: leitura impossível (km de salto sem tempo
    // para isso) é descartada pelo app inteiro — não mexe no velocímetro,
    // não "sai da rota", não dispara avisos (painel do carro, 16/11).
    _feedSnapper(p);
    if (_snapper.lastFixIgnored) {
      if (kDebugMode) debugPrint('UauGoPos: leitura ignorada (impossível)');
      return;
    }
    _countDrive(p);
    // Minimizado / tela apagada: guarda a posição sem redesenhar a tela
    // (a voz, os avisos e a gravação continuam).
    // Posição na rota: calculada uma vez por leitura e usada pela voz,
    // radares, limite da via e avisos à frente.
    _proj = _walker?.project(p.latitude, p.longitude,
        around: (_proj?.offset ?? 1e9) < 200 ? _proj!.along : null,
        // Simulação também: o rumo dela é exato e separa as duas pistas de
        // um retorno na mesma avenida.
        heading: p.speed > 3 && p.heading >= 0 ? p.heading : null);
    _refreshAhead(p);
    if (_inBackground) {
      _me = p;
      // Com o carro, o grupo continua vendo a posição (01/12).
      if (CarService.instance.connected.value) {
        _lead = _leadMeters(p);
        _lastSentPos = p;
        _svc.updateLocation(_code, widget.uid, p);
      }
    } else {
      setState(() => _me = p);
      _lead = _leadMeters(p);
      _glideMeTo(_shownPoint(p));
    }
    _updateSpeed(p);
    if (!_simSeeking) {
      // Pedágio da rota avisado agora: o resto espera a próxima leitura
      // (um posto policial logo depois apagava o aviso de Limeira, 12/11).
      if (!_checkRoutePlazas(p)) _checkPois(p);
      _checkHalfway();
    }
    if (!_inBackground) _updateCamera(p);
    if (!_inBackground) _autoExit3d(p);
    // A cena 3D também alimenta o carro, mesmo com o celular apagado.
    if (!_inBackground || CarService.instance.connected.value) _feed3d();
    if (kDebugMode && _sim != null) _logTest();
    // Grava o caminho (só no celular) na expedição ou navegando.
    if (_isExpedition || _navigating) {
      _recorder?.add(p.latitude, p.longitude, _speedMs, p.timestamp);
    }
    // Envio ao grupo: andando, a cada 10 s ou 200 m (o que vier antes);
    // parado, só a cada 5 min. Antes era 1x/min: a 90 km/h o grupo via o
    // piloto 1,5 km atrás de onde ele estava (07/11).
    final now = DateTime.now();
    final elapsed = now.difference(_lastSent);
    final last = _lastSentPos;
    final moved = last == null
        ? double.infinity
        : distanceMeters(
            last.latitude, last.longitude, p.latitude, p.longitude);
    if (_isExpedition &&
        ((elapsed >= _sendInterval && moved >= 20) ||
            (elapsed >= const Duration(seconds: 3) && moved >= 200) ||
            elapsed >= const Duration(minutes: 5))) {
      _lastSent = now;
      _lastSentPos = p;
      _svc.updateLocation(_code, widget.uid, p);
    }
    _sendToCar(p);
    // Fora da tela: só a posição para o comboio (no modo carro, segue tudo).
    if (_bgIdle) return;
    // Arrastando a barra da simulação: nada de avisos até soltar.
    if (_simSeeking) return;
    _checkStoppedOnShoulder(p);
    _watchHazardsAround(p);
    _checkHazardProximity(p);
    _updateRadarsAround(p);
    _checkRadars(p);
    _narrate(p);
    _checkStops(p);
    _checkClubPassing(p);
  }

  // ------------------------------------------------------------ alertas públicos

  /// Troca a escuta de alertas quando o piloto muda de célula (~11 km).
  void _watchHazardsAround(Position p) {
    final (la, lo) = HazardService.cellOf(p.latitude, p.longitude);
    final key = HazardService.cellKey(la, lo);
    if (key == _hazardCell) return;
    _hazardCell = key;
    _hazardSub?.cancel();
    _hazardSub = _hazardSvc
        .watchAround(p.latitude, p.longitude)
        .listen((list) {
      setState(() => _hazards = list);
      _sendHazardsToCar();
    }, onError: (Object e) {
      // 28/12: a escuta caía com um erro e os alertas da comunidade só
      // voltavam na próxima célula (~11 km). Liga de novo em 15 s.
      debugPrint('Alertas da comunidade: $e');
      Future.delayed(const Duration(seconds: 15), () {
        if (mounted && _hazardCell == key) _hazardCell = null;
      });
    });
  }

  /// Alertas da comunidade à frente: avisa (voz/tela) e mostra a faixa com
  /// os botões "ainda está lá / não está mais".
  void _checkHazardProximity(Position p) {
    final shown = _shownHazard;
    if (shown != null && !_shownManually) {
      final d = Geolocator.distanceBetween(
          p.latitude, p.longitude, shown.lat, shown.lng);
      // Já passou do ponto: fecha o aviso (logo depois, a 30 m).
      final behind = d > 30 && !_isAhead(p, shown);
      if (behind || d > 2200 || !shown.isActive) {
        setState(() => _shownHazard = null);
      }
    }
    _askIfPassed(p);
    // Polícia e radar móvel: distância e quantidade de avisos configuráveis
    // (ex.: 1000 m, 2 vezes -> a 1000 e a 500 m). Demais perigos: 1 aviso.
    final prefs = AppSettings.instance.alerts.value;
    for (final h in _activeHazards) {
      if (h.createdBy == widget.uid) continue;
      // Radar fixo marcado por piloto que já entrou no arquivo de radares
      // (08/11): o aviso de radar (com limite) já cobre; não fala duas vezes.
      if (h.type == HazardType.fixedRadar &&
          _radarsAround.any((r) => distanceMeters(r.lat, r.lng, h.lat, h.lng) < 60)) {
        continue;
      }
      final (range, repeats) = switch (h.type) {
        HazardType.police => (prefs.policeMeters.toDouble(), prefs.policeRepeats),
        HazardType.radar => (prefs.radarMeters.toDouble(), prefs.radarRepeats),
        _ => h.type.alertPlan(moto: _myBike.style.isMoto),
      };
      final thresholds = alertThresholds(range, repeats);
      final done = _announced[h.id] ?? 0;
      if (done >= thresholds.length) continue;
      final d =
          Geolocator.distanceBetween(p.latitude, p.longitude, h.lat, h.lng);
      if (d > range || !_isAhead(p, h) || !_sameSide(p, h)) continue;
      // 20/12: com traçado (rota ou via à frente), só o que está sobre ele,
      // à frente, na mesma pista e no mesmo sentido (antes valia o cone à
      // frente: pegava a pista oposta da avenida e a alça ao lado).
      final path = _alertPath();
      if (path != null) {
        if (aheadOnPath(path.$1, path.$2, h.lat, h.lng, side: 30, range: range + 50) ==
                null ||
            !_onRouteRoad('h${h.id}', h.lat, h.lng, path.$1)) {
          continue;
        }
      }
      final next = nextAlert(d, done, thresholds);
      if (next == null) continue;
      // Um alerta novo só aparece se não houver outro na tela.
      if (done == 0 && _shownHazard != null) continue;
      _announced[h.id] = next;
      HapticFeedback.heavyImpact();
      if (_speak(h.type.name)) {
        _voice.alert(hazardSpeech(h.type.spoken, d));
      } else {
        SystemSound.play(SystemSoundType.alert);
      }
      if (done == 0) {
        setState(() {
          _shownHazard = h;
          _shownManually = false;
        });
      }
      break;
    }
  }

  // ------------------------------------------------------------ radares

  /// Postos/semáforos de um estado acabaram de carregar: redesenha já
  /// (sem esperar o piloto andar 200 m).
  void _onPoisLoaded() {
    _radarMarkersAt = null;
    final p = _me;
    if (p != null) _updateRadarsAround(p);
  }

  /// A base de radares foi (re)carregada: refaz a lista de radares perto.
  void _onRadarIndex() {
    _radarCell = null; // força recalcular com os dados novos
    final p = _me;
    if (p != null) _updateRadarsAround(p);
    if (_radarIcons.isEmpty) _loadRadarIcons();
  }

  /// Prepara os ícones dos radares no mapa.
  Future<void> _loadRadarIcons() async {
    // Vermelho: chama atenção (o azul se confundia com a estrada).
    final radarRed = Colors.red.shade700;
    _radarIcons[RadarKind.fixed] = await emojiMarker('📸', radarRed);
    _radarIcons[RadarKind.section] = await emojiMarker('⏱️', radarRed);
    _radarIcons[RadarKind.redLight] = await emojiMarker('🚦', radarRed);
    _policeIcon = await emojiMarker('🚔', Colors.blue.shade800);
    _signalIcon = await emojiMarker('🚦', Colors.green.shade700);
    if (mounted) setState(() {});
  }

  bool? _lastMount3d;
  bool _mount3dLogged() {
    final m = _mount3d;
    if (kDebugMode && m != _lastMount3d) {
      debugPrint('3D montado=$m show=$_show3d online=$_online3d vista=${_view.name} '
          'sim=${_sim != null} nav=$_navigating rota=${_routeRecs.length} exp=$_isExpedition');
    }
    _lastMount3d = m;
    return m;
  }

  /// O 3D desenhou a estrada (ou sumiu): troca o painel do mapa pelo dele.
  void _onShown3d() {
    if (mounted) setState(() {});
  }

  /// Correção nova (radar corrigido ou "não existe"): refaz os radares em
  /// volta na hora, sem esperar andar até outra região.
  void _onSpeedFixes() {
    _radarCell = null;
    _radarMarkersAt = null;
    if (_me case final p?) _updateRadarsAround(p);
  }

  /// Radares e trechos da PRF perto do piloto (refeito a cada ~1 km).
  void _updateRadarsAround(Position p) {
    final idx = _radarSvc.index.value;
    if (idx == null) return;
    final cell = '${(p.latitude * 10).floor()}_${(p.longitude * 10).floor()}';
    if (cell != _radarCell) {
      _radarCell = cell;
      _radarsAround = idx.radarsAround(p.latitude, p.longitude);
      _stretchesAround = idx.stretchesAround(p.latitude, p.longitude);
      _radarMarkersAt = null;
    }
    // Ícones no mapa: recalcula a cada 200 m (o GPS lê a cada segundo).
    final at = _radarMarkersAt;
    if (at != null &&
        distanceMeters(at.latitude, at.longitude, p.latitude, p.longitude) <
            200) {
      return;
    }
    _radarMarkersAt = p;
    // No mapa, só os 80 mais próximos (até 10 km) para não poluir.
    final withDist = [
      for (final r in _radarsAround)
        (r, distanceMeters(p.latitude, p.longitude, r.lat, r.lng))
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    setState(() {
      _radarMarkers = [
        for (final (r, d) in withDist.take(80))
          if (d <= 10000) r
      ];
      _policeMarkers = [
        for (final q in PoiService.instance.near(p.latitude, p.longitude, 10000))
          if (q.kind == PoiKind.policePost) q
      ].take(30).toList();
      _signalMarkers = PoiService.instance
          .signalsNear(p.latitude, p.longitude, 1500)
          .take(60)
          .toList();
    });
    _sendPoisToCar();
  }

  /// Radares à frente: na pista e no sentido do piloto, nas distâncias
  /// configuradas, sempre falando a velocidade; e trechos da PRF.
  // ---- Pílula do radar ao lado do velocímetro ("📸 80 em 450 m"), como a
  // da velocidade reduzida: conta a distância até passar pelo radar.
  FixedRadar? _activeRadar;
  int? _activeRadarKmh;
  double? _activeRadarLast; // última distância (sem rota: detectar que passou)
  ({String emoji, int? kmh, int m})? _radarPill;

  /// Radar a que a faixa amarela se refere (mesmo emoji): a distância vai
  /// na faixa.
  ({String emoji, int? kmh, int m})? get _bannerRadar {
    final b = _radarBanner, r = _radarPill;
    return b != null && r != null && b.emoji == r.emoji ? r : null;
  }

  /// Faixa piscando (acima do limite do radar): fase vermelha agora?
  bool _bannerBlinkRed = false;
  Timer? _blinkTimer;

  /// Liga/desliga o pisca da faixa conforme a velocidade e o radar.
  void _updateBannerBlink() {
    final r = _bannerRadar;
    final over = r != null && r.kmh != null && r.m <= 1000 && _speedMs * 3.6 > r.kmh! + 2;
    if (over) {
      _blinkTimer ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() => _bannerBlinkRed = !_bannerBlinkRed);
      });
    } else if (_blinkTimer != null) {
      _blinkTimer!.cancel();
      _blinkTimer = null;
      if (_bannerBlinkRed) setState(() => _bannerBlinkRed = false);
    }
  }

  /// Atualiza a distância até o radar avisado (e some ao passar por ele).
  void _updateRadarPill(Position p) {
    final r = _activeRadar;
    if (r == null) return;
    final w = _walker, pr = _proj;
    final onRoute = w != null && pr != null && pr.offset < 60 &&
        (_navigating || _sim != null) && !_offRoute;
    final straight = distanceMeters(p.latitude, p.longitude, r.lat, r.lng);
    double? d;
    if (onRoute) {
      d = radarAheadOnRoute(r,
          project: w.project, riderAlong: pr.along, range: 5000, maxOffset: 40);
    } else {
      final last = _activeRadarLast;
      // Sem rota: passou quando, já perto, a distância volta a crescer.
      final passed = last != null && last < 80 && straight > last + 15;
      d = passed || straight > 3000 ? null : straight;
    }
    _activeRadarLast = straight;
    if (d == null) {
      _activeRadar = null;
      if (_radarPill != null) setState(() => _radarPill = null);
      _updateBannerBlink();
      return;
    }
    final m = (d / 10).round() * 10;
    final emoji = switch (r.kind) {
      RadarKind.fixed => '📸',
      RadarKind.section => '⏱️',
      RadarKind.redLight => '🚦',
    };
    final pill = (emoji: emoji, kmh: _activeRadarKmh, m: m);
    if (pill != _radarPill) setState(() => _radarPill = pill);
    _updateBannerBlink();
  }

  /// O radar está na mesma via da rota? Vale para a rota inteira (guardado),
  /// porque cruzar as vias do pacote a cada leitura do GPS pesaria.
  bool _radarOnRouteRoad(FixedRadar r, RouteWalker w) =>
      _onRouteRoad('r${r.id}', r.lat, r.lng, w);

  /// 20/12 (Ricardo): NENHUM alerta (radar, alerta da comunidade, lombada,
  /// posto policial, pedágio) vale fora da pista da rota: nem na alça de
  /// acesso ao lado, nem na pista do sentido oposto da avenida/rodovia.
  /// Confere a via do pacote mais perto do ponto e o sentido dela.
  bool _onRouteRoad(String key, double lat, double lng, RouteWalker w) {
    if (!identical(_radarRoadsOf, w)) {
      _radarRoadsOf = w;
      _radarRoads.clear();
    }
    return _radarRoads[key] ??= radarOnRouteRoad(
      ViasService.instance.roadsAt(lat, lng),
      (la, lo) {
        final q = w.project(la, lo);
        return (offset: q.offset, bearing: q.bearing);
      },
    );
  }

  RouteWalker? _radarRoadsOf;
  final _radarRoads = <String, bool>{};

  void _checkRadars(Position p) {
    final banner = _radarBanner;
    if (banner != null && banner.passed(p)) {
      setState(() => _radarBanner = null);
    }
    _updateRadarPill(p);

    // No máximo um aviso de radar a cada 6 s (evita "radar a 900 metros"
    // repetido quando há vários radares perto).
    final now = DateTime.now();
    final radarQuiet =
        now.difference(_lastRadarAlert) < const Duration(seconds: 6);

    // Navegando com rota: só radares sobre a rota (a pista do piloto) e à
    // frente, com a distância medida pela rota. Sem rota: regras de direção.
    // Sem rota, a via à frente faz o papel dela (03/12: radar da pista
    // contrária na Bandeirantes). Sem nenhum dos dois: regras de direção.
    final path = _alertPath();
    final w = path?.$1;
    final riderAlong = path?.$2 ?? 0;
    final onRoute = path != null;
    if (onRoute) ViasService.instance.ensure(p.latitude, p.longitude);

    // Distância do 1º aviso e quantas vezes avisar (Configurações). Radar de
    // avanço de sinal fica em cruzamento: uma vez só, a no máximo 300 m.
    final prefs = AppSettings.instance.alerts.value;
    for (final r in _radarsAround) {
      if (r.unverified) continue;
      final redLight = r.kind == RadarKind.redLight;
      final range = redLight
          ? min(300.0, prefs.radarMeters.toDouble())
          : prefs.radarMeters.toDouble();
      final thresholds =
          alertThresholds(range, redLight ? 1 : prefs.radarRepeats);
      final done = _radarSpoken[r.id] ?? 0;
      if (done >= thresholds.length) continue;
      final straight = distanceMeters(p.latitude, p.longitude, r.lat, r.lng);
      if (straight > range + 30) continue;
      double? d;
      if (onRoute && w != null) {
        d = radarAheadOnRoute(r,
            project: w.project, riderAlong: riderAlong, range: range);
        if (d != null && !_radarOnRouteRoad(r, w)) d = null;
      } else if (shouldAlertRadar(r,
          lat: p.latitude,
          lng: p.longitude,
          heading: _bearing,
          speed: _speedMs,
          neighbors: _radarsAround,
          range: range)) {
        d = straight;
      }
      if (d == null) continue;
      final next = nextAlert(d, done, thresholds);
      if (next == null) continue;
      // Um radar NOVO espera 6 s depois do último aviso; as repetições do
      // mesmo radar (ex.: a 500 m) não esperam.
      final first = done == 0;
      if (first && radarQuiet) continue;
      // A base junta várias fontes: o mesmo radar pode aparecer 2–3 vezes a
      // poucos metros. Conta para todos, para falar uma vez só.
      for (final o in _radarsAround) {
        if (distanceMeters(r.lat, r.lng, o.lat, o.lng) < 150) {
          _radarSpoken[o.id] = next;
        }
      }
      _lastRadarAlert = now;
      // Sem limite na base: usa o limite da via no local do radar.
      final roadKmh = r.limit > 0
          ? null
          : (_speedSvc.lookup(r.lat, r.lng, _bearing, _speedMs)?.kmh ??
              // Rodovia com poucos pontos de limite perto do radar: o limite
              // da via em que o piloto está (o radar está à frente nela).
              _roadLimit?.kmh);
      final kmh = r.limit > 0 ? r.limit : roadKmh;
      // Pílula ao lado do velocímetro com a distância até este radar.
      if (first || _activeRadar == null) {
        _activeRadar = r;
        _activeRadarKmh = kmh != null && kmh > 0 ? kmh : null;
        _activeRadarLast = null;
        _updateRadarPill(p);
      }
      if (!first) {
        // Repetição: só a voz (a faixa na tela continua aberta).
        if (_speak('fixedRadar')) {
          _voice.alert(radarSpeech(r, d, roadLimit: roadKmh));
        }
        return;
      }
      _announceRadar(
        kind: 'fixedRadar',
        emoji: switch (r.kind) {
          RadarKind.fixed => '📸',
          RadarKind.section => '⏱️',
          RadarKind.redLight => '🚦',
        },
        text: [
          switch (r.kind) {
            RadarKind.fixed => tr('Radar fixo'),
            RadarKind.section => tr('Radar de velocidade média'),
            RadarKind.redLight => tr('Radar de avanço de sinal'),
          },
          r.limit > 0
              ? tr('limite {0} km/h', [r.limit])
              : kmh != null && kmh > 0
                  ? tr('limite da via {0} km/h', [kmh])
                  : tr('limite não informado'),
        ].join(' · '),
        speech: radarSpeech(r, d, roadLimit: roadKmh),
        // Some logo depois de passar pelo radar (antes: só ~200 m depois do
        // alcance do aviso, ex.: 950 m).
        passed: (q) => _passedPoint(q, r.lat, r.lng) ||
            distanceMeters(q.latitude, q.longitude, r.lat, r.lng) >
                range + 200,
        onTap: () => _editRadar(r, kmh),
        at: (r.lat, r.lng),
      );
      return; // um aviso por vez
    }

    for (final s in AppSettings.instance.alerts.value.mobileStretches
        ? _stretchesAround
        : const <PrfStretch>[]) {
      if (_stretchAnnounced.contains(s.id)) continue;
      final n = nearestOnLine(p.latitude, p.longitude, s.points);
      if (n.meters > 1000) continue;
      final inside = n.meters < 100;
      if (!inside &&
          !isAhead(
              lat: p.latitude,
              lng: p.longitude,
              heading: p.heading,
              speed: p.speed,
              targetLat: n.lat,
              targetLng: n.lng)) {
        continue;
      }
      _stretchAnnounced.add(s.id);
      _announceRadar(
        kind: 'radar',
        emoji: '🚔',
        text: s.isZone
            ? tr('Local onde costuma ter radar móvel')
            : s.isPrf
            ? tr('Trecho com radar portátil da PRF · BR-{0} km {1}–{2}', [s.br, s.kmFrom.round(), s.kmTo.round()])
            : tr('Trecho com radar portátil ({0}) · {1} km {2}–{3}', [s.org, s.roadLabel, s.kmFrom.round(), s.kmTo.round()]),
        speech: prfStretchSpeech(s, n.meters),
        // Some ao sair do trecho (ou se não chegar a entrar nele).
        passed: (q) =>
            nearestOnLine(q.latitude, q.longitude, s.points).meters > 1200,
        at: inside ? null : (n.lat, n.lng),
      );
      return;
    }
  }

  /// Fala este tipo de aviso? (voz ligada e o tipo não foi calado em
  /// Configurações → Voz por tipo de aviso.)
  bool _speak(String kind) =>
      _voice.alertsOn.value &&
      !AppSettings.instance.alerts.value.mutedVoice.contains(kind);

  /// Mostra a faixa de aviso no topo, vibra e fala (ou só bipa).
  void _announceRadar({
    String kind = '', // tipo para "voz por tipo de aviso" (voiceKinds)
    required String emoji,
    required String text,
    required String speech,
    required bool Function(Position) passed,
    bool speak = true, // false = só na tela (com vibração e bipe)
    VoidCallback? onTap, // tocar/segurar a faixa: confirmar/corrigir
    (double, double)? at, // onde está o objeto (distância na tela do carro)
  }) {
    HapticFeedback.heavyImpact();
    if (speak && _speak(kind)) {
      _voice.alert(speech);
    } else {
      SystemSound.play(SystemSoundType.alert);
    }
    setState(
        () => _radarBanner = (emoji: emoji, text: text, passed: passed, onTap: onTap, at: at));
  }

  // ------------------------------------------------------------ lombadas,
  // postos policiais, metade do trajeto e chuva

  final Map<int, int> _poiSpoken = {}; // ponto -> avisos já feitos
  bool _halfwaySaid = false;
  TollTable? _tollTable;
  Timer? _rainTimer;
  DateTime _lastRainAlert = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastRainCheck = DateTime.fromMillisecondsSinceEpoch(0);
  RainLevel _lastRainAlertLevel = RainLevel.none;

  /// Chuva onde o piloto estava na última consulta (avisa ao entrar/piorar).
  RainLevel _rainHereLevel = RainLevel.none;

  /// Navegando sobre a rota (não fora dela).
  bool get _routeActive =>
      _walker != null && (_navigating || _sim != null) && !_offRoute;

  /// O traçado que vale para os avisos agora e a posição do piloto nele: a
  /// rota (navegando, sobre ela) ou, sem rota, a via à frente. Null = nenhum
  /// (sem rede ou longe da via): ficam as regras de direção.
  (RouteWalker, double)? _alertPath() {
    final w = _walker, pr = _proj;
    if (_routeActive) {
      return w != null && pr != null && pr.offset < 60 ? (w, pr.along) : null;
    }
    final a = _aheadPath, ap = _aheadProj;
    return a != null && ap != null && ap.offset < 30 ? (a, ap.along) : null;
  }

  /// Sem rota: mantém a via à frente (pede ao motor de novo quando o piloto
  /// sai dela ou chega perto do fim). Navegando, não usa.
  void _refreshAhead(Position p) {
    if (_routeActive || _sim != null) {
      _aheadPath = null;
      _aheadProj = null;
      _snapper.drPath = null;
      return;
    }
    final a = _aheadPath;
    final moving = _speedMs > 3;
    _aheadProj = a?.project(p.latitude, p.longitude,
        around: (_aheadProj?.offset ?? 1e9) < 200 ? _aheadProj!.along : null,
        heading: moving ? _bearing : null);
    if (_aheadBusy || _speedMs < 4 || p.accuracy > 30 || !RouteEngineService.enabled) {
      return;
    }
    final ap = _aheadProj;
    if (a != null && ap != null && ap.offset <= 30 && ap.along < a.length - 800) return;
    final now = DateTime.now();
    if (now.difference(_aheadAt) < const Duration(seconds: 8)) return;
    _aheadAt = now;
    _aheadBusy = true;
    RouteEngineService.aheadPath(p.latitude, p.longitude, _bearing).then((pts) {
      _aheadBusy = false;
      if (!mounted || pts == null || _routeActive) return;
      final w = RouteWalker(pts);
      final me = _me ?? p;
      final pr = w.project(me.latitude, me.longitude, heading: _bearing);
      if (pr.offset > 40) return;
      _aheadPath = w;
      _aheadProj = pr;
      _snapper.drPath = w;
    }, onError: (Object _) {
      _aheadBusy = false;
    });
  }

  /// O ponto está à frente, no caminho da moto? (na rota, se houver; senão
  /// no cone de ±35° da direção e até [side] m para o lado)
  bool _onMyWay(Position p, double lat, double lng, {double side = 20}) {
    final d = distanceMeters(p.latitude, p.longitude, lat, lng);
    final a =
        signedAngle(_bearing, bearingBetween(p.latitude, p.longitude, lat, lng));
    if (a.abs() > 35) return false;
    final w = _walker, pr = _proj;
    if (w != null && pr != null && pr.offset < 40 && !_offRoute) {
      return w.offsetNear(lat, lng, pr.along + d) <= side;
    }
    return (d * sin(a * pi / 180)).abs() <= side;
  }

  /// Lombadas, postos policiais e pedágios à frente, no caminho do piloto.
  void _checkPois(Position p) {
    if (_speedMs < 3 || _sim != null && !_simStarted) return;
    final prefs = AppSettings.instance.alerts.value;
    final bumpRange = max(150.0, _speedMs * 9);
    const tollRange = 1000.0;
    final range =
        max(max(prefs.policeMeters.toDouble(), bumpRange), tollRange);
    for (final poi in PoiService.instance.near(p.latitude, p.longitude, range)) {
      final bump = poi.kind == PoiKind.bump;
      final toll = poi.kind.isToll;
      if (bump && prefs.bumps == AlertMode.off) continue;
      if (poi.kind == PoiKind.policePost && !prefs.policePosts) continue;
      final thresholds = bump
          ? [bumpRange]
          : toll
              ? const [tollRange]
              : alertThresholds(
                  prefs.policeMeters.toDouble(), prefs.policeRepeats);
      final done = _poiSpoken[poi.id] ?? 0;
      if (done >= thresholds.length) continue;
      final d = distanceMeters(p.latitude, p.longitude, poi.lat, poi.lng);
      if (d > thresholds.first) continue;
      // Sobre o traçado (rota ou, sem rota, a via à frente): só o que está
      // nas coordenadas dele, à frente (03/12: pedágio da alça do Rodoanel,
      // a 30–66 m da Bandeirantes, era anunciado). Lombada até 8 m (a outra
      // pista fica mais longe), pedágio até 15 m, posto policial até 30 m.
      final path = _alertPath();
      if (path != null) {
        if (aheadOnPath(path.$1, path.$2, poi.lat, poi.lng,
                side: bump ? 8 : toll ? 15 : 30, range: thresholds.first + 50) ==
            null) {
          continue;
        }
        // Na alça ao lado ou na pista do sentido oposto: não é da rota.
        if (!_onRouteRoad('p${poi.id}', poi.lat, poi.lng, path.$1)) continue;
      } else if (!_onMyWay(p, poi.lat, poi.lng, side: bump ? 8 : 60)) {
        // Sem traçado (sem rede): cone à frente. Lombada: bem junto do
        // caminho e, em pista de mão única, só no sentido dela.
        continue;
      }
      if (bump && !sameDirection(poi.heading, _bearing, _speedMs)) continue;
      final next = nextAlert(d, done, thresholds);
      if (next == null) continue;
      _poiSpoken[poi.id] = next;
      if (toll) {
        // Uma praça = vários pontos no mapa (uma cabine em cada pista; na
        // Anhanguera, a do outro sentido fica a ~40 m; em Valinhos, a ~900 m;
        // na simulação da BR-050 a mesma praça foi falada 4 vezes). Avisa
        // uma vez só por praça (09/11: testador ouviu "pedágio a 50 metros"
        // depois de passar a praça).
        for (final o in PoiService.instance.near(poi.lat, poi.lng, 1200)) {
          if (o.kind.isToll) _poiSpoken[o.id] = 1;
        }
        // Perto demais: já está na praça (ou passou); aviso agora só confunde.
        if (d < 300) continue;
      }
      // Praça da rota: o aviso já sai de _checkRoutePlazas (mesma lista e
      // mesmo valor da prévia); aqui só as que a tabela não conhece.
      if (toll && _routePlazaNear(poi.lat, poi.lng) != null) continue;
      // Ponto de pedágio do mapa colado a uma praça da tabela que NÃO é da
      // rota: é a outra pista/rodovia ao lado (dava "Moto paga R$ 8,40" logo
      // depois da praça da Bandeirantes, 12/11). Não avisa.
      if (toll && _tollEst != null && _tollTable != null &&
          nearestPlaza(_tollTable!, poi.lat, poi.lng) != null) {
        continue;
      }
      final plaza = toll && _tollTable != null
          ? _routePlazaNear(poi.lat, poi.lng) ??
              nearestPlaza(_tollTable!, poi.lat, poi.lng)
          : null;
      // Valor estimado (a confirmar): guarda para conferir na chegada; na
      // simulação, já oferece conferir agora.
      if (plaza != null && plaza.editable && !_tollsSeen.containsKey(plaza.key)) {
        _tollsSeen[plaza.key] = plaza;
        if (_sim != null) _offerTollCheck(plaza);
      }
      // Pedágio: quanto o veículo paga, pela tabela (ANTT por praça); moto
      // sem informação = "não informado" (nunca afirma que paga).
      final tollNote = !toll
          ? ''
          : tollPlazaNote(
              plaza,
              _myBike,
              formatMoney,
              osmMotoFree: poi.kind == PoiKind.tollMotoFree);
      final speech = bump
          ? tr('Lombada a {0}', [spokenDistance(d)])
          : toll
              ? tr('Praça de pedágio a {0}{1}', [spokenDistance(d), tollNote.isEmpty ? '' : '. $tollNote'])
              : tr('Posto policial a {0}', [spokenDistance(d)]);
      if (done > 0) {
        if (_speak(bump ? 'bump' : toll ? 'toll' : 'policePost')) _voice.alert(speech);
        return;
      }
      _announceRadar(
        kind: bump ? 'bump' : toll ? 'toll' : 'policePost',
        emoji: bump
            ? '🔺'
            : toll
                ? '🛣️'
                : '🚔',
        text: bump
            ? tr('Lombada à frente')
            : toll
                ? tr('Pedágio à frente{0}', [tollNote.isEmpty ? '' : ' · $tollNote'])
                : tr('Posto policial à frente'),
        speech: speech,
        speak: !bump || prefs.bumps == AlertMode.voice,
        passed: (q) =>
            _passedPoint(q, poi.lat, poi.lng) ||
            (distanceMeters(q.latitude, q.longitude, poi.lat, poi.lng) > 150 &&
                !_onMyWay(q, poi.lat, poi.lng, side: 200)),
        at: (poi.lat, poi.lng),
      );
      return; // um aviso por vez
    }
  }

  /// Praças já avisadas nesta rota (chave da praça).
  final _plazaSpoken = <String>{};

  /// Pedágios da ROTA (a mesma lista e o mesmo valor da prévia), avisados
  /// a ~1 km pela distância na estrada. Antes o aviso dependia de haver um
  /// ponto de pedágio do OpenStreetMap perto da pista: de 9 praças da
  /// Anhanguera/Bandeirantes só 4 eram avisadas (simulação de 12/11).
  bool _checkRoutePlazas(Position p) {
    final list = _tollEst?.list ?? const <TollPlaza>[];
    final w = _walker, pr = _proj;
    if (list.isEmpty || w == null || pr == null || pr.offset > 60 || _offRoute) return false;
    if (_speedMs < 3 || _sim != null && !_simStarted) return false;
    for (final plaza in list) {
      if (_plazaSpoken.contains(plaza.key)) continue;
      // Ponto da praça mais perto da rota, à frente do piloto.
      double? ahead;
      for (final (a, b) in plaza.pts) {
        final q = w.project(a, b, after: max(0, pr.along - 200));
        if (q.offset > max(120.0, plaza.radius)) continue;
        final d = q.along - pr.along;
        if (ahead == null || d < ahead) ahead = d;
      }
      if (ahead == null) continue;
      if (ahead < 0) {
        _plazaSpoken.add(plaza.key); // já passou
        continue;
      }
      if (ahead > 1000) continue;
      _plazaSpoken.add(plaza.key);
      // As cabines do OpenStreetMap da mesma praça não avisam de novo.
      for (final (a, b) in plaza.pts) {
        for (final o in PoiService.instance.near(a, b, 1200)) {
          if (o.kind.isToll) _poiSpoken[o.id] = 1;
        }
      }
      if (ahead < 300) continue; // em cima da praça: aviso só confunde
      if (plaza.editable && !_tollsSeen.containsKey(plaza.key)) {
        _tollsSeen[plaza.key] = plaza;
        if (_sim != null) _offerTollCheck(plaza);
      }
      final price = tollPlazaNote(plaza, _myBike, formatMoney);
      // Cartão (débito/crédito), quando se sabe (pedido de 15/11).
      final card = tollCardNote(plaza);
      final note = [price, card].where((s) => s.isNotEmpty).join(' · ');
      final pt = plaza.pts.first;
      if (kDebugMode) debugPrint('Aviso praça: ${plaza.name} key=${plaza.key} "$note"');
      _announceRadar(
        kind: 'toll',
        emoji: '🛣️',
        text: tr('Pedágio à frente{0}', [note.isEmpty ? '' : ' · $note']),
        speech: tr('Praça de pedágio a {0}{1}', [
          spokenDistance(ahead),
          note.isEmpty ? '' : '. ${[price, card].where((s) => s.isNotEmpty).join('. ')}'
        ]),
        speak: true,
        passed: (q) =>
            _passedPoint(q, pt.$1, pt.$2) ||
            (distanceMeters(q.latitude, q.longitude, pt.$1, pt.$2) > 150 &&
                !_onMyWay(q, pt.$1, pt.$2, side: 200)),
        at: (pt.$1, pt.$2),
      );
      return true; // um aviso por vez
    }
    return false;
  }

  /// Eletropostos ao longo da rota (só para elétrico/plug-in).
  List<FoundPlace> _chargers = const [];
  BitmapDescriptor? _chargerIcon;
  String _chargersFor = '';

  /// Busca uma vez por rota os eletropostos no caminho (Google Places, a
  /// mesma busca do "procurar no caminho"), para o mapa e o carro.
  Future<void> _loadChargers(String poly) async {
    final plugs = AppSettings.instance.fuel.value.energy.plugs;
    if (!plugs || poly.isEmpty || _sim != null || poly == _chargersFor) {
      if (!plugs && _chargers.isNotEmpty) setState(() => _chargers = const []);
      return;
    }
    _chargersFor = poly;
    _chargerIcon ??= await emojiMarker('⚡', Colors.green.shade700);
    final p = _me;
    final start = decodePolyline(poly).first;
    final r = await PlacesService().find(null,
        text: 'eletroposto',
        lat: p?.latitude ?? start.latitude,
        lng: p?.longitude ?? start.longitude,
        polyline: poly);
    if (!mounted || _chargersFor != poly) return;
    setState(() => _chargers = r.places);
    _sendPoisToCar();
  }

  /// A praça da rota (a mesma usada no custo do planejamento) mais perto
  /// do ponto: evita pegar a praça do outro sentido ou a vizinha (o aviso
  /// dizia R$ 10,20 e o planejamento R$ 8,80).
  TollPlaza? _routePlazaNear(double lat, double lng) {
    final list = _tollEst?.list ?? const <TollPlaza>[];
    TollPlaza? best;
    var bestD = 1500.0;
    for (final p in list) {
      for (final (a, b) in p.pts) {
        final d = distanceMeters(lat, lng, a, b);
        if (d < bestD) {
          bestD = d;
          best = p;
        }
      }
    }
    return best;
  }

  /// Praças com valor a confirmar por onde o piloto passou nesta viagem.
  final _tollsSeen = <String, TollPlaza>{};

  /// Simulação: "Pedágio: carro R\$ X · moto R\$ Y. Está certo?" → conferir.
  void _offerTollCheck(TollPlaza p) {
    final money = p.car == null ? tr('Valor não informado') : tr('carro {0}', [formatMoney(p.car!)]);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Text(tr('🛣️ Pedágio: {0}. O valor está certo?', [money])),
      action: SnackBarAction(
        label: tr('Conferir'),
        onPressed: () => TollConfirmSheet.show(context, [p]),
      ),
    ));
  }

  /// "Você chegou à metade do trajeto" (opção em Configurações).
  void _checkHalfway() {
    final a = AppSettings.instance.alerts.value;
    if (_halfwaySaid || !(a.halfway || a.halfwayCity)) return;
    if (!(_navigating || _simStarted)) return;
    final w = _walker, pr = _proj;
    if (w == null || pr == null || pr.offset > 250 || w.length < 2000) return;
    // Estrada (40 km ou mais) e cidade são opções separadas (08/11).
    if (!(w.length >= 40000 ? a.halfway : a.halfwayCity)) return;
    if (pr.along < w.length / 2) return;
    _halfwaySaid = true;
    final left = formatDistance((w.length - pr.along).round());
    if (_speak('halfway')) _voice.alert(tr('Você chegou à metade do trajeto. Faltam {0}', [left]));
    _showTrafficBanner(tr('🏁 Metade do trajeto! Faltam {0}', [left]));
  }

  /// Chuva na rota e em volta dela (20/12): pontos a cada passo_km até
  /// ate_km pela rota, e lado_km para cada lado; regras em MapSource.rain
  /// (config.json do servidor). Avisa ao entrar numa área de chuva e quando
  /// vem chuva MAIS FORTE que a de agora à frente. Vale igual no celular,
  /// Android Auto e CarPlay (a faixa vira aviso na tela do carro).
  Future<void> _checkRain() async {
    final p = _me;
    // Só com a opção ligada e com rota traçada.
    if (!mounted || p == null || !AppSettings.instance.alerts.value.rain ||
        _walker == null ||
        (_inBackground && !CarService.instance.connected.value)) {
      return;
    }
    if (_speedMs < 3 && _sim == null) return; // parado: nada "à frente"
    _lastRainCheck = DateTime.now();
    final cfg = MapSource.rain;
    final w = _walker, pr = _proj;
    final onRoute = w != null && pr != null && pr.offset < 250;
    final dists = cfg.distances;
    final pts = <(double, double)>[];
    final group = <int>[]; // ponto → índice da distância
    for (var i = 0; i < dists.length; i++) {
      final d = dists[i];
      double la, lo, brg;
      if (onRoute) {
        if (pr.along + d > w.length) break;
        final q = w.at(pr.along + d);
        (la, lo, brg) = (q.lat, q.lng, q.bearing);
      } else {
        final q = _ahead(p.latitude, p.longitude, _bearing, d.toDouble());
        (la, lo, brg) = (q.latitude, q.longitude, _bearing);
      }
      pts.add((la, lo));
      group.add(i);
      if (cfg.sideKm > 0) {
        for (final s in const [-90.0, 90.0]) {
          final q = _ahead(la, lo, brg + s, cfg.sideKm * 1000);
          pts.add((q.latitude, q.longitude));
          group.add(i);
        }
      }
    }
    if (pts.isEmpty) return;
    final raw = await WeatherService.rainAt(pts, cfg: cfg);
    if (!mounted) return;
    if (raw == null || raw.length != pts.length) {
      // Falhou (sem sinal na estrada): tenta de novo no próximo minuto, em
      // vez de esperar o intervalo todo calado (31/12).
      debugPrint('Chuva: consulta falhou, nova tentativa em 1 min');
      _lastRainCheck = DateTime.fromMillisecondsSinceEpoch(0);
      return;
    }
    // Nível de cada distância: o pior entre a linha e os lados.
    final levels = List.filled(group.last + 1, RainLevel.none);
    for (var k = 0; k < raw.length; k++) {
      if (raw[k].index > levels[group[k]].index) levels[group[k]] = raw[k];
    }
    final prevHere = _rainHereLevel;
    _rainHereLevel = levels.first;
    final a = pickRainAlert(levels,
        prevHere: prevHere,
        paused: DateTime.now().difference(_lastRainAlert) <
            Duration(minutes: cfg.pauseMin),
        lastLevel: _lastRainAlertLevel,
        warnHere: cfg.warnHere);
    if (a == null) return;
    final (lvl, i) = a;
    _lastRainAlert = DateTime.now();
    _lastRainAlertLevel = lvl;
    if (i == 0) {
      if (_speak('rain')) _voice.alert(rainHereSpeech(lvl));
      _showTrafficBanner(tr('🌧️ {0} na sua região', [rainWord(lvl)]));
    } else {
      if (_speak('rain')) _voice.alert(rainSpeech(lvl, dists[i].toDouble()));
      _showTrafficBanner(
          tr('🌧️ {0} a ~{1} km à frente', [rainWord(lvl), dists[i] ~/ 1000]));
    }
  }

  /// Folha de voz: avisos falados, narração, testar voz, mais configurações.
  void _showVoiceSettings() {
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(tr('Voz'), style: Theme.of(ctx).textTheme.titleLarge),
            subtitle: Text(
                tr('Sai pelo alto-falante ou pelo intercomunicador Bluetooth. A música abaixa enquanto o app fala.')),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: _voice.alertsOn,
            builder: (_, on, __) => SwitchListTile(
              secondary: const Icon(Icons.campaign),
              title: Text(tr('Avisos falados')),
              subtitle: Text(
                  tr('Radares (a 1 km), perigos na pista, SOS do grupo e paradas do roteiro')),
              value: on,
              onChanged: _voice.setAlerts,
            ),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: _voice.narrationOn,
            builder: (_, on, __) => SwitchListTile(
              secondary: const Icon(Icons.turn_right),
              title: Text(tr('Narração do trajeto')),
              subtitle: Text(_nav == null
                  ? tr('Sem rota com instruções. {0}', [_isLeader ? tr('Abra o Roteiro e recalcule a rota.') : tr('Peça ao líder para montar o roteiro.')])
                  : tr('Curva a curva, como no GPS: "Em 300 metros, vire à direita"')),
              value: on,
              onChanged: (v) {
                _voice.setNarration(v);
                _navSynced = false;
                if (v && _nav == null) {
                  _snack(tr('O roteiro ainda não tem as instruções de navegação'));
                }
              },
            ),
          ),
          ListTile(
            leading: Icon(Icons.record_voice_over),
            title: Text(tr('Testar voz')),
            onTap: () => _voice.test(hazardSpeech(tr('radar móvel'), 1000)),
          ),
          ListTile(
            leading: Icon(Icons.settings),
            title: Text(tr('Mais configurações')),
            subtitle: Text(tr('Tela sempre ligada, preferências de rota')),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const SettingsScreen()));
            },
          ),
          ValueListenableBuilder<RadarIndex?>(
            valueListenable: _radarSvc.index,
            builder: (_, idx, __) => ListTile(
              dense: true,
              leading: const Icon(Icons.info_outline),
              title: Text(idx == null
                  ? tr('Base de radares ainda não baixada')
                  : tr('{0} radares fixos · {1} trechos da PRF{2}', [idx.radarCount, idx.stretchCount, idx.prfLabel.isEmpty ? '' : ' (${idx.prfLabel.toLowerCase()})'])),
              subtitle: Text(idx?.attribution ?? ''),
            ),
          ),
        ]),
      ),
    );
  }

  // Posição de cada parada no traçado (metros desde o início), recalculada
  // quando a rota ou as paradas mudam.
  Map<String, double> _stopAlongs = const {};
  Object? _stopAlongsKey;

  /// Posição da parada [i] no traçado, ou null se ela não está na rota.
  double? _stopAlong(int i) {
    final w = _walker;
    if (w == null) return null;
    final key = (w, _stops.map((s) => s.id).join(','));
    if (key != _stopAlongsKey) {
      _stopAlongsKey = key;
      final m = <String, double>{};
      for (var j = 1; j < _stops.length; j++) {
        final s = _stops[j];
        if (j == _stops.length - 1) {
          m[s.id] = w.length; // destino = fim do traçado
        } else {
          final pr = w.project(s.lat, s.lng);
          if (pr.offset < 300) m[s.id] = pr.along;
        }
      }
      _stopAlongs = m;
    }
    return _stopAlongs[_stops[i].id];
  }

  /// Linha reta até o destino. Pela rota, até o FIM da rota (encaixado na
  /// rua do endereço); o ponto do Google pode ficar no meio do lote/prédio.
  double _straightToDest(Position p, Stop s, {required bool byRoute}) {
    final w = _walker;
    if (byRoute && w != null && w.points.isNotEmpty) {
      final (la, lo) = w.points.last;
      return Geolocator.distanceBetween(p.latitude, p.longitude, la, lo);
    }
    final toPin = Geolocator.distanceBetween(p.latitude, p.longitude, s.lat, s.lng);
    if (w == null || w.points.isEmpty) return toPin;
    final (la, lo) = w.points.last;
    return min(toPin, Geolocator.distanceBetween(p.latitude, p.longitude, la, lo));
  }

  Object? _lastTurnKey;
  double? _lastTurnAlongV;

  /// Posição no traçado da última manobra antes do destino (a curva que
  /// entra na rua do endereço). Null = sem manobras (vale só a distância).
  double? _lastTurnAlong() {
    final w = _walker;
    if (w == null || _stops.length < 2) return null;
    final steps = _stops.last.steps;
    final key = (w, steps.length, _stops.last.id);
    if (key == _lastTurnKey) return _lastTurnAlongV;
    _lastTurnKey = key;
    _lastTurnAlongV = null;
    for (final st in steps.reversed) {
      final pr = w.project(st.lat, st.lng);
      if (pr.offset > 30) continue;
      if (pr.along < w.length - 3) {
        _lastTurnAlongV = pr.along;
        break;
      }
    }
    return _lastTurnAlongV;
  }

  /// Avisa por voz a 2 km da próxima parada do roteiro e ao chegar. As
  /// distâncias são medidas PELA ROTA quando possível (logic/navigation.dart:
  /// distanceToStop / hasArrived); antes eram em linha reta e, em curvas,
  /// avisava "você chegou" faltando 1 km.
  void _checkStops(Position p) {
    int? nearest;
    double nearestD = double.infinity;
    final pr = _proj;
    for (var i = 1; i < _stops.length; i++) {
      final s = _stops[i];
      if (_stopArrived.contains(s.id)) continue;
      final straight =
          Geolocator.distanceBetween(p.latitude, p.longitude, s.lat, s.lng);
      final stopAlong = _stopAlong(i);
      final dist = distanceToStop(
          straight: straight,
          riderAlong: pr?.along,
          riderOffset: pr?.offset,
          stopAlong: stopAlong);
      final d = dist.meters < 0 ? straight : dist.meters;
      final isDest = i == _stops.length - 1;
      final arrived = isDest
          ? hasArrivedDestination(
              straight: _straightToDest(p, s, byRoute: dist.byRoute),
              riderAlong: pr?.along,
              riderOffset: pr?.offset,
              stopAlong: stopAlong,
              lastTurnAlong: _lastTurnAlong(),
              speedKmh: p.speed.isFinite && p.speed >= 0 ? p.speed * 3.6 : null)
          : hasArrived(
              straight: straight,
              riderAlong: pr?.along,
              riderOffset: pr?.offset,
              stopAlong: stopAlong);
      if (arrived) {
        // Ao chegar numa parada, ela e as anteriores contam como visitadas.
        for (final prev in _stops.take(i + 1)) {
          _stopArrived.add(prev.id);
          _stopNearAnnounced.add(prev.id);
        }
        if (i == _stops.length - 1) {
          _onArrivedDestination(s); // destino final: encerra a navegação
        } else {
          _voice.alert(arrivalSpeech(s.name, isDestination: false));
        }
        return;
      }
      if (d < nearestD) {
        nearestD = d;
        nearest = i;
      }
    }
    if (nearest != null && nearestD <= 2000) {
      final s = _stops[nearest];
      if (_stopNearAnnounced.add(s.id)) {
        _voice.alert(nextStopSpeech(s.name, nearestD));
      }
    }
  }

  /// Só avisa do que está à frente (±60° da direção da moto).
  /// Já passou pelo ponto: ficou para trás (mais de 100° da direção) e a
  /// mais de 30 m.
  bool _passedPoint(Position p, double lat, double lng) {
    if (distanceMeters(p.latitude, p.longitude, lat, lng) <= 30) return false;
    if (_speedMs < 2) return false;
    final path = _alertPath();
    if (path != null) {
      final pr = path.$1.project(lat, lng, around: path.$2);
      final done = passedOnRoute(pr.along, pr.offset, path.$2);
      if (done != null) return done;
    }
    final a = signedAngle(
        _bearing, bearingBetween(p.latitude, p.longitude, lat, lng));
    return a.abs() > 100;
  }

  /// Alerta de um sentido só (radar, polícia...): vale para quem anda no
  /// mesmo sentido de quem marcou (o do outro lado da pista não é avisado).
  bool _sameSide(Position p, Hazard h) =>
      !h.type.directional || sameDirection(h.heading, _bearing, p.speed);

  /// Sentido para gravar no alerta: só andando (parado o rumo não vale).
  double? get _reportHeading => _speedMs > 2 ? _bearing : null;

  bool _isAhead(Position p, Hazard h) => isAhead(
        lat: p.latitude,
        lng: p.longitude,
        heading: p.heading,
        speed: p.speed,
        targetLat: h.lat,
        targetLng: h.lng,
      );

  bool _carVoiceBusy = false;
  bool _carVoiceCancelled = false;

  /// Lupa do carro: ouve o que procurar e segue como "UauGo, procurar".
  Future<void> _findByVoiceFromCar({bool tapped = false}) async {
    final car = CarService.instance;
    if (!VoiceCommandService.canListen || _carVoiceBusy) return;
    _carVoiceBusy = true;
    _carVoiceCancelled = false;
    try {
      car.toast(tr('Ouvindo… o que você procura?'));
      final said = await _voiceCmd.listenFree(tr('O que você procura? Fale agora'), carMic: tapped);
      if (!mounted || _carVoiceCancelled) return;
      if (said == null || said.trim().isEmpty) {
        car.notHeard();
        return;
      }
      car.closeAlerts();
      // "posto", "procurar farmácia barata"... ou um lugar/endereço.
      final f = lenientFind('uau go procurar ${said.trim()}');
      await _voiceFind(f ?? const FindCommand(null),
          heard: f?.category == null ? said : null);
    } finally {
      _carVoiceBusy = false;
    }
  }

  /// Busca de destino do carro: ouve o lugar e a busca do carro procura.
  Future<void> _destByVoiceFromCar() async {
    final car = CarService.instance;
    if (!VoiceCommandService.canListen) return;
    // A lupa pode estar terminando de ouvir: espera ela soltar o microfone.
    for (var i = 0; i < 15 && _carVoiceBusy; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
    if (_carVoiceBusy) return;
    _carVoiceBusy = true;
    _carVoiceCancelled = false;
    try {
      car.toast(tr('Ouvindo… para onde?'));
      final said = await _voiceCmd.listenFree(tr('Para onde? Fale o destino'), carMic: true);
      if (!mounted || _carVoiceCancelled) return;
      if (said == null || said.trim().isEmpty) {
        car.notHeard();
        return;
      }
      car.voiceSearch(said.trim());
    } finally {
      _carVoiceBusy = false;
    }
  }

  /// Lista de alertas do carro: o celular ouve e marca (a lista fecha).
  Future<void> _alertByVoiceFromCar({bool tapped = false}) async {
    final car = CarService.instance;
    if (!VoiceCommandService.canListen) return;
    if (_carVoiceBusy) return;
    _carVoiceBusy = true;
    _carVoiceCancelled = false;
    try {
      car.toast(tr('Ouvindo… fale o alerta'));
      final said = await _voiceCmd.listenAlert(
          tr('Fale o alerta: óleo, polícia, buraco...'), carMic: tapped);
      // Tocou num alerta da lista ou voltou: não fala nada.
      if (!mounted || _carVoiceCancelled) return;
      final t = alertFromSpeech(said);
      if (t == null) {
        car.toast(said == null || said.trim().isEmpty
            ? tr('Não ouvi. Toque no alerta ou no microfone para falar de novo.')
            : tr('Não entendi "{0}". Toque no alerta ou no microfone.', [said]));
        return;
      }
      car.closeAlerts();
      await _reportHazard(t);
      car.toast(tr('Alerta enviado: {0}', [t.label]));
    } finally {
      _carVoiceBusy = false;
    }
  }

  /// Folha "O que tem na pista?" para reportar um alerta. Reportar exige
  /// conta (evita alertas falsos anônimos); ver os alertas, não.
  /// 23/11: categorias na ordem de [alertSheetOrder] e o microfone já abre
  /// ouvindo: "tem óleo na pista", "cachorro na pista"... (alertFromSpeech).
  /// Com o comunicador ligado, ouve por ele. A mesma folha em todos os modos.
  Future<void> _showReportSheet() async {
    if (!await requireAccount(
        context,
        tr('Para reportar alertas para todos, entre com sua conta. Isso evita alertas falsos e protege a comunidade.'))) {
      return;
    }
    if (!mounted) return;
    var closed = false;
    BuildContext? sheetCtx;
    // '' = ouvindo; outro texto = aviso (não entendi, sem microfone...).
    final status = ValueNotifier<String>('');
    void pick(HazardType t) {
      if (closed) return;
      closed = true;
      final c = sheetCtx;
      if (c != null && c.mounted) Navigator.pop(c);
      _reportHazard(t);
    }

    Future<void> listen() async {
      if (closed || !VoiceCommandService.canListen) {
        status.value = tr('Toque no alerta.');
        return;
      }
      status.value = '';
      final said = await _voiceCmd.listenAlert(tr('Fale o alerta: óleo, polícia, buraco...'));
      if (closed || !mounted) return;
      final t = alertFromSpeech(said);
      if (t != null) {
        pick(t);
      } else {
        status.value = said == null || said.trim().isEmpty
            ? tr('Não ouvi. Toque no alerta ou no microfone para falar de novo.')
            : tr('Não entendi "{0}". Toque no alerta ou no microfone.', [said]);
      }
    }

    final sheet = showSafeSheet(
      context: context,
      builder: (ctx) {
        sheetCtx = ctx;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('O que tem na pista?'),
                  style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              // Microfone: ouvindo (com o que já entendeu) ou o aviso, e o
              // toque para ouvir de novo.
              ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (_, msg, __) => ValueListenableBuilder<bool>(
                  valueListenable: _voiceCmd.destListening,
                  builder: (_, listening, __) => ValueListenableBuilder<String>(
                    valueListenable: _voiceCmd.destHeard,
                    builder: (_, heard, __) {
                      final on = listening && msg.isEmpty;
                      return Material(
                        color: on
                            ? Theme.of(ctx).colorScheme.primary
                            : Theme.of(ctx).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: on ? null : listen,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            child: Row(children: [
                              Icon(on ? Icons.mic : Icons.mic_none,
                                  color: on ? Colors.white : null, size: 28),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  on
                                      ? (heard.isEmpty
                                          ? tr('Ouvindo… fale o alerta')
                                          : '“$heard”')
                                      : (msg.isEmpty ? tr('Toque para falar o alerta') : msg),
                                  style: TextStyle(
                                      color: on ? Colors.white : null,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final t in alertSheetOrder)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => pick(t),
                      child: Ink(
                        decoration: BoxDecoration(
                          color: t.color.withAlpha(60),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: t.color, width: 2),
                        ),
                        // Letra grande no celular: o desenho encolhe e o nome
                        // cabe em 2 linhas.
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Expanded(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(t.emoji,
                                      style: const TextStyle(fontSize: 36)),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(t.label,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12, height: 1.1)),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                tr('O alerta é marcado na sua posição atual e aparece para todos os usuários do app.'),
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ]),
          ),
        );
      },
    );
    // Fechou a folha: solta o microfone na hora.
    sheet.whenComplete(() {
      if (_voiceCmd.destListening.value) _voiceCmd.cancelDestination();
      closed = true;
    });
    listen();
  }

  /// Botão roxo: marca radar móvel na posição atual com um toque (exige
  /// conta, como todo alerta).
  Future<void> _quickRadar() async {
    if (!await requireAccount(
        context,
        tr('Para avisar radares para todos, entre com sua conta. Isso evita alertas falsos e protege a comunidade.'))) {
      return;
    }
    if (mounted) _reportHazard(HazardType.radar);
  }

  /// Reporta um alerta na posição atual (ou confirma, se já existir um igual
  /// a menos de 150 m). Agradece por voz: quem está pilotando não lê a tela.
  Future<void> _reportHazard(HazardType t) async {
    AnalyticsService.event('hazard_report', {'type': t.name});
    HapticFeedback.mediumImpact();
    try {
      final p = _me ?? await Geolocator.getCurrentPosition();
      // Se já existe o mesmo alerta a menos de 150 m (no mesmo sentido), só
      // confirma; o do outro lado da pista é outro alerta.
      for (final h in _activeHazards) {
        if (h.type != t || !_sameSide(p, h)) continue;
        final d =
            Geolocator.distanceBetween(p.latitude, p.longitude, h.lat, h.lng);
        if (d < 150) {
          if (h.createdBy != widget.uid && _voted.add(h.id)) {
            _hazardSvc.confirm(h);
          }
          _snack(tr('{0} Esse alerta já existia aqui. Confirmado!', [t.emoji]));
          _voice.alert(tr('Alerta de {0} confirmado. Obrigado!', [t.spoken]));
          return;
        }
      }
      // Confirma só quando o servidor gravar; sem internet, fica na fila.
      var sent = false;
      // Fala na hora (mesmo sem internet o alerta fica na fila).
      _voice.alert(tr('Alerta de {0} enviado. Obrigado por avisar a comunidade!', [t.spoken]));
      // 08/12 (Ricardo, CarPlay): o alerta ia longe da rota (GPS do celular
      // impreciso parado/dentro do carro). Com rota e a até 80 m dela, vai
      // para o ponto da rota mais perto.
      var hLat = p.latitude, hLng = p.longitude;
      final hw = _walker;
      if (hw != null && (_navigating || _isExpedition)) {
        final hp = hw.project(hLat, hLng, heading: _bearing);
        if (hp.offset.isFinite && hp.offset < 80) {
          final q = hw.at(hp.along);
          hLat = q.lat;
          hLng = q.lng;
        }
      }
      _hazardSvc.report(t, hLat, hLng, widget.uid,
          heading: _reportHeading).then((_) {
        sent = true;
        debugPrint('Alerta gravado: ${t.name}');
        _snack(tr('{0} {1} enviado para todos. Obrigado!', [t.emoji, t.label]));
      }, onError: (e) {
        sent = true;
        // O servidor recusou: a voz já disse "enviado", então desmente.
        final u = FirebaseAuth.instance.currentUser;
        debugPrint('Alerta recusado: $e | provedor=${u?.providerData.map((x) => x.providerId).toList()} '
            'anonimo=${u?.isAnonymous} mesmoUid=${u?.uid == widget.uid}');
        _snack(tr('Não foi possível enviar o alerta: {0}', [e]));
        _voice.alert(tr('O alerta não foi enviado.'));
        CarService.instance.toast(tr('O alerta não foi enviado.'));
      });
      Future.delayed(const Duration(seconds: 6), () {
        if (!sent && mounted) {
          debugPrint('Alerta sem resposta do servidor: ${t.name}');
          _snack(tr('{0} {1} salvo. Será enviado quando houver internet.', [t.emoji, t.label]));
        }
      });
    } catch (e) {
      _snack(tr('Não foi possível obter sua posição: {0}', [e]));
    }
  }

  /// Voto "ainda está lá" / "não está mais" num alerta.
  void _voteHazard(Hazard h, bool stillThere) {
    _voted.add(h.id);
    if (stillThere) {
      _hazardSvc.confirm(h);
    } else {
      _hazardSvc.dismiss(h);
    }
    _askTimer?.cancel();
    setState(() {
      _shownHazard = null;
      if (_askHazard?.id == h.id) _askHazard = null;
    });
    _snack(tr('Obrigado por ajudar a comunidade!'));
  }

  /// Comando de voz reconhecido (mãos livres, para quem está de luva):
  /// "UauGo, radar" marca o alerta, "UauGo, cancelar" desfaz o último
  /// marcado por voz e "sim"/"não" respondem à pergunta "ainda está lá?".
  Future<void> _onVoiceCommand(VoiceCommand cmd) async {
    if (!mounted) return;
    AnalyticsService.event('voice_command', {'kind': cmd.runtimeType.toString()});
    switch (cmd) {
      case ReportCommand(:final type):
        if (_sim != null) {
          _voice.reply(tr('Na simulação os alertas não são enviados.'));
        } else if (AuthService.isAnonymous) {
          _voice.reply(tr('Para marcar alertas, entre com sua conta no app.'));
        } else {
          final p = _me;
          if (p != null) {
            _lastVoiceReport = (
              type: type,
              lat: p.latitude,
              lng: p.longitude,
              at: DateTime.now(),
            );
          }
          // _reportHazard confirma por voz ("Alerta de radar móvel enviado").
          await _reportHazard(type);
        }
      case GroupRequestCommand(:final request):
        if (!_isExpedition) {
          _voice.reply(tr('Os pedidos ao grupo funcionam dentro da expedição.'));
        } else {
          await _sendGroupRequest(request);
        }
      case CancelStopCommand():
        final s = _nextSoloStop;
        if (_isExpedition) {
          _voice.reply(tr('Na expedição, as paradas são do líder ou do capitão.'));
        } else if (s == null) {
          _voice.reply(tr('Não há parada no caminho para cancelar.'));
        } else {
          _pendingCancelStop = s;
          _voice.reply(tr('Cancelar a parada {0}? Diga sim ou não.', [s.name]));
        }
      case CancelCommand():
        final last = _lastVoiceReport;
        Hazard? mine;
        if (last != null &&
            DateTime.now().difference(last.at) < const Duration(minutes: 10)) {
          for (final h in _activeHazards) {
            if (h.createdBy == widget.uid &&
                h.type == last.type &&
                Geolocator.distanceBetween(last.lat, last.lng, h.lat, h.lng) <
                    80) {
              mine = h;
              break;
            }
          }
        }
        if (mine == null) {
          _voice.reply(tr('Não encontrei um alerta seu para cancelar.'));
        } else {
          _hazardSvc.dismiss(mine, force: true);
          _lastVoiceReport = null;
          _voice.reply(tr('Alerta de {0} cancelado.', [mine.type.spoken]));
        }
      case GoToCommand(:final saved, :final text):
        if (text != null) {
          await _goToSpoken(text);
        } else {
          await _voiceGoTo(saved: saved);
        }
      case FindCommand():
        await _voiceFind(cmd);
      case WakeCommand():
        break; // tratado no VoiceCommandService (bipe e espera o comando)
      case AnswerCommand(:final yes):
        // Resposta à pergunta "Trocar a rota?" (destino falado).
        final confirm = _voiceConfirmCtx;
        if (confirm != null && confirm.mounted) {
          Navigator.of(confirm).pop(yes);
          return;
        }
        // "Cancelar a parada X?" (UauGo, cancelar parada).
        final cancel = _pendingCancelStop;
        if (cancel != null) {
          _pendingCancelStop = null;
          if (yes) {
            await _removeSoloStop(cancel);
          } else {
            _voice.reply(tr('Parada mantida.'));
          }
          return;
        }
        // Capitão/líder confirmando um pedido do grupo ("sim" = OK 👍).
        final ack = _pendingAck;
        if (ack != null && yes) {
          await _ackRequest(ack);
          _voice.reply(tr('Confirmado para {0}.', [ack.name]));
          return;
        }
        // Resposta a "Adicionar como parada?" (procurar posto...).
        if (_found.isNotEmpty) {
          yes ? _addFoundStop(_found[_foundIdx]) : _nextFound();
          return;
        }
        final h = _askHazard ??
            (_shownHazard != null &&
                    _shownHazard!.createdBy != widget.uid &&
                    !_voted.contains(_shownHazard!.id)
                ? _shownHazard
                : null);
        if (h == null) return; // nada perguntado agora: ignora
        _voteHazard(h, yes);
        _voice.reply(yes ? tr('Confirmado. Obrigado!') : tr('Certo, vou avisar que não está mais. Obrigado!'));
    }
  }

  /// Distância para considerar que o piloto "passou pelo" alerta.
  static const _passRadiusM = 150.0;

  /// Depois que o piloto passa por um alerta de outra pessoa (chegou a menos
  /// de 150 m e já ficou para trás), pergunta por voz e na tela se ainda está
  /// lá. Assim os alertas se mantêm atualizados. Uma vez por alerta; não
  /// pergunta na simulação, sem conta ou se já votou.
  void _askIfPassed(Position p) {
    if (_sim != null || AuthService.isAnonymous) return;
    _askRadarIfPassed(p);
    _askTollIfPassed(p);
    for (final h in _activeHazards) {
      if (h.createdBy == widget.uid ||
          h.permanent || // já validado (3 confirmações, Gold ou administrador)
          _voted.contains(h.id) ||
          _askedHazards.contains(h.id) ||
          !_sameSide(p, h)) {
        continue;
      }
      final d =
          Geolocator.distanceBetween(p.latitude, p.longitude, h.lat, h.lng);
      if (d <= _passRadiusM) {
        _passedNear.add(h.id);
        continue;
      }
      // Passou perto e agora está se afastando, com o alerta para trás.
      if (_passedNear.contains(h.id) && !_isAhead(p, h) && _askHazard == null) {
        _askedHazards.add(h.id);
        _passedNear.remove(h.id);
        HapticFeedback.mediumImpact();
        _voice.alert(tr('Você passou pelo alerta de {0}. {1}', [h.type.spoken, _voiceCmd.enabled.value ? tr('Ainda está lá? Diga sim ou não.') : tr('Ainda está lá? Responda na tela.')]));
        setState(() {
          _askHazard = h;
          if (_shownHazard?.id == h.id) _shownHazard = null;
        });
        // Carro conectado: a pergunta aparece também na tela do carro (o
        // celular fica travado em "UauGo está na tela do carro", 14/11).
        final onCar = CarService.instance.connected.value;
        if (onCar) {
          CarService.instance.ask(
              tr('{0} ainda está lá?', [h.type.label]),
              tr('Você passou pelo alerta de {0}.', [h.type.spoken]),
              yes: 'hazard:yes',
              no: 'hazard:no',
              yesLabel: tr('Sim, está'),
              noLabel: tr('Não está mais'));
        }
        // Sem resposta em 25 s, a pergunta some (nada é registrado).
        _askTimer?.cancel();
        _askTimer = Timer(const Duration(seconds: 25), () {
          if (mounted) setState(() => _askHazard = null);
          if (onCar) CarService.instance.closeAsk();
        });
        break;
      }
    }
  }

  /// Passou (navegando) por um radar sem limite nem sentido na base: pergunta
  /// se ele existe. "Não existe" e o limite informado vão para a correção
  /// de velocidade (speedReports); valem para todos com 1 administrador, 2
  /// Gold ou 3 pilotos concordando (onSpeedReport).
  void _askRadarIfPassed(Position p) {
    if (_askHazard != null || _askRadar != null) return;
    // Com rota: só radar da via da rota. Sem rota ("Dirigir agora"): pela
    // direção do veículo (antes não perguntava sem rota; 15/11 um radar de
    // 60 passou sem pergunta entre São João e Andradas).
    final w = _walker;
    final routed = w != null && _navigating && !_offRoute;
    if (!routed && (_speedMs < 3 || _bearing < 0)) return;
    for (final r in _radarsAround) {
      // Qualquer radar sem limite próprio (antes só os sem limite E sem
      // sentido; os com sentido eram falados com o limite da via).
      if (r.limit > 0 || _radarAsked.contains(r.id)) continue;
      final d = distanceMeters(p.latitude, p.longitude, r.lat, r.lng);
      if (d > 300) continue;
      if (routed) {
        if (!_radarOnRouteRoad(r, w)) continue;
      } else if (!radarAppliesToHeading(r, _bearing, _speedMs)) {
        continue;
      }
      if (d <= 40) {
        _radarNear.add(r.id);
        continue;
      }
      final ahead = angleDiff(bearingBetween(p.latitude, p.longitude, r.lat, r.lng), _bearing) < 90;
      if (_radarNear.contains(r.id) && !ahead && d > 60) {
        _radarAsked.add(r.id);
        _radarNear.remove(r.id);
        final last = _radarAskAt;
        if (_radarAskCount >= _radarAskMax ||
            (last != null && DateTime.now().difference(last) < _radarAskGap)) {
          continue;
        }
        _radarAskAt = DateTime.now();
        _radarAskCount++;
        HapticFeedback.mediumImpact();
        // Carro conectado: o celular fica na tela "UauGo está na tela do
        // carro" e o motorista não tinha como responder (14/11). A pergunta
        // vai para o carro: "Radar não existe" ou o limite (= existe).
        if (CarService.instance.connected.value) {
          _voice.alert(tr('Você passou por um radar sem limite informado. Ele existe? Responda na tela do carro.'));
          _askRadarOnCar(r);
          return;
        }
        _voice.alert(tr('Você passou por um radar sem limite informado. Ele existe? Responda na tela.'));
        setState(() => _askRadar = r);
        _askRadarTimer?.cancel();
        _askRadarTimer = Timer(const Duration(seconds: 25), () {
          if (mounted) setState(() => _askRadar = null);
        });
        return;
      }
    }
  }

  // ---- Pedágio no carro: "O valor está certo?" (Sim / Não)
  // No carro não dá para digitar valor andando (o Android Auto bloqueia o
  // teclado). Sim confirma na hora; Não guarda a praça e o celular abre a
  // correção quando a viagem termina ou o carro desconecta parado (16/11).
  final _tollNear = <String>{};
  final _tollAsked = <String>{};
  final _tollsToFix = <String, TollPlaza>{};
  TollPlaza? _askToll;
  Timer? _askTollTimer;

  void _askTollIfPassed(Position p) {
    if (!CarService.instance.connected.value || !_navigating) return;
    if (_askHazard != null || _askRadar != null || _askToll != null) return;
    for (final t in _tollsSeen.values) {
      // Sem valor na tabela não há o que confirmar (fica para a chegada).
      if (t.car == null || _tollAsked.contains(t.key)) continue;
      var d = double.infinity;
      for (final (a, b) in t.pts) {
        d = min(d, distanceMeters(p.latitude, p.longitude, a, b));
      }
      if (d <= 150) {
        _tollNear.add(t.key);
        continue;
      }
      if (!_tollNear.contains(t.key) || d < 300) continue;
      // Passou pela praça e já está a 300 m dela.
      _tollAsked.add(t.key);
      _tollNear.remove(t.key);
      _askToll = t;
      final moto = t.motoValue;
      final money = [
        tr('carro {0}', [formatMoney(t.car!)]),
        if (moto == 0) tr('moto isenta') else if (moto != null) tr('moto {0}', [formatMoney(moto)]),
      ].join(' · ');
      HapticFeedback.mediumImpact();
      _voice.alert(tr('Você passou pelo pedágio. O valor está certo? Responda na tela do carro.'));
      CarService.instance.ask(
          tr('Pedágio: {0}', [money]),
          t.name.isEmpty
              ? tr('O valor está certo?')
              : tr('{0}. O valor está certo?', [t.name]),
          yes: 'toll:yes',
          no: 'toll:no',
          yesLabel: tr('Sim, está certo'),
          noLabel: tr('Não, corrigir agora'));
      // Sem resposta em 25 s a pergunta some (nada é registrado).
      _askTollTimer?.cancel();
      _askTollTimer = Timer(const Duration(seconds: 25), () {
        if (!identical(_askToll, t)) return;
        _askToll = null;
        CarService.instance.closeAsk();
      });
      return;
    }
  }

  /// Resposta do carro à pergunta do pedágio.
  Future<void> _answerTollFromCar(bool ok) async {
    final t = _askToll;
    if (t == null) return; // toque repetido ou pergunta já fechada
    _askTollTimer?.cancel();
    _askToll = null;
    double? car = t.car, moto = t.motoValue;
    if (!ok) {
      // 23/11: corrige na própria tela do carro (lista de valores perto do
      // atual); sem escolha em 60 s, fica para corrigir no celular.
      final isMoto = _myBike.style.isMoto;
      // 16/12 (Pirassununga ficou "moto R\$ 0,10"): com a moto isenta na
      // tabela (0), a lista começava em R\$ 0 e só ia até R\$ 2,00; agora
      // parte da metade do carro, o valor mais comum para moto.
      final base = isMoto ? ((moto ?? 0) > 0 ? moto : (car != null ? car / 2 : null)) : car;
      final cur = (base ?? 0) * 100;
      final c = _carTollPick = Completer<int?>();
      CarService.instance.tollEdit(
          t.name.isEmpty ? tr('Valor do pedágio') : t.name, cur.round());
      final cents = await c.future
          .timeout(const Duration(seconds: 60), onTimeout: () => null);
      if (identical(_carTollPick, c)) _carTollPick = null;
      if (cents == null) {
        _tollsToFix[t.key] = t;
        CarService.instance.toast(tr('Certo! Anotado.'));
        return;
      }
      if (isMoto) {
        moto = cents / 100;
      } else {
        car = cents / 100;
      }
    }
    try {
      await TollService.instance.report(t.key, car: car, moto: moto);
      final prefs = await SharedPreferences.getInstance();
      final sent = (prefs.getStringList('tollReported') ?? []).toSet()..add(t.key);
      await prefs.setStringList('tollReported', sent.toList());
      CarService.instance.toast(tr('Confirmado. Obrigado!'));
    } catch (_) {
      _tollsToFix[t.key] = t; // confere no celular depois
      CarService.instance.toast(tr('Não foi possível enviar agora. Tente de novo mais tarde.'));
    }
  }

  /// Valor escolhido na tela do carro para o pedágio (centavos).
  Completer<int?>? _carTollPick;

  /// Praças marcadas "Não" no carro: abre a correção no celular (parado).
  Future<void> _fixPendingTolls() async {
    if (_tollsToFix.isEmpty || !mounted) return;
    final list = _tollsToFix.values.toList();
    _tollsToFix.clear();
    await TollConfirmSheet.show(context, list);
  }

  /// "O radar existe?" na tela do carro (lista: não existe / limite).
  Future<void> _askRadarOnCar(FixedRadar r) async {
    _askRadar = r; // segura outras perguntas até responder
    try {
      await _editSpeedIn(
          fromCar: true,
          title: tr('Radar sem limite aqui. Ele existe?'),
          kind: 'r',
          key: SpeedFixService.radarKey(r),
          lat: r.lat,
          lng: r.lng,
          dir: r.direction,
          current: null,
          anyone: true,
          radar: r,
          carWait: const Duration(seconds: 25));
    } finally {
      if (identical(_askRadar, r) && mounted) setState(() => _askRadar = null);
    }
  }

  /// Faixa da pergunta do radar sem limite: "Existe" (escolhe o limite) ou
  /// "Não existe".
  Widget _askRadarBanner(FixedRadar r) {
    if (_topCompact) {
      void close() {
        _askRadarTimer?.cancel();
        setState(() => _askRadar = null);
      }
      return _compactBanner(
        color: Colors.red.shade700,
        fg: Colors.white,
        emoji: '📸',
        title: tr('Radar sem limite informado aqui. Ele existe?'),
        onClose: close,
        actions: [
          _compactAction(tr('Sim'), Colors.green.shade700, () {
            close();
            _editSpeed(
                title: tr('Limite do radar'),
                kind: 'r',
                key: SpeedFixService.radarKey(r),
                lat: r.lat,
                lng: r.lng,
                dir: r.direction,
                current: null,
                anyone: true,
                radar: r);
          }),
          _compactAction(tr('Não'), Colors.grey.shade800, () {
            close();
            _reportRadar(r, 0);
          }),
        ],
      );
    }
    Widget big(String label, Color color, VoidCallback onTap) => Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(56),
              textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            onPressed: onTap,
            child: Text(label),
          ),
        );
    void close() {
      _askRadarTimer?.cancel();
      setState(() => _askRadar = null);
    }
    return Material(
      color: Colors.red.shade700,
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Text('📸', style: TextStyle(fontSize: 26)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(tr('Radar sem limite informado aqui. Ele existe?'),
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold)),
            ),
            IconButton(
                onPressed: close, icon: const Icon(Icons.close, color: Colors.white)),
          ]),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(children: [
              big(tr('Existe'), Colors.green.shade700, () {
                close();
                _editSpeed(
                    title: tr('Limite do radar'),
                    kind: 'r',
                    key: SpeedFixService.radarKey(r),
                    lat: r.lat,
                    lng: r.lng,
                    dir: r.direction,
                    current: null,
                    anyone: true,
                    radar: r);
              }),
              const SizedBox(width: 8),
              big(tr('Não existe'), Colors.grey.shade800, () {
                close();
                _reportRadar(r, 0);
              }),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Pergunta "ainda está lá?" depois de passar pelo alerta: botões grandes
  /// (dá para tocar de luva).
  Widget _askBanner(Hazard h) {
    if (_topCompact) {
      return _compactBanner(
        color: h.type.color,
        fg: Colors.white,
        emoji: h.type.emoji,
        title: tr('{0} ainda está lá?', [h.type.label]),
        onClose: () {
          _askTimer?.cancel();
          setState(() => _askHazard = null);
        },
        actions: [
          _compactAction('👍', Colors.green.shade700, () => _voteHazard(h, true)),
          _compactAction('👎', Colors.red.shade700, () => _voteHazard(h, false)),
        ],
      );
    }
    const white = TextStyle(color: Colors.white);
    Widget big(String label, bool still, Color color) => Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(56),
              textStyle:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            onPressed: () => _voteHazard(h, still),
            child: Text(label),
          ),
        );
    return Material(
      color: h.type.color,
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Text(h.type.emoji, style: const TextStyle(fontSize: 30)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(tr('{0} ainda está lá?', [h.type.label]),
                  style: white.copyWith(
                      fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              tooltip: tr('Não sei'),
              onPressed: () {
                _askTimer?.cancel();
                setState(() => _askHazard = null);
              },
            ),
          ]),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(children: [
              big(tr('👍 Sim'), true, Colors.green.shade700),
              const SizedBox(width: 8),
              big(tr('👎 Não está'), false, Colors.red.shade700),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Faixa de um alerta da comunidade com a distância e os botões de voto.
  Widget _hazardBanner(Hazard h) {
    // Faixa amarela com letra preta (antes: a cor do tipo, ex. polícia azul).
    const white = TextStyle(color: Colors.black);
    final mine = h.createdBy == widget.uid;
    final canVote = !mine && !_voted.contains(h.id);
    final dist = _dist(h.lat, h.lng).replaceFirst(' · ', '');
    if (_topCompact) {
      return _compactBanner(
        color: Colors.amber,
        emoji: h.type.emoji,
        title: h.type.label,
        // Só os metros, contando ("305 m"), sem o "de você".
        dist: _me == null
            ? null
            : formatDistance(Geolocator.distanceBetween(_me!.latitude, _me!.longitude, h.lat, h.lng).round()),
        onClose: () => setState(() => _shownHazard = null),
        actions: [
          if (canVote) ...[
            _compactAction('👍', Colors.green.shade700, () => _voteHazard(h, true)),
            _compactAction('👎', Colors.red.shade700, () => _voteHazard(h, false)),
          ],
        ],
      );
    }
    return Material(
      color: Colors.amber,
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Text(h.type.emoji, style: const TextStyle(fontSize: 34)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(h.type.label,
                      style: white.copyWith(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                    [
                      if (dist.isNotEmpty) dist,
                      'visto ${_ago(h.lastSeen)}',
                      '${h.confirmations} 👍',
                    ].join(' · '),
                    style: white,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => setState(() => _shownHazard = null),
            ),
          ]),
          if (canVote)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 4),
              child: Row(children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () => _voteHazard(h, true),
                    child: Text(tr('👍 Ainda está lá')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () => _voteHazard(h, false),
                    child: Text(tr('👎 Não está mais')),
                  ),
                ),
              ]),
            ),
          if (mine)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () {
                  _hazardSvc.dismiss(h, force: true);
                  setState(() {
                    _shownHazard = null;
                    _hazards = [for (final x in _hazards) if (x.id != h.id) x];
                  });
                },
                child: Text(tr('REMOVER MEU ALERTA'), style: white),
              ),
            ),
        ]),
      ),
    );
  }

  /// Paradas novas (do roteiro ou da viagem): atualiza a narração e o mapa.
  void _onStops(List<Stop> stops) {
    setState(() => _stops = stops);
    _updateRoute();
    // Com rota própria (saiu do trajeto da expedição), a narração é a dela.
    if (_personalTrip != null) return;
    // Manobras de todos os trechos, na ordem do roteiro.
    final sig = stops.map((s) => '${s.id}:${s.steps.length}').join(',');
    if (sig != _navSig) {
      _navSig = sig;
      _nav = _buildNav([for (final s in stops.skip(1)) ...s.steps]);
      _navSynced = false;
    }
  }

  /// Narração curva a curva para estas manobras.
  TurnByTurn? _buildNav(List<NavStep> steps) => steps.isEmpty
      ? null
      : TurnByTurn(steps,
          // Semáforos do mapa aberto e os marcados pela comunidade.
          signalAt: (la, lo) =>
              PoiService.instance.signalNear(la, lo) ||
              _hazards.any((h) =>
                  h.type == HazardType.signal &&
                  distanceMeters(la, lo, h.lat, h.lng) < 35));

  /// Narração das curvas: confere se saiu da rota (recalcula sozinho na
  /// navegação sozinho) e fala a próxima manobra na hora certa.
  void _narrate(Position p) {
    final nav = _nav;
    // Na simulação a narração sempre fala (é para conhecer o trajeto).
    final sim = _sim;
    // Navegando, confere a rota SEMPRE: antes só com a narração ligada, e
    // quem tirava o som ficava sem recálculo (testador motoboy, 16/11).
    // Com a narração desligada as falas simplesmente não saem (narrate).
    final on = sim != null ? _simStarted : _navigating;
    if (!on || nav == null) return;
    void say(String t) => _voice.narrate(t, force: sim != null);
    if (!_navSynced) {
      // Pela rota quando dá (em linha reta pulava a saída perto do fim).
      final pr = _proj;
      if (nav.hasRoute && pr != null && pr.offset < 250) {
        nav.syncAlong(pr.along);
      } else {
        nav.syncTo(p.latitude, p.longitude);
      }
      _navSynced = true;
    }
    // Posição medida na rota (para a narração e para saber se saiu dela).
    final w = _walker;
    final proj = _proj;
    _riderAlong = proj != null && proj.offset < 250 ? proj.along : null;
    // Fora da rota (mais rápido desde 08/11, perto do Waze/Google): a ~40 m
    // dela (até 100 m com GPS impreciso) em 2 leituras seguidas (~2 s); ou
    // já a 25 m indo na direção contrária à da rota (pegou a saída errada).
    // Uma leitura só não basta: o GPS "pula" em túneis e viadutos.
    if (proj != null && sim == null) {
      final d = proj.offset;
      final limit = max(40.0, min(100.0, p.accuracy * 2));
      final wrongWay = d > 25 && w != null && p.speed > 4 && p.heading >= 0 &&
          DateTime.now().isAfter(_rerouteGraceUntil) &&
          _angleDiff(p.heading, w.at(proj.along).bearing) > 60;
      if (d > limit || wrongWay) {
        // 09/12 (Ricardo, iPhone): a rota começou a ~180 m de onde ele
        // estava (saída de uma posição imprecisa). Na 1ª leitura boa do GPS,
        // longe da rota, recalcula já (mesmo parado), uma vez por rota.
        if (!_startChecked && p.accuracy <= 25) {
          final canNow = !_rerouting &&
              DateTime.now().difference(_lastReroute) >= const Duration(seconds: 5);
          if (d > 60 && !_isExpedition && _trip != null && _helpTarget == null) {
            // Ainda no intervalo entre recálculos: tenta na próxima leitura.
            if (canNow) {
              _startChecked = true;
              _reroute(p);
            }
            return;
          }
          _startChecked = true;
        }
        // Parado (saída demorada, estacionamento, GPS solto dentro de casa):
        // não recalcula a cada leitura; só conta fora da rota andando.
        if (_speedMs < 2) return;
        // 08/12 (Ricardo, parado em casa): o GPS solto "anda" sozinho e
        // recalculava sem parar. Com GPS impreciso só conta andando de verdade.
        if (p.accuracy > 35 && _speedMs < 6) return;
        _offRouteCount++;
        if (_offRouteCount >= 2 && _helpTarget != null) {
          // Indo até um colega: refaz a rota dele, nunca a do grupo.
          _retraceHelp(p);
        } else if (_offRouteCount >= 2 && !_isExpedition && _trip != null) {
          // Navegando sozinho: recalcula como o Waze.
          _reroute(p);
        } else if (_offRouteCount >= 2 && _isExpedition && _stops.length >= 2) {
          // Expedição: capitão recalcula para todos; os outros, só para si.
          _expeditionOffRoute(p);
        } else if (_offRouteCount == 2 && !_offRoute) {
          _offRoute = true;
          say(tr('Você saiu da rota planejada'));
        }
        return;
      }
      _offRouteCount = 0;
      if (p.accuracy <= 25) _startChecked = true;
      if (_checkLane(p, proj, w)) return;
      _checkBackOnExpeditionRoute(p);
      if (_offRoute && d < 40) {
        _offRoute = false;
        nav.syncTo(p.latitude, p.longitude);
        say(tr('Você voltou para a rota'));
      }
    }
    // Na simulação acelerada a moto "pula" muitos metros por leitura: as
    // janelas de aviso crescem nesse tanto (a velocidade continua a real).
    final jump = sim != null ? p.speed * sim.multiplier.value : 0.0;
    String? speech;
    if (w != null && proj != null) {
      // Pela rota: avanço e distâncias medidos na estrada.
      if (!nav.hasRoute) {
        // Em ordem: a saída da rotatória não cai na entrada, que fica ao lado.
        var prev = 0.0;
        nav.attachRoute((la, lo) => prev = w.project(la, lo, after: prev).along,
            bearingAt: (a) => w.at(a).bearing);
      }
      speech = nav.updateAlong(proj.along, p.speed, jump: jump);
    } else {
      speech = nav.update(p.latitude, p.longitude, p.speed + jump / 8);
    }
    if (speech != null) say(speech);
  }

  /// Pista ao lado da rota (expressa x central x local).
  final _lane = LaneWatch();

  /// Andando na pista vizinha: refaz a rota a partir dela (28/12, Marginal).
  /// Em expedição a rota é do grupo: só o limite muda, a rota não.
  bool _checkLane(
      Position p, ({double along, double offset, double bearing}) pr, RouteWalker? w) {
    if (w == null) return false;
    final from = _lane.update(
      lat: p.latitude,
      lng: p.longitude,
      heading: p.heading,
      speed: p.speed,
      accuracy: p.accuracy,
      routeOffset: pr.offset,
      roads: pr.offset < LaneWatch.minOffset
          ? const []
          : ViasService.instance.roadsAt(p.latitude, p.longitude, tieM: 0),
      offRoute: (la, lo) => w.offsetNear(la, lo, pr.along),
      now: DateTime.now(),
    );
    if (from == null || _isExpedition || _trip == null || _helpTarget != null) return false;
    _reroute(p, from: from);
    return true;
  }

  /// Saiu da rota navegando sozinho: calcula uma nova até os pontos que
  /// faltam na hora (e de novo, se preciso, a cada 10 s no máximo).
  Future<void> _reroute(Position p, {LaneStart? from}) async {
    final trip = _trip;
    if (trip == null || _rerouting) return;
    // Em ciclo (6 recálculos em 1 min): espera 30 s em vez de insistir a
    // cada 5 s, e avisa uma vez.
    final now = DateTime.now();
    _rerouteTimes.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (_rerouteTimes.length >= 6) {
      if (now.difference(_lastReroute) < const Duration(seconds: 30)) return;
      debugPrint('Recálculo: em ciclo, esperando 30 s');
    }
    // Entre um recálculo e outro, 5 s (antes 10 s).
    if (DateTime.now().difference(_lastReroute) < const Duration(seconds: 5)) {
      return;
    }
    setState(() => _rerouting = true);
    _lastReroute = DateTime.now();
    // Sem internet da última vez: não repete o aviso a cada tentativa.
    // Um "glug" no lugar da frase "Recalculando a rota" (26/11).
    if (!_rerouteOffline) _voice.recalcChime();
    var next = 1;
    while (next < trip.stops.length - 1 &&
        _stopArrived.contains(trip.stops[next].id)) {
      next++;
    }
    // Saída um pouco à frente, no sentido em que o veículo anda: sem isso o
    // Google podia começar a rota "voltando" (pista do outro sentido ou
    // retorno na hora); o app via a rota nova na direção contrária, achava
    // que saiu dela de novo e recalculava a cada 5 s sem sair do lugar
    // (servidor: 18 recálculos seguidos na Anhanguera, 12/11).
    // Na pista vizinha: sai exatamente dela (o ponto já vem na via).
    final (oLat, oLng) = from == null ? _aheadOfMe(p) : (from.lat, from.lng);
    RouteEngineService.exactStart = from == null ? null : (from.lat, from.lng);
    final nt = await TripService.reroute(trip,
        lat: oLat, lng: oLng, nextStopIndex: next, heading: from?.bearing ?? _movingHeading(p));
    if (!mounted) return;
    _rerouteTimes.add(DateTime.now());
    _rerouteGraceUntil = DateTime.now().add(const Duration(seconds: 5));
    setState(() => _rerouting = false);
    if (nt == null) {
      // Sem internet: avisa uma vez, segue com a rota que já está no celular
      // e tenta de novo a cada 20 s (antes: tentava a cada leitura do GPS).
      if (!_rerouteOffline) {
        _voice.alert(tr('Sem internet: volte para a rota. Recalculo quando a conexão voltar.'));
        _showTrafficBanner(tr('📵 Sem internet: siga para a rota azul'));
      }
      _rerouteOffline = true;
      _lastReroute = DateTime.now().add(const Duration(seconds: 10));
      return;
    }
    _rerouteOffline = false;
    _applyTrip(nt);
  }

  /// Recálculos recentes (para não entrar em ciclo).
  final _rerouteTimes = <DateTime>[];

  /// Logo depois de recalcular: "contramão" não conta (a rota nova pode
  /// começar com uma curva/retorno à frente).
  DateTime _rerouteGraceUntil = DateTime(0);

  /// Ponto ~50 m à frente na direção do movimento (parado: a própria posição).
  (double, double) _aheadOfMe(Position p) {
    if (p.speed < 3 || p.heading < 0) return (p.latitude, p.longitude);
    final d = (p.speed * 4).clamp(30.0, 80.0);
    final h = p.heading * pi / 180;
    final dLat = d * cos(h) / 111320;
    final dLng = d * sin(h) / (111320 * cos(p.latitude * pi / 180));
    return (p.latitude + dLat, p.longitude + dLng);
  }

  /// Rumo do veículo, só em movimento (parado, o rumo do GPS não vale).
  static double? _movingHeading(Position p) =>
      p.speed < 3 || p.heading < 0 ? null : p.heading;

  /// O último recálculo falhou (sem internet).
  bool _rerouteOffline = false;

  /// Diferença entre dois rumos (0 a 180 graus).
  static double _angleDiff(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  /// Roteiro antigo (rota que cortava as curvas): o líder recalcula uma vez,
  /// sozinho, ao abrir o mapa; os participantes recebem a rota nova.
  bool _stopsLoaded = false;
  bool _upgradeTried = false;
  /// Roteiro antigo (rota que cortava as curvas): o líder recalcula uma vez.
  void _maybeUpgradeRoute() {
    final exp = _exp;
    if (_upgradeTried || !_stopsLoaded || exp == null || !_isLeader) return;
    if (_stops.length < 2 ||
        exp.plan.routeVersion >= TripPlan.currentRouteVersion) {
      return;
    }
    _upgradeTried = true;
    _svc.recalculateRoute(_code, exp.plan, _stops);
  }

  /// Troca a rota em uso (recálculo ou rota mais rápida).
  void _applyTrip(Trip nt) {
    _trip = nt;
    // Simulação: a moto de mentira segue a rota nova (começa onde ela está).
    _sim?.followRoute(RouteWalker([
      for (final p in decodePolyline(nt.plan.polyline)) (p.latitude, p.longitude)
    ]));
    // Simulação nunca fica guardada como viagem de verdade (ao reabrir ou
    // conectar o carro, ela voltava como navegação real, 12/11).
    if (_sim == null && !widget.simulate) ActiveTrip.save(nt);
    _etaSpeed = null;
    _stopArrived.clear();
    _stopNearAnnounced.clear();
    _offRouteCount = 0;
    _offRoute = false;
    _startChecked = false;
    _routeSig = '';
    _onStops(nt.stops);
  }

  // ------------------------------------------------------------ trânsito

  Timer? _trafficTimer;
  DateTime _lastDelayAlert = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastDelayMin = 0;
  double? _etaSpeed; // velocidade efetiva com o trânsito de agora (m/s)
  String? _trafficBanner;
  Timer? _trafficBannerTimer;

  /// Navegando sozinho com "Considerar o trânsito do momento": consulta o
  /// Google a cada 5 min. Troca para uma rota bem mais rápida (≥ 5 min de
  /// economia, por outro caminho) ou avisa trânsito intenso na rota atual.
  Future<void> _checkTraffic() async {
    final trip = _trip, p = _me, w = _walker;
    if (!mounted || trip == null || p == null || w == null || _rerouting) {
      return;
    }
    if (!AppSettings.instance.route.value.liveTraffic) return;
    var next = 1;
    while (next < trip.stops.length - 1 &&
        _stopArrived.contains(trip.stops[next].id)) {
      next++;
    }
    final nt = await TripService.reroute(trip,
        lat: p.latitude, lng: p.longitude, nextStopIndex: next,
        heading: _movingHeading(p));
    if (!mounted || nt == null || _rerouting) return;

    final remainingM = _leftOn(w, p);
    final remainingNowS = remainingM / (_etaSpeed ?? trip.averageSpeed);
    final pts = decodePolyline(nt.plan.polyline);
    final mid = pts.isEmpty ? null : pts[pts.length ~/ 2];
    final otherWay = mid != null &&
        _routeRecs.length >= 2 &&
        nearestOnLine(mid.latitude, mid.longitude, _routeRecs).meters > 300;
    final saving = remainingNowS - nt.durationS;
    if (otherWay && saving >= 300) {
      final mins = (saving / 60).round();
      if (_speak('traffic')) _voice.alert(tr('Rota mais rápida encontrada: economia de {0} minutos', [mins]));
      _showTrafficBanner(tr('🚀 Rota mais rápida: economia de {0} min', [mins]));
      _applyTrip(nt);
      return;
    }
    // Mesma rota: atualiza a previsão de chegada com o trânsito de agora.
    if (nt.durationS > 0) _etaSpeed = nt.distanceM / nt.durationS;
    _sayDelay(nt.trafficDelayS, nt.typicalS ?? nt.durationS);
  }

  /// Avisa trânsito intenso; retorna true se o atraso é grande.
  bool _sayDelay(int delay, int base) {
    if (delay < 300 || delay <= 0.15 * base) return false;
    final mins = (delay / 60).round();
    final now = DateTime.now();
    if (now.difference(_lastDelayAlert) > const Duration(minutes: 15) ||
        mins >= _lastDelayMin + 5) {
      _lastDelayAlert = now;
      _lastDelayMin = mins;
      if (_speak('traffic')) _voice.alert(tr('Trânsito intenso na rota: mais {0} minutos', [mins]));
      _showTrafficBanner(tr('🚗 Trânsito intenso na rota: +{0} min', [mins]));
    }
    return true;
  }

  DateTime _lastGoogleRoute = DateTime.fromMillisecondsSinceEpoch(0);

  /// Motor próprio: o tempo do Google corrige a chegada. Com atraso grande e
  /// sozinho, pede ao Google uma rota melhor (no máximo a cada 15 min).
  Future<void> _onRouteDelay(double meters, int durationS, int staticS) async {
    if (durationS <= 0 || staticS <= 0) return;
    _etaSpeed = meters / durationS;
    if (!_sayDelay(durationS - staticS, staticS) || _isExpedition) return;
    final now = DateTime.now();
    if (now.difference(_lastGoogleRoute) < const Duration(minutes: 15)) return;
    _lastGoogleRoute = now;
    DirectionsService.skipEngine = true;
    try {
      await _checkTraffic();
    } finally {
      DirectionsService.skipEngine = false;
    }
  }

  /// Faixa laranja temporária (20 s): trânsito, chuva, metade do trajeto.
  void _showTrafficBanner(String text) {
    // No carro também (Android Auto/CarPlay): a mesma faixa vira aviso na
    // tela do carro (25/11: chuva à frente não aparecia no Android Auto).
    if (CarService.instance.connected.value) CarService.instance.toast(text);
    setState(() => _trafficBanner = text);
    _trafficBannerTimer?.cancel();
    _trafficBannerTimer = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _trafficBanner = null);
    });
  }

  /// A rota vem pronta do roteiro (calculada pelo líder ao planejar), então
  /// os pilotos não consultam a API de rotas. Sem rota, liga as paradas.
  void _updateRoute() {
    final expPoly = _exp?.plan.polyline ?? '';
    // 15/11: o custo saía zerado na expedição. A expedição chega antes das
    // paradas: o custo era calculado com 0 km e não era refeito quando as
    // paradas chegavam. Agora refaz quando a soma dos trechos muda e, sem
    // trechos, usa o comprimento da rota.
    final legs = _stops.fold<int>(0, (a, s) => a + s.legDistanceM);
    final expSig = '$expPoly|$legs';
    if (expSig != _expWalkerSig) {
      final polyChanged = !_expWalkerSig.startsWith('$expPoly|');
      _expWalkerSig = expSig;
      final pts = [for (final q in decodePolyline(expPoly)) (q.latitude, q.longitude)];
      if (polyChanged) _expWalker = pts.length >= 2 ? RouteWalker(pts) : null;
      final ew = _expWalker;
      if (pts.length >= 2 && ew != null) {
        _calcRouteCost(pts, legs > 0 ? legs : ew.length.round());
      }
    }
    final poly = _personalTrip?.plan.polyline ??
        (expPoly.isNotEmpty ? expPoly : _trip?.plan.polyline ?? '');
    final sig = poly.isNotEmpty
        ? poly
        : _stops.map((s) => '${s.lat},${s.lng}').join(';');
    if (sig == _routeSig) return;
    _routeSig = sig;
    setState(() => _route = poly.isNotEmpty
        ? decodePolyline(poly)
        : _stops.map((s) => LatLng(s.lat, s.lng)).toList());
    _routeRecs = [for (final q in _route) (q.latitude, q.longitude)];
    _routeStraight = poly.isEmpty;
    CarService.instance.route(_carRoute);
    // 15/12: a manobra vai junto com a rota, sem esperar o próximo GPS.
    final me = _me;
    if (me != null) {
      CarService.instance.updateNow();
      _sendToCar(me);
    }
    // Rota normal: custo estimado (na expedição, calculado acima).
    final t = _trip;
    if (!_isExpedition && t != null && _routeRecs.length >= 2) {
      _calcRouteCost(_routeRecs, t.distanceM);
    }
    _walker = _routeRecs.length >= 2 ? RouteWalker(_routeRecs) : null;
    // Teste no aparelho (só depuração): o traçado da rota para o GPS falso
    // percorrer exatamente a rota do app.
    if (kDebugMode && _routeRecs.length >= 2) {
      debugPrint('UauGoRoute ${[for (final (la, lo) in _routeRecs) '${la.toStringAsFixed(6)},${lo.toStringAsFixed(6)}'].join(';')}');
    }
    if (kDebugMode && _routeRecs.length >= 2) _diagRouteGeometry();
    _loadChargers(poly);
    // Rota nova: o trânsito da antiga não vale mais.
    _setTrafficRuns(const []);
    _trafficAt = DateTime.fromMillisecondsSinceEpoch(0);
    Future.delayed(const Duration(seconds: 3), _refreshRouteTraffic);
    // Rota nova: as manobras são reposicionadas nela na próxima leitura.
    _nav?.detachRoute();
    if (widget.startNavigation && !_autoStarted && _isExpedition &&
        _routeRecs.length >= 2 && !_navigating) {
      _autoStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_navigating) _startNavigation();
      });
    }
  }

  /// O "Iniciar" do roteiro já ligou a navegação (só uma vez).
  bool _autoStarted = false;

  bool get _isLeader => _exp?.leaderId == widget.uid;

  // ---- Capitão e ferrolhos (expedição)
  bool get _isCaptain => _exp?.captainId == widget.uid;
  bool get _isSweeper => _exp?.sweepers.contains(widget.uid) ?? false;

  /// Capitão, ferrolhos e líder veem quem saiu do trajeto (grade e ⚠️).
  bool get _watchesGroup => _isExpedition && (_isCaptain || _isSweeper || _isLeader);

  /// Visão em grade (apelidos no canto) em vez das bolinhas no mapa.
  bool _groupGrid = false;

  /// Rota da EXPEDIÇÃO (a do grupo), mesmo quando o piloto está numa rota
  /// própria para voltar a ela.
  RouteWalker? _expWalker;
  String _expWalkerSig = '';

  /// Rota própria de quem saiu do trajeto (membro/ferrolho), até voltar.
  Trip? _personalTrip;
  int _backOnExpRoute = 0;

  /// O piloto [m] está fora do trajeto da expedição (mais de 150 m)?
  bool _memberOffRoute(Member m) {
    final w = _expWalker;
    if (w == null || !m.hasLocation || m.isStale) return false;
    return w.project(m.lat!, m.lng!).offset > 150;
  }

  /// Saiu do trajeto da expedição (3 leituras fora). Capitão: a rota de
  /// todos passa a sair dele. Membro/ferrolho: rota própria pelas mesmas
  /// paradas até voltar ao trajeto.
  Future<void> _expeditionOffRoute(Position p) async {
    final exp = _exp;
    if (exp == null || _rerouting) return;
    // Entre um recálculo e outro, 8 s (antes 20 s; pedido de 08/11).
    if (DateTime.now().difference(_lastReroute) < const Duration(seconds: 8)) return;
    _lastReroute = DateTime.now();
    var next = 1;
    while (next < _stops.length - 1 && _stopArrived.contains(_stops[next].id)) {
      next++;
    }
    if (next >= _stops.length) return;
    final remaining = _stops.sublist(next);
    setState(() => _rerouting = true);
    if (_isCaptain && !_backFromHelp) {
      _voice.recalcChime();
      final ok = await _svc.rerouteFromCaptain(_code, exp.plan, p.latitude,
          p.longitude, remaining, _stops.sublist(1, next),
          heading: _movingHeading(p));
      if (!mounted) return;
      setState(() => _rerouting = false);
      if (!ok) _lastReroute = DateTime.fromMillisecondsSinceEpoch(0);
      return;
    }
    _voice.narrate(tr('Você saiu da rota da expedição. Recalculando para você voltar.'));
    final nt = await TripService.build(
      title: exp.name,
      points: [
        TripPoint(tr('Sua posição'), p.latitude, p.longitude, type: StopType.meet),
        for (final s in remaining) TripPoint(s.name, s.lat, s.lng, type: s.type),
      ],
      avoidTolls: exp.plan.avoidTolls,
      avoidHighways: exp.plan.avoidHighways,
      heading: _movingHeading(p),
    );
    if (!mounted) return;
    setState(() => _rerouting = false);
    if (nt == null) {
      _lastReroute = DateTime.fromMillisecondsSinceEpoch(0);
      return;
    }
    _personalTrip = nt;
    _backOnExpRoute = 0;
    _offRouteCount = 0;
    _offRoute = false;
    _routeSig = '';
    _updateRoute();
    _navSig = 'personal';
    _nav = _buildNav([for (final s in nt.stops.skip(1)) ...s.steps]);
    _navSynced = false;
  }

  /// Com rota própria: voltou ao trajeto da expedição (3 leituras a menos de
  /// 40 m)? Então segue a rota do grupo de novo.
  void _checkBackOnExpeditionRoute(Position p) {
    // Indo até um colega: a rota própria vale até chegar nele.
    final help = _helpTarget;
    if (help != null) {
      final (lat, lng) = _helpPosition(help);
      if (distanceMeters(p.latitude, p.longitude, lat, lng) < 80) {
        _endHelp();
        _voice.alert(tr('Você chegou até {0}. Ao seguir, volto para a rota da expedição.', [spokenPlace(help.name)]));
      } else if (distanceMeters(lat, lng, help.lat, help.lng) > 300) {
        // O colega andou: a rota acompanha.
        _retraceHelp(p);
      }
      return;
    }
    final w = _expWalker;
    if (w == null || (_personalTrip == null && !_backFromHelp)) return;
    final off = w.project(p.latitude, p.longitude).offset;
    _backOnExpRoute = off < 40 ? _backOnExpRoute + 1 : 0;
    if (_backOnExpRoute < 3) return;
    _backFromHelp = false;
    if (_personalTrip == null) return;
    _personalTrip = null;
    _routeSig = '';
    _navSig = '';
    _onStops(_stops);
    _voice.narrate(tr('Você voltou para a rota da expedição'));
  }

  /// Colega que o piloto está indo buscar (SOS ou fora da rota). Com [uid],
  /// a rota acompanha a posição dele.
  ({String name, String? uid, double lat, double lng})? _helpTarget;

  /// Foi até um colega e ainda não voltou ao trajeto do grupo: o desvio é
  /// só dele, mesmo sendo o capitão (não muda a rota de todos).
  bool _backFromHelp = false;

  /// Onde o colega está agora (sem posição nova, onde a rota foi traçada).
  (double, double) _helpPosition(
      ({String name, String? uid, double lat, double lng}) t) {
    final m = _members.where((m) => m.uid == t.uid).firstOrNull;
    return m != null && m.hasLocation ? (m.lat!, m.lng!) : (t.lat, t.lng);
  }

  Future<Trip?> _helpTrip(String name, Position p, double lat, double lng) =>
      TripService.build(
        title: tr('Ajuda: {0}', [name]),
        points: [
          TripPoint(tr('Sua posição'), p.latitude, p.longitude, type: StopType.meet),
          TripPoint(name, lat, lng, type: StopType.destination),
        ],
      );

  void _useHelpTrip(Trip nt) {
    _personalTrip = nt;
    _backOnExpRoute = 0;
    _offRouteCount = 0;
    _offRoute = false;
    _routeSig = '';
    _updateRoute();
    _navSig = 'personal';
    _nav = _buildNav([for (final s in nt.stops.skip(1)) ...s.steps]);
    _navSynced = false;
  }

  /// Refaz a rota até o colega (saiu dela ou ele andou), a cada 20 s no
  /// máximo. Sem internet, segue com a rota que já está no celular.
  Future<void> _retraceHelp(Position p) async {
    final t = _helpTarget;
    if (t == null || _rerouting) return;
    // Entre um recálculo e outro, 8 s (antes 20 s; pedido de 08/11).
    if (DateTime.now().difference(_lastReroute) < const Duration(seconds: 8)) return;
    _lastReroute = DateTime.now();
    final (lat, lng) = _helpPosition(t);
    setState(() => _rerouting = true);
    final nt = await _helpTrip(t.name, p, lat, lng);
    if (!mounted) return;
    setState(() => _rerouting = false);
    if (nt == null || _helpTarget != t) return;
    _helpTarget = (name: t.name, uid: t.uid, lat: lat, lng: lng);
    _useHelpTrip(nt);
  }

  /// Fim da rota até o colega (chegou ou desistiu): volta para a do grupo.
  void _endHelp() {
    _helpTarget = null;
    _personalTrip = null;
    _backFromHelp = true;
    _routeSig = '';
    _navSig = '';
    _onStops(_stops);
  }

  /// Rota temporária, dentro do UauGo, até o colega ("Ir até lá" no SOS ou
  /// segurar um piloto). Ao chegar, volta para a rota do grupo.
  Future<void> _goHelp(String name, double lat, double lng, {String? uid}) async {
    final p = _me;
    if (p == null) {
      _snack(tr('Ainda sem a sua posição pelo GPS'));
      return;
    }
    setState(() => _rerouting = true);
    final nt = await _helpTrip(name, p, lat, lng);
    if (!mounted) return;
    setState(() => _rerouting = false);
    if (nt == null) {
      _snack(OfflineRouteService.missingText ??
          tr('Não foi possível traçar a rota até {0}. Confira a internet.', [name]));
      return;
    }
    _helpTarget = (name: name, uid: uid, lat: lat, lng: lng);
    _useHelpTrip(nt);
    if (!_navigating) _startNavigation();
    _voice.alert(tr('Rota até {0}. {1}.', [spokenPlace(name), formatDistance(nt.distanceM)]));
    if (_isExpedition && !_isCaptain) {
      _svc.sendHelping(_code, widget.uid, widget.userName, name, p.latitude, p.longitude);
    }
  }

  final Set<String> _seenHelps = {};
  bool _helpsLoaded = false;

  /// Capitão: alguém saiu para buscar um colega (voz, faixa e carro).
  void _onHelps(List<HelpingItem> list) {
    final fresh = list.where((h) => !_seenHelps.contains(h.id)).toList();
    _seenHelps.addAll(list.map((h) => h.id));
    if (!_helpsLoaded) {
      _helpsLoaded = true;
      return;
    }
    if (!_isCaptain) return;
    for (final h in fresh.reversed) {
      if (h.uid == widget.uid) continue;
      final text = tr('{0} está indo até {1}', [h.name, h.target]);
      _voice.alert(text);
      _showTrafficBanner('🧭 $text');
      _noteToCar('🧭 $text');
    }
  }

  /// Trocou o capitão: avisa todo mundo (e por voz quem virou capitão).
  void _onCaptainChanged(String uid) {
    if (uid == widget.uid) {
      _voice.narrate(tr('Agora você é o capitão da expedição'));
      _snack(tr('Agora você é o capitão: o seu desvio recalcula a rota de todos.'));
      return;
    }
    final name = _members.where((m) => m.uid == uid).firstOrNull?.name ?? tr('Outro piloto');
    _snack(tr('{0} agora é o capitão da expedição.', [name]));
  }

  /// O capitão passa a capitania para outro membro.
  Future<void> _passCaptain(Member m) async {
    final exp = _exp;
    if (exp == null || !_isCaptain || m.uid == widget.uid) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.bold))),
          if (m.hasLocation)
            ListTile(
              leading: const Icon(Icons.my_location),
              title: Text(tr('Ver no mapa')),
              onTap: () => Navigator.pop(ctx, 'map'),
            ),
          ListTile(
            leading: Icon(Icons.flag),
            title: Text(tr('Passar a capitania')),
            subtitle: Text(tr('O desvio dele passa a recalcular a rota de todos')),
            onTap: () => Navigator.pop(ctx, 'captain'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'map') {
      _focus(m.lat!, m.lng!);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Passar a capitania para {0}?', [m.name])),
        content: Text(tr('Você deixa de ser o capitão. O desvio do novo capitão é que passa a recalcular a rota de todos.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Passar'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _svc.setRoles(_code, m.uid, [...exp.sweepers]..remove(m.uid));
    } catch (e) {
      _snack(tr('Não foi possível salvar: {0}', [e]));
    }
  }

  /// Escolhe o capitão e os ferrolhos (o líder); o capitão só passa a
  /// capitania.
  Future<void> _editRoles(Member m) async {
    final exp = _exp;
    if (exp == null) return;
    if (!_isLeader) {
      await _passCaptain(m);
      return;
    }
    final sweeper = exp.sweepers.contains(m.uid);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.bold))),
          if (m.hasLocation)
            ListTile(
              leading: const Icon(Icons.my_location),
              title: Text(tr('Ver no mapa')),
              onTap: () => Navigator.pop(ctx, 'map'),
            ),
          ListTile(
            leading: Icon(Icons.flag),
            title: Text(tr('Tornar capitão')),
            subtitle: Text(tr('Puxa o comboio: só o desvio dele recalcula a rota de todos')),
            enabled: exp.captainId != m.uid,
            onTap: () => Navigator.pop(ctx, 'captain'),
          ),
          ListTile(
            leading: Icon(Icons.shield_moon),
            title: Text(sweeper ? tr('Deixar de ser ferrolho') : tr('Tornar ferrolho')),
            subtitle: Text(sweeper
                ? tr('Volta a ser membro')
                : tr('Fecha o comboio (até {0})', [Expedition.maxSweepers])),
            enabled: sweeper || exp.sweepers.length < Expedition.maxSweepers,
            onTap: () => Navigator.pop(ctx, 'sweeper'),
          ),
        ]),
      ),
    );
    if (choice == null) return;
    if (choice == 'map') {
      _focus(m.lat!, m.lng!);
      return;
    }
    var captain = exp.captainId;
    final sweepers = [...exp.sweepers];
    if (choice == 'captain') {
      captain = m.uid;
      sweepers.remove(m.uid);
    } else if (sweeper) {
      sweepers.remove(m.uid);
    } else {
      sweepers.add(m.uid);
      if (captain == m.uid) captain = exp.leaderId;
    }
    try {
      await _svc.setRoles(_code, captain, sweepers);
    } catch (e) {
      _snack(tr('Não foi possível salvar: {0}', [e]));
    }
  }

  /// Papel do piloto, para mostrar na lista ("Capitão", "Ferrolho").
  String? _roleOf(String uid) {
    final exp = _exp;
    if (exp == null) return null;
    if (exp.captainId == uid) return tr('Capitão');
    if (exp.sweepers.contains(uid)) return tr('Ferrolho');
    return null;
  }

  /// Grade com os apelidos (capitão/ferrolhos): ⚠️ em quem saiu do trajeto;
  /// tocar mostra o piloto no mapa.
  Widget _groupGridPanel() {
    // Quem saiu do trajeto primeiro (o capitão vê na hora), depois quem está
    // sem sinal por último; no empate, pelo nome.
    int rank(Member m) => _memberOffRoute(m) ? 0 : (m.isStale ? 2 : 1);
    final others = [
      for (final m in _members)
        if (m.uid != widget.uid) m
    ]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.compareTo(b.name);
      });
    // Muitos pilotos (ex.: 20 motos): duas colunas, menos rolagem.
    final twoCols = others.length > 8;
    final itemW = twoCols ? 128.0 : 178.0;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh.withAlpha(235),
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: twoCols ? 270 : 190,
            maxHeight: MediaQuery.of(context).size.height * 0.6),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(6),
          child: Wrap(children: [
          for (final m in others)
            SizedBox(width: itemW, child: InkWell(
              onTap: m.hasLocation
                  ? () {
                      setState(() => _follow = false);
                      _focus(m.lat!, m.lng!);
                    }
                  : null,
              onLongPress: () => _askRouteToMember(m),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
                child: Row(children: [
                  if (_memberOffRoute(m))
                    const Icon(Icons.priority_high, color: Colors.amber, size: 20)
                  else
                    Icon(Icons.circle,
                        size: 10,
                        color: m.isStale ? Colors.grey : Color(m.bike.color)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(m.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: m.isStale ? Colors.grey : null)),
                  ),
                  Text(m.hasLocation && !m.isStale ? '${(m.speed * 3.6).round()}' : '—',
                      style: const TextStyle(fontSize: 12)),
                ]),
              ),
            )),
        ]),
        ),
      ),
    );
  }

  /// Segurou um piloto (capitão, ferrolho ou líder): oferece ir até ele,
  /// para buscar quem saiu da rota. O capitão vai pelo Google Maps; os outros,
  /// por uma rota só deles no UauGo (a do grupo não muda).
  Future<void> _askRouteToMember(Member m) async {
    if (!_watchesGroup || m.uid == widget.uid || !m.hasLocation) return;
    HapticFeedback.mediumImpact();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Traçar rota até {0}?', [m.name])),
        content: Text(m.isStale
            ? tr('Sem sinal agora: a rota vai até a última posição recebida.')
            : tr('A rota vai até a posição atual do piloto.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancelar'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Traçar rota'))),
        ],
      ),
    );
    if (go != true) return;
    if (_isCaptain) {
      await _navigate(m.lat!, m.lng!);
    } else {
      await _goHelp(m.name, m.lat!, m.lng!, uid: m.uid);
    }
  }

  // ---- Minimapa da expedição (08/12)

  /// Ligado/desligado pelo piloto (lembrado); começa ligado.
  bool _miniMapOn = true;

  /// Largura medida da coluna da esquerda (o minimapa fica ao lado dela).
  double _leftColW = 60;

  /// Expedição com rota e mais alguém com posição.
  bool get _miniMapAvailable =>
      _isExpedition &&
      _routeRecs.length >= 2 &&
      _members.any((m) => m.uid != widget.uid && m.hasLocation);

  Future<void> _setMiniMap(bool on) async {
    setState(() => _miniMapOn = on);
    (await SharedPreferences.getInstance()).setBool('expMiniMap', on);
    final p = _me;
    if (p != null) {
      CarService.instance.updateNow();
      _sendToCar(p);
    }
  }

  List<MiniRider> _miniRiders() {
    final me = _me;
    return [
      for (final m in _members)
        if (m.uid != widget.uid && m.hasLocation)
          () {
            final p = _memberPos(m);
            return MiniRider(m.uid, m.name, p.latitude, p.longitude,
                Color(0xFF000000 | (m.bike.color & 0xFFFFFF)),
                stale: m.isStale);
          }(),
      if (me != null)
        MiniRider(widget.uid, tr('Você'), me.latitude, me.longitude,
            const Color(0xFFFF7A1A), me: true),
    ];
  }

  /// Minimapa desligado: botãozinho no mesmo canto para ligar de novo.
  Widget _miniMapButton() => Semantics(
        button: true,
        label: tr('Mostrar o minimapa da expedição'),
        child: Material(
          color: const Color(0xFF0F1B2D),
          shape: const CircleBorder(side: BorderSide(color: Colors.white, width: 1.5)),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _setMiniMap(true),
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Icon(Icons.route, color: Color(0xFFFFD400), size: 24),
            ),
          ),
        ),
      );

  /// Mede a coluna da esquerda depois do quadro (o minimapa vai ao lado).
  void _measureLeftCol() {
    if (!mounted) return;
    double? width(GlobalKey k) {
      final box = k.currentContext?.findRenderObject() as RenderBox?;
      return box != null && box.hasSize ? box.size.width : null;
    }
    final l = width(_kLeftCol), r = width(_kRightCol);
    final lb = _kLeftCol.currentContext?.findRenderObject() as RenderBox?;
    final lh = lb != null && lb.hasSize ? lb.size.height : null;
    if ((l != null && (l - _leftColW).abs() > 1) || (r != null && (r - _rightColW).abs() > 1) ||
        (lh != null && (lh - _leftColH).abs() > 1)) {
      setState(() {
        if (l != null) _leftColW = l;
        if (r != null) _rightColW = r;
        if (lh != null) _leftColH = lh;
      });
    }
  }

  /// Altura medida da coluna da esquerda (em pé o minimapa fica acima dela).
  double _leftColH = 300;

  /// Largura medida da coluna de botões da direita (deitado pode ser dupla).
  double _rightColW = 60;

  /// Pilotos mostrados no carro ("Pilotos do grupo"): o toque vem pelo número.
  List<Member> _carPilots = const [];

  List<Member> _carPilotList() {
    int rank(Member m) => _memberOffRoute(m) ? 0 : (m.isStale ? 2 : 1);
    return [
      for (final m in _members)
        if (m.uid != widget.uid) m
    ]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.compareTo(b.name);
      });
  }

  /// Abre o roteiro da expedição.
  Future<void> _openPlan() async {
    final start = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => PlanScreen(code: _code, uid: widget.uid)));
    // "Iniciar" no roteiro: já liga a navegação (a rota nova chega pelo
    // Firestore; espera um instante se ainda não chegou).
    if (start != true || !mounted || _navigating) return;
    for (var i = 0; i < 10 && _routeRecs.length < 2; i++) {
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
    }
    if (_routeRecs.length >= 2) _startNavigation();
  }

  /// SOS do grupo mudaram: avisa os novos (voz, vibração e janela).
  void _onAlerts(List<SosAlert> alerts) {
    setState(() => _alerts = alerts);
    _sendGroupToCar();
    final fresh = alerts.where((a) => !_seenAlerts.contains(a.id)).toList();
    _seenAlerts.addAll(alerts.map((a) => a.id));
    // Alertas antigos aparecem só na faixa vermelha, sem pop-up.
    if (!_alertsLoaded) {
      _alertsLoaded = true;
      return;
    }
    for (final a in fresh) {
      if (a.uid == widget.uid) continue;
      final me = _me;
      _voice.alert(
        sosSpeech(
            a.name,
            me == null
                ? null
                : Geolocator.distanceBetween(
                    me.latitude, me.longitude, a.lat, a.lng)),
        urgent: true,
      );
      _showAlertDialog(a);
    }
  }

  // ------------------------------------------------------------ pedidos ao grupo

  /// Pedidos já vistos e OKs já avisados (o 1º lote, ao entrar, é calado).
  final Set<String> _seenRequests = {};
  final Set<String> _seenAcks = {};
  bool _requestsLoaded = false;

  /// Pedido esperando o OK do capitão/líder (o "sim" falado confirma).
  GroupRequestItem? _pendingAck;

  /// Capitão ou líder: quem confirma os pedidos.
  bool get _canAck => _isCaptain || _isLeader;

  /// Pedidos do grupo: novos (fala e mostra) e OKs do capitão.
  void _onRequests(List<GroupRequestItem> list) {
    final fresh = list.where((r) => !_seenRequests.contains(r.id)).toList();
    final acked = list
        .where((r) => r.ackName != null && !_seenAcks.contains(r.id))
        .toList();
    _seenRequests.addAll(list.map((r) => r.id));
    _seenAcks.addAll(acked.map((r) => r.id));
    if (!_requestsLoaded) {
      _requestsLoaded = true;
      return;
    }
    for (final r in fresh.reversed) {
      if (r.uid == widget.uid) continue;
      final text = groupRequestSpeech(r.name, r.kind);
      if (_canAck && r.ackName == null) {
        // Capitão/líder: pede o OK (toque ou "sim").
        _pendingAck = r;
        _voice.alert(tr('{0}. Diga sim para confirmar.', [text]));
        _sendGroupToCar();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 30),
          content: Text('${r.kind.emoji} $text'),
          action: SnackBarAction(label: tr('OK 👍'), onPressed: () => _ackRequest(r)),
        ));
      } else {
        _voice.alert(text);
        _showTrafficBanner('${r.kind.emoji} $text');
        _noteToCar('${r.kind.emoji} $text');
      }
    }
    for (final r in acked) {
      if (_pendingAck?.id == r.id) _pendingAck = null;
      if (r.uid == widget.uid) {
        _voice.alert(tr('{0} viu seu pedido.', [r.ackName]));
        _showTrafficBanner(tr('👍 {0} viu seu pedido: {1}', [r.ackName, r.kind.label]));
        _noteToCar(tr('👍 {0} viu seu pedido: {1}', [r.ackName, r.kind.label]));
      } else if (!_canAck) {
        _showTrafficBanner(tr('👍 {0} confirmou o pedido de {1}', [r.ackName, r.name]));
        _noteToCar(tr('👍 {0} confirmou o pedido de {1}', [r.ackName, r.name]));
      }
    }
  }

  /// "OK 👍" no pedido (capitão/líder).
  Future<void> _ackRequest(GroupRequestItem r) async {
    if (_pendingAck?.id == r.id) _pendingAck = null;
    _sendGroupToCar();
    try {
      await _svc.ackRequest(_code, r.id, widget.uid, widget.userName);
      _snack(tr('👍 Confirmado para {0}', [r.name]));
    } catch (_) {
      // Outro (capitão ou líder) já confirmou.
    }
  }

  /// Envia um pedido só para os pilotos da expedição.
  Future<void> _sendGroupRequest(GroupRequest kind) async {
    try {
      final p = _me ?? await Geolocator.getCurrentPosition();
      _svc.sendRequest(
          _code, widget.uid, widget.userName, kind, p.latitude, p.longitude);
      AnalyticsService.event('group_request', {'kind': kind.name});
      _voice.reply(tr('Pedido enviado ao grupo: {0}.', [kind.label]));
      _snack(tr('{0} Enviado ao grupo: {1}', [kind.emoji, kind.label]));
    } catch (e) {
      _snack(tr('Não foi possível enviar: {0}', [e]));
    }
  }

  /// Botão acima do SOS: os atalhos de pedido ao grupo.
  void _showGroupRequests() {
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(tr('Pedido ao grupo'),
                style: Theme.of(ctx).textTheme.titleLarge),
            subtitle: Text(
                tr('Só os pilotos desta expedição recebem (voz e notificação). Também por voz: "UauGo, preciso abastecer".')),
          ),
          for (final r in GroupRequest.values)
            ListTile(
              minVerticalPadding: 14,
              leading: Text(r.emoji, style: const TextStyle(fontSize: 30)),
              title: Text(r.label,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.pop(ctx);
                _sendGroupRequest(r);
              },
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  // ------------------------------------------------------------ ações

  /// Envia um SOS aos pilotos da expedição (segurar o botão) e abre os
  /// telefones de emergência.
  Future<void> _sendSos() async {
    HapticFeedback.heavyImpact();
    try {
      final p = _me ?? await Geolocator.getCurrentPosition();
      final id =
          _svc.sendSos(_code, widget.uid, widget.userName, p.latitude, p.longitude);
      if (!mounted) return;
      CarService.instance.toast(tr('🚨 SOS enviado aos pilotos da expedição'));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: Colors.red.shade700,
        duration: const Duration(seconds: 8),
        content: Text(tr('🚨 SOS enviado aos pilotos da expedição')),
        action: SnackBarAction(
          label: 'CANCELAR',
          textColor: Colors.white,
          onPressed: () => _svc.resolveAlert(_code, id),
        ),
      ));
      // Também o contato de emergência (SMS com a localização).
      _sosToContact();
    } catch (e) {
      _snack(tr('Não foi possível obter sua posição: {0}', [e]));
    }
  }

  /// Segurou no mapa: adiciona uma parada ali (expedição).
  Future<void> _addStopAt(LatLng pos) async {
    if (!_isLeader) {
      _snack(tr('Só o líder altera o roteiro'));
      return;
    }
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Nova parada')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
              hintText: tr('Ex: Posto, almoço, mirante, pernoite')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: Text(tr('Adicionar'))),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final ok = await _svc.addToItinerary(
      code: _code,
      uid: widget.uid,
      plan: _exp?.plan ?? const TripPlan(),
      current: _stops,
      name: name.trim(),
      lat: pos.latitude,
      lng: pos.longitude,
    );
    if (!ok) _snack(tr('Parada salva, mas a rota não pôde ser recalculada'));
  }

  /// Opções de uma parada (navegar até ela, ver no mapa).
  void _stopOptions(Stop s) {
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(s.name,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(_dist(s.lat, s.lng).replaceFirst(' · ', '')),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(tr('Detalhes de turismo')),
            subtitle: Text(tr('Atrações num raio de 50 km, com fotos')),
            onTap: () {
              Navigator.pop(ctx);
              _openNaRota(s.lat, s.lng, s.name, 0);
            },
          ),
          ListTile(
            leading: const Icon(Icons.hotel_outlined),
            title: Text(tr('Hospedagem e postos')),
            subtitle: Text(tr('Hotéis mais baratos e postos famosos entre motociclistas')),
            onTap: () {
              Navigator.pop(ctx);
              _openNaRota(s.lat, s.lng, s.name, s.type == StopType.overnight ? 1 : 2);
            },
          ),
          ListTile(
            leading: const Icon(Icons.restaurant_outlined),
            title: Text(tr('Restaurantes')),
            subtitle: Text(tr('Perto da parada, com aberto ou fechado')),
            onTap: () {
              Navigator.pop(ctx);
              _openNaRota(s.lat, s.lng, s.name, 3);
            },
          ),
          ListTile(
            leading: Icon(Icons.navigation),
            title: Text(tr('Navegar até aqui (Google Maps)')),
            onTap: () {
              Navigator.pop(ctx);
              _navigate(s.lat, s.lng);
            },
          ),
          if (_isExpedition)
            ListTile(
              leading: const Icon(Icons.route),
              title: Text(_isLeader ? tr('Editar no roteiro') : tr('Ver roteiro')),
              onTap: () {
                Navigator.pop(ctx);
                _openPlan();
              },
            ),
          // Rota normal: tirar uma parada do meio (não a saída nem o destino).
          if (_canCancelSoloStop(s))
            ListTile(
              leading: const Icon(Icons.wrong_location_outlined, color: Colors.red),
              title: Text(tr('Cancelar esta parada')),
              subtitle: Text(tr('A rota é recalculada sem ela')),
              onTap: () {
                Navigator.pop(ctx);
                _removeSoloStop(s);
              },
            ),
        ]),
      ),
    );
  }

  /// "Na rota": turismo, hospedagem e postos perto do ponto. Navegando sem
  /// comboio, dá para incluir o lugar como parada.
  void _openNaRota(double lat, double lng, String name, int tab) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NaRotaScreen(
        lat: lat,
        lng: lng,
        lugar: name,
        aba: tab,
        onAddStop: _canAddSoloStop ? _insertSoloStop : null,
        rota: _route,
      ),
    ));
  }

  /// Abre o app do Google Maps navegando até o ponto.
  Future<void> _navigate(double lat, double lng) async {
    final uri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Move a câmera até um ponto e para de acompanhar a moto.
  void _focus(double lat, double lng) {
    _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(lat, lng), 15));
  }

  /// Recentralização automática (23/11): 5 s depois do último toque no mapa,
  /// a câmera volta sozinha para o veículo (mesmo zoom e sentido de antes),
  /// deslizando. Cada novo toque recomeça a contagem. Vale para mapa e 3D,
  /// em pé e deitado (o 3D sempre acompanha; o mapa por baixo também volta).
  static const _autoRecenterAfter = Duration(seconds: 5);
  Timer? _autoRecenterTimer;
  bool _smoothNextCamera = false;

  void _armAutoRecenter() {
    _autoRecenterTimer?.cancel();
    _autoRecenterTimer = Timer(_autoRecenterAfter, () {
      if (!mounted || _follow || _touchStart != null || _me == null) return;
      _smoothNextCamera = true;
      _recenter();
      _smoothNextCamera = false;
    });
  }

  /// Volta a câmera para a moto (no modo atual) depois de arrastar o mapa.
  void _recenter() {
    setState(() => _follow = true);
    _lastFit = DateTime.fromMillisecondsSinceEpoch(0);
    final p = _me;
    if (p != null) _updateCamera(p, force: true);
  }

  /// Botão 3D/mapa (celular e barra da simulação): no 3D vai para o mapa;
  /// no mapa vai para o 3D, voltando antes à visão solo se estiver "de cima"
  /// (de cima o 3D não existe e o botão sumia, 11/11).
  Future<void> _toggle3dMap() async {
    if (_show3d) {
      _setMode3d(_Mode3d.map);
      return;
    }
    // Expedição ainda sem navegar: o 3D anda junto com a navegação.
    if (_isExpedition && !_navigating && _sim == null) _startNavigation();
    if (_view == _MapView.convoy) await _toggleView();
    if (mounted) _setMode3d(_Mode3d.always);
  }

  /// Troca entre Comboio (de cima) e Solo (primeira pessoa).
  Future<void> _toggleView() async {
    setState(() {
      _view = _view == _MapView.convoy ? _MapView.solo : _MapView.convoy;
      _follow = true;
    });
    (await SharedPreferences.getInstance()).setString('mapView', _view.name);
    final p = _me;
    if (p != null) {
      _updateCamera(p, force: true);
    } else if (_view == _MapView.convoy) {
      // Sem GPS ainda: volta a câmera para a vista de cima.
      _moveCamera(CameraUpdate.newCameraPosition(const CameraPosition(
          target: LatLng(-15.78, -47.93), zoom: 4)));
    }
  }

  /// Anima a câmera do mapa.
  void _moveCamera(CameraUpdate u) {
    final map = _map;
    if (map == null) return;
    _camFrom = _camTo = _camShown = null; // movida à mão/zoom: recomeça
    map.animateCamera(u, duration: const Duration(milliseconds: 900));
  }

  /// Ponto [meters] à frente de (lat, lng) na direção [bearing].
  static LatLng _ahead(double lat, double lng, double bearing, double meters) {
    final b = bearing * pi / 180;
    final dLat = meters * cos(b) / 111320;
    final dLng = meters * sin(b) / (111320 * cos(lat * pi / 180));
    return LatLng(lat + dLat, lng + dLng);
  }

  /// Câmera acompanhando a moto: de cima, o grupo todo ou primeira pessoa
  /// (inclinada, girando com a direção). [force] ignora o intervalo mínimo.
  void _updateCamera(Position p, {bool force = false}) {
    // Rumo pelo deslocamento (a cada 8 m): mais estável que o do GPS e
    // funciona em aparelhos que não informam a direção. Parado, mantém.
    final from = _bearingFrom;
    if (from == null) {
      _bearingFrom = p;
    } else if (distanceMeters(
            from.latitude, from.longitude, p.latitude, p.longitude) >=
        8) {
      _bearing = bearingBetween(
          from.latitude, from.longitude, p.latitude, p.longitude);
      _bearingFrom = p;
    }
    // Sentido do road snapping: na rota, o da própria via; fora dela, o do
    // GPS quando confiável ou o do deslocamento. Nunca a bússola. Parado,
    // mantém o último (não gira sozinho).
    final shown = _snapper.display;
    if (shown != null && _snapper.speed > 1.5) _bearing = shown.bearing;
    if (_map == null || (!_follow && !force)) return;
    final here = _shownPoint(p);

    if (_view == _MapView.solo && AppSettings.instance.northUp.value) {
      // Norte para cima: mapa plano, sem girar, centrado no piloto.
      _followCamera((CameraPosition(
        target: here,
        zoom: (_navZoomBase + _zoomOffset).clamp(12.0, _navZoomMax),
        tilt: 0,
        bearing: 0,
      )), force);
      return;
    }

    if (_view == _MapView.solo) {
      // Primeira pessoa: moto na parte de baixo da tela, olhando a estrada.
      // Perto de uma saída/conversão (até 400 m), aproxima sozinho para o
      // piloto ver por onde sair; depois volta.
      final turn = _navigating ? _upcomingTurn(p) : null;
      final nearTurn = turn != null && turn.meters < 400 && !turn.step.isSilent &&
          turn.step.maneuver.isNotEmpty && turn.step.maneuver != 'straight';
      final zoom = (_navZoomBase + _zoomOffset + (nearTurn ? 0.8 : 0)).clamp(12.0, _navZoomMax);
      _followCamera((CameraPosition(
        // Quanto mais afastado o zoom, mais à frente fica o centro.
        // Deitado a tela é baixa: centro menos à frente, senão o "Você"
        // ficava embaixo dos botões (bateria de testes em SP, 06/11).
        // A câmera mira o PRÓPRIO veículo; a margem de cima do mapa
        // (_soloPadTop) o põe na parte de baixo da tela, vendo a estrada à
        // frente. Antes o centro ia "à frente" do veículo e o ícone era um
        // marcador do Google: os dois andavam separados e, rápido (5x),
        // o ícone pulava e sumia atrás da barra (vídeos de 16/11).
        target: here,
        zoom: zoom,
        tilt: 65,
        bearing: _bearing,
      )), force);
      return;
    }

    final others = [
      for (final m in _members)
        if (m.uid != widget.uid && m.hasLocation && !m.isStale)
          _memberPos(m)
    ];
    if (_showAll && others.isNotEmpty) {
      // O grupo muda pouco: reenquadra a cada 10 s.
      final now = DateTime.now();
      if (!force && now.difference(_lastFit) < const Duration(seconds: 10)) {
        return;
      }
      _lastFit = now;
      final pts = [here, ...others];
      var s = pts.first.latitude, n = s, w = pts.first.longitude, e = w;
      for (final q in pts) {
        s = min(s, q.latitude);
        n = max(n, q.latitude);
        w = min(w, q.longitude);
        e = max(e, q.longitude);
      }
      if (n - s < 0.004 && e - w < 0.004) {
        _moveCamera(CameraUpdate.newCameraPosition(
            CameraPosition(target: here, zoom: 16)));
      } else {
        _moveCamera(CameraUpdate.newLatLngBounds(
            LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
            90));
      }
      return;
    }
    // Comboio, só a minha moto: vista de cima, norte para cima.
    _followCamera((CameraPosition(
        // 23/11: 14 (era 15,5), mais área em volta, como a vista solo.
        target: here, zoom: (14.0 + _zoomOffset).clamp(5.0, 20.0))), force);
  }

  // ---- Câmera acompanhando: desliza no MESMO passo do ícone "Você"
  // (mesmo relógio, sem aceleração). Com a animação do Google (acelera e
  // freia) o ícone ia para frente e para trás na tela (05/11).
  CameraPosition? _camFrom, _camTo, _camShown;

  /// Giro atual do mapa (graus), para a bússola.
  final _mapBearing = ValueNotifier<double>(0);

  /// Distância que já não desliza (vai direto): GPS 300 m, simulação 3 km.
  double get _jumpMeters => _sim != null ? 3000 : 300;

  void _followCamera(CameraPosition to, bool force) {
    final map = _map;
    if (map == null) return;
    final cur = _camShown;
    if (cur == null || force ||
        distanceMeters(cur.target.latitude, cur.target.longitude,
                to.target.latitude, to.target.longitude) >
            _jumpMeters) {
      _camFrom = _camTo = null;
      _camShown = to;
      if (_smoothNextCamera) {
        // Recentralização automática: desliza em vez de pular.
        _smoothNextCamera = false;
        map.animateCamera(CameraUpdate.newCameraPosition(to),
            duration: const Duration(milliseconds: 900));
      } else {
        map.moveCamera(CameraUpdate.newCameraPosition(to));
      }
      return;
    }
    // Passos pequenos e instantâneos (moveCamera) junto com o ícone. A
    // animação do Google (animateCamera) de 1,1 s com uma leitura por segundo
    // fazia fila: o mapa ficava cada vez mais para trás (06/11, registros).
    _camFrom = cur;
    _camTo = to;
    _ensureGlideTimer();
  }

  /// Posição da câmera no instante [t] (0 a 1) do deslize.
  static CameraPosition _lerpCam(CameraPosition a, CameraPosition b, double t) {
    double l(double x, double y) => x + (y - x) * t;
    var db = (b.bearing - a.bearing) % 360;
    if (db > 180) db -= 360;
    return CameraPosition(
      target: LatLng(l(a.target.latitude, b.target.latitude),
          l(a.target.longitude, b.target.longitude)),
      zoom: l(a.zoom, b.zoom),
      tilt: l(a.tilt, b.tilt),
      bearing: (a.bearing + db * t) % 360,
    );
  }

  /// Botões + e −: acompanhando, ajusta o zoom de acompanhamento;
  /// com o mapa solto, só aproxima/afasta.
  void _zoom(double delta) {
    final p = _me;
    if (_follow && p != null && !(_view == _MapView.convoy && _showAll)) {
      _zoomOffset = (_zoomOffset + delta).clamp(-10.0, _navZoomMax - _navZoomBase);
      _updateCamera(p, force: true);
    } else {
      _moveCamera(CameraUpdate.zoomBy(delta));
    }
  }

  // ------------------------------------------------------------ velocidade

  /// Velocidade (do GPS ou calculada), limite da pista em que o piloto está
  /// (só pontos da rota, quando navegando) e o alerta de excesso.
  void _updateSpeed(Position p) {
    // Baixa os limites do estado ao abrir e a cada ~20 km rodados.
    final c = _limitsCheckedAt;
    if (c == null ||
        distanceMeters(c.latitude, c.longitude, p.latitude, p.longitude) >
            20000) {
      _limitsCheckedAt = p;
      _speedSvc.ensureFor(p.latitude, p.longitude);
      PoiService.instance.ensureFor(p.latitude, p.longitude);
    }
    // Velocidade do GPS; se o aparelho não informar, calcula pelo deslocamento.
    // Parado, o GPS "treme" alguns metros: isso não pode virar velocidade
    // (aparecia 5–12 km/h com o veículo parado).
    final prev = _prevPos;
    _prevPos = p;
    double raw;
    if (gpsSpeedIsNoise(
        speed: p.speed, speedAccuracy: p.speedAccuracy, accuracy: p.accuracy)) {
      raw = 0;
    } else if (p.speed > 0.5) {
      raw = p.speed;
    } else if (p.speedAccuracy > 0 || prev == null) {
      // O aparelho mede a velocidade e diz que está parado: vale zero.
      raw = 0;
    } else {
      // Sem velocidade do aparelho: a do road snapping, medida em 2 a 6 s
      // só com leituras boas e zerada em saltos (pelo deslocamento de uma
      // leitura para a outra aparecia 1252 km/h quando a posição pulava de
      // casa para o lugar certo — painel do carro, 16/11).
      raw = _snapper.speed;
    }
    // Abaixo de ~3 km/h mostra 0; acima, suaviza um pouco os saltos.
    _speedMs = raw < 0.8 ? 0 : (_speedMs < 0.8 ? raw : _speedMs * 0.3 + raw * 0.7);
    final kmh = _speedMs * 3.6;
    // Em cima da rota: só vale o limite de pontos da rota (não a marginal).
    final w = _walker, pr = _proj;
    // Na pista vizinha (28/12: 50 da pista do lado na expressa de 90) vale a
    // via mais perto do veículo, não a da rota.
    final onRoute = w != null && pr != null && pr.offset < 40 &&
        !(_navigating && _sim == null && _lane.onNeighbor);
    // Na rota: o limite vem do PERFIL da rota (saídas e alças curtas são
    // ignoradas); fora dela (ou sem perfil), do ponto mais próximo.
    final prof = onRoute ? _routeLimitProfile(w, pr.along) : null;
    final mapFound = prof?.at(pr!.along, kmh: kmh) ??
        _speedSvc.lookup(p.latitude, p.longitude, _bearing, _speedMs,
            routeOffset:
                onRoute ? (la, lo) => w.offsetNear(la, lo, pr.along) : null,
            withFix: false);
    // Correção da via (Gold/administração): vale aqui e segue pela estrada
    // até o mapa mudar de limite ou 5 km (antes, só 300 m e, com rota, nem
    // isso até o perfil ser refeito).
    final carried = _fixCarry.update(p.latitude, p.longitude,
        fixHere: SpeedFixService.instance.roadKmh(p.latitude, p.longitude, _speedMs > 2 ? _bearing : -1),
        mapHere: mapFound?.kmh);
    final found = carried != null ? RoadLimit(carried, false, src: 'fix') : mapFound;
    final before = _roadLimit;
    _roadLimit = _limitTracker.update(found, DateTime.now(),
        kmh: kmh, onExit: prof != null && prof.onExit(pr!.along));
    // Só no UauGo2 (debug): de onde veio cada troca de placa (11/11: 110
    // dentro da cidade na simulação).
    if (kDebugMode && _roadLimit?.kmh != before?.kmh) {
      final pt = _speedSvc.lookup(p.latitude, p.longitude, _bearing, _speedMs);
      debugPrint('Limite: ${before?.kmh} -> ${_roadLimit?.kmh} '
          '(perfil ${prof?.at(pr?.along ?? -1)?.kmh}, ponto ${pt?.kmh}${pt?.estimated == true ? ' est' : ''}, '
          'src ${_roadLimit?.src}, along ${pr?.along.round()}, '
          '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}, ${kmh.round()} km/h)');
    }
    final speech = _speedAlerter.update(
        kmh, _roadLimit, _speedSvc.settings.value, DateTime.now());
    if (speech != null) _voice.alert(speech);
    _checkReducedSpeedAhead(p, onRoute ? pr.along : null);
    _checkRodizio(p);
  }

  // ---- Rodízio de São Paulo (placa salva só no celular)
  String _plate = '';
  bool _plateLoaded = false;
  String _rodizioSaid = '';
  DateTime _rodizioChecked = DateTime.fromMillisecondsSinceEpoch(0);

  /// Entrou no centro expandido no dia/horário de rodízio da placa: avisa
  /// uma vez por dia (só carro, camionete, caminhão...; moto não).
  void _checkRodizio(Position p) {
    final now = DateTime.now();
    if (now.difference(_rodizioChecked) < const Duration(seconds: 30)) return;
    _rodizioChecked = now;
    if (!_plateLoaded) {
      _plateLoaded = true;
      ProfileService.loadPlate().then((v) => _plate = v);
      return;
    }
    final d = plateDigit(_plate);
    if (d == null || !subjectToRodizio(_myBike.style) || !rodizioNow(d, now)) return;
    if (!insideCentroExpandido(p.latitude, p.longitude)) return;
    final key = '${now.year}-${now.month}-${now.day}-${now.hour < 12}';
    if (_rodizioSaid == key) return;
    _rodizioSaid = key;
    _voice.alert(tr('Atenção: rodízio. Placa final {0} não pode circular no centro expandido agora.', [d]));
    _showTrafficBanner(tr('🚫 Rodízio: placa final {0} no centro expandido agora', [d]));
  }

  // ---- Perfil do limite ao longo da rota (de 1 km atrás a 6 km à frente)
  RouteLimitProfile? _limitProfile;
  Object? _limitProfileRoute;
  List<double> _routeExits = const [];
  Object? _routeExitsNav;
  RouteWalker? _routeExitsWalker;
  RouteWalker? _noLimitsRoute;
  double _noLimitsAt = 0; // sem limite nenhum por aqui: não refaz a cada leitura

  /// Onde a rota sai da via (m pela rota), a partir das manobras.
  List<double> _exitsOn(RouteWalker w) {
    final nav = _nav;
    if (nav == null) return const [];
    if (!identical(_routeExitsNav, nav) || !identical(_routeExitsWalker, w)) {
      _routeExitsNav = nav;
      _routeExitsWalker = w;
      _routeExits = [
        for (final s in nav.steps)
          if (s.leavesRoad) w.project(s.lat, s.lng).along,
      ];
    }
    return _routeExits;
  }

  /// Perfil válido para [along]; refaz ao andar 2 km ou ao trocar a rota.
  RouteLimitProfile? _routeLimitProfile(RouteWalker w, double along) {
    final cur = _limitProfile;
    if (cur != null &&
        identical(_limitProfileRoute, w) &&
        (cur.start == 0 || along >= cur.start + 1000 - 1) &&
        along <= cur.start + 3000) {
      return cur;
    }
    // Sem nenhum limite nesta região: só tenta de novo 500 m adiante. Refazer
    // a cada leitura do GPS travava a tela nas rotas longas.
    if (identical(_noLimitsRoute, w) && (along - _noLimitsAt).abs() < 500) {
      return null;
    }
    final exits = _exitsOn(w);
    const step = 50.0;
    final start = max(0.0, along - 1000);
    final end = min(w.length, along + 6000);
    final raw = <RoadLimit?>[];
    for (var d = start; d <= end; d += step) {
      final q = w.at(d);
      raw.add(_speedSvc.lookup(q.lat, q.lng, q.bearing, max(_speedMs, 10.0),
          routeOffset: (a, b) => w.offsetNear(a, b, d), maxAngle: 30, withFix: false));
    }
    if (raw.every((r) => r == null)) {
      _noLimitsRoute = w; // sem dados aqui ainda
      _noLimitsAt = along;
      return null;
    }
    _noLimitsRoute = null;
    _limitProfile = RouteLimitProfile(start, step, raw, exits: exits);
    _limitProfileRoute = w;
    return _limitProfile;
  }

  // ---- Velocidade reduzida à frente ("Velocidade reduzida para 60 em 300 m")
  (int, int)? _reducedAhead; // (limite, metros) mostrado no velocímetro
  int? _reducedPendingKmh; // redução vista na leitura anterior
  final Set<String> _reducedAnnounced = {};

  /// Procura à frente (100 a 500 m) um limite pelo menos 10 km/h menor e
  /// avisa "Velocidade reduzida para 60 em 300 metros".
  void _checkReducedSpeedAhead(Position p, double? along) {
    final cur = _roadLimit;
    if (!AppSettings.instance.alerts.value.reducedSpeed ||
        cur == null ||
        cur.src == 'fix' || // correção em vigor: o mapa à frente não vale
        _speedMs < 8) {
      if (_reducedAhead != null) setState(() => _reducedAhead = null);
      return;
    }
    final w = _walker;
    (int, int)? found;
    // Precisa aparecer em DOIS pontos seguidos à frente (ex.: 300 e 400 m)
    // com o mesmo limite: um ponto solto de saída/marginal não conta.
    int? prevKmh;
    int? prevD;
    (double, double)? prevAt, foundAt;
    var prevToll = false, foundToll = false;
    for (final d in const [100, 200, 300, 400, 500, 600]) {
      double la, lo, brg;
      if (along != null && w != null) {
        final q = w.at(along + d);
        (la, lo, brg) = (q.lat, q.lng, q.bearing);
      } else {
        final q = _ahead(p.latitude, p.longitude, _bearing, d.toDouble());
        (la, lo, brg) = (q.latitude, q.longitude, _bearing);
      }
      // Na rota: o perfil (já sem as saídas curtas).
      final l = (along != null ? _limitProfile?.at(along + d) : null) ??
          _speedSvc.lookup(la, lo, brg, _speedMs,
              routeOffset: along != null && w != null
                  ? (a, b) => w.offsetNear(a, b, along + d)
                  : null);
      // Só placas e redução de pelo menos 10 km/h. Na saída que a rota pega,
      // vale também o estimado (quase nenhuma saída tem placa mapeada).
      final exit = along != null &&
          l != null &&
          isSideDrop(cur, l) &&
          (_limitProfile?.onExit(along + d) ?? false);
      final reduced = l != null && (!l.estimated || exit) && l.kmh <= cur.kmh - 10
          ? l.kmh
          : null;
      if (reduced != null && reduced == prevKmh) {
        found = (reduced, prevD!);
        foundAt = prevAt;
        foundToll = prevToll || l?.src == 'toll';
        break;
      }
      prevKmh = reduced;
      prevD = d;
      prevAt = (la, lo);
      prevToll = l?.src == 'toll';
    }
    // E em duas leituras seguidas do GPS (não fala por um instante).
    final confirmed = found != null && found.$1 == _reducedPendingKmh;
    _reducedPendingKmh = found?.$1;
    if (!confirmed) found = null;
    if (found != _reducedAhead) setState(() => _reducedAhead = found);
    if (found == null) return;
    // Fala uma vez por redução (mesmo limite num raio de ~1 km).
    final key =
        '${found.$1}_${(p.latitude * 100).round()}_${(p.longitude * 100).round()}';
    // Pedágio: faixa própria (tocar corrige a velocidade da praça) e voz.
    final f = found;
    if (foundToll && foundAt != null) {
      final plaza = _speedSvc.tollNear(foundAt.$1, foundAt.$2);
      if (plaza != null && _tollBannerShown.add(plaza.key)) {
        final (pla, plo) = plaza.pts.first;
        _reducedAnnounced.add(key);
        _announceRadar(
          kind: 'toll',
          emoji: '🛣️',
          text: tr('Pedágio à frente · reduza para {0} km/h', [f.$1]),
          speech: tr('Pedágio à frente. Velocidade {0} em {1} metros', [f.$1, f.$2]),
          passed: (q) => _passedPoint(q, pla, plo) ||
              distanceMeters(q.latitude, q.longitude, pla, plo) > 1500,
          at: (pla, plo),
          onTap: () => _editSpeed(
              title: tr('Pedágio'),
              kind: 't',
              key: SpeedFixService.tollKey(plaza),
              lat: pla,
              lng: plo,
              current: f.$1),
        );
        return;
      }
    }
    if (_reducedAnnounced.add(key) && f.$2 >= 200 && _speak('reducedSpeed')) {
      _voice.alert(tr('Atenção: velocidade reduzida para {0} em {1} metros', [f.$1, f.$2]));
    }
  }

  final Set<String> _tollBannerShown = {};

  /// Grava a correção do radar (e dos gêmeos dele). Administrador: vale na
  /// hora para todos, e o radar some/muda já neste aparelho (10/11: "sou
  /// adm, deve acatar sempre minhas correções").
  Future<void> _reportRadar(FixedRadar r, int kmh) async {
    try {
      final now = await SpeedFixService.instance.reportRadar(r, kmh, _radarsAround);
      if (now && kmh == 0 && _activeRadar?.id == r.id) {
        setState(() {
          _activeRadar = null;
          _radarBanner = null;
        });
      }
      _snack(switch ((now, kmh)) {
        (true, 0) => tr('Radar removido para todos.'),
        (true, _) => tr('Limite de {0} km/h aplicado para todos.', [kmh]),
        (false, 0) => tr('Obrigado! Quando outros pilotos confirmarem, o radar sai do mapa.'),
        (false, _) => tr('Obrigado! {0} km/h registrado.', [kmh]),
      });
    } catch (e) {
      debugPrint('Correção de velocidade recusada: $e');
      _snack(tr('Não foi possível salvar agora. Confira a internet.'));
    }
  }

  /// Radar: confirmar ou corrigir o limite (Gold/administração).
  void _editRadar(FixedRadar r, int? kmh) => _editSpeed(
      radar: r,
      title: switch (r.kind) {
        RadarKind.fixed => tr('Radar fixo'),
        RadarKind.section => tr('Radar de velocidade média'),
        RadarKind.redLight => tr('Radar de avanço de sinal'),
      },
      kind: 'r',
      key: SpeedFixService.radarKey(r),
      lat: r.lat,
      lng: r.lng,
      dir: r.direction,
      current: kmh);

  /// Segurar o velocímetro: confirmar ou corrigir o limite da via aqui.
  void _editRoadSpeed() {
    final p = _me;
    if (p == null) {
      _snack(tr('Aguardando o GPS.'));
      return;
    }
    final hd = _speedMs > 2 ? _bearing : -1.0;
    _editSpeed(
        title: tr('Limite da via aqui'),
        kind: 'v',
        key: SpeedFixService.roadKey(p.latitude, p.longitude, hd),
        lat: p.latitude,
        lng: p.longitude,
        dir: hd < 0 ? -1 : hd.round() % 360,
        current: _roadLimit?.kmh);
  }

  /// Folha "Confirmar / Corrigir velocidade". Só Gold ou administração; vale
  /// para todos com 1 administrador ou 2 usuários Gold (regra de 05/11).
  Future<void> _editSpeed({
    required String title,
    required String kind,
    required String key,
    required double lat,
    required double lng,
    int dir = -1,
    int? current,
    bool anyone = false, // pergunta "o radar existe?": qualquer piloto responde
    FixedRadar? radar, // radar: corrige ele e os gêmeos (_reportRadar)
  }) async {
    // Toque na faixa amarela do CARRO: as opções abrem na tela do carro.
    final fromCar = _editFromCar;
    _editFromCar = false;
    _carEditing = fromCar;
    try {
      await _editSpeedIn(
          fromCar: fromCar, title: title, kind: kind, key: key, lat: lat,
          lng: lng, dir: dir, current: current, anyone: anyone, radar: radar);
    } finally {
      _carEditing = false;
    }
  }

  /// Próxima edição de velocidade veio do carro (toque na faixa).
  bool _editFromCar = false;

  /// Edição em andamento pedida pelo carro: avisos também vão para o carro.
  bool _carEditing = false;

  /// Escolha feita na tela do carro (null = voltou sem escolher).
  Completer<int?>? _carPick;

  Future<void> _editSpeedIn({
    required bool fromCar,
    required String title,
    required String kind,
    required String key,
    required double lat,
    required double lng,
    int dir = -1,
    int? current,
    bool anyone = false,
    FixedRadar? radar,
    Duration carWait = const Duration(seconds: 60),
  }) async {
    if (!anyone && !await SpeedFixService.instance.canEdit()) {
      _snack(tr('Só usuários Gold ou administradores podem confirmar ou corrigir velocidades.'));
      return;
    }
    if (!mounted) return;
    final picked = fromCar
        ? await _pickOnCar(title, current, kind == 'r', wait: carWait)
        : await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(current != null
                ? tr('No app: {0} km/h', [current])
                : tr('Sem velocidade no app')),
            const SizedBox(height: 12),
            if (current != null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.check),
                  label: Text(tr('Confirmar {0} km/h', [current])),
                  onPressed: () => Navigator.pop(ctx, current),
                ),
              ),
            if (kind == 'r') ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.block),
                  label: Text(tr('Radar não existe')),
                  onPressed: () => Navigator.pop(ctx, 0),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(tr('Corrigir para:')),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              for (final v in const [20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120])
                ActionChip(
                  label: Text('$v'),
                  onPressed: () => Navigator.pop(ctx, v),
                ),
            ]),
            const SizedBox(height: 12),
            Text(
              tr('Vale para todos com 1 administrador ou 2 usuários Gold informando a mesma velocidade.'),
              textAlign: TextAlign.center,
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ]),
        ),
        ),
      ),
    );
    if (picked == null) return;
    if (radar != null) {
      await _reportRadar(radar, picked);
      return;
    }
    try {
      await SpeedFixService.instance.report(key,
          kind: kind, lat: lat, lng: lng, dir: dir, kmh: picked);
      _snack(picked == 0
          ? tr('Obrigado! Radar marcado como inexistente.')
          : tr('Obrigado! {0} km/h registrado.', [picked]));
    } catch (e) {
      debugPrint('Correção de velocidade recusada: $e');
      _snack(tr('Não foi possível salvar agora. Confira a internet.'));
    }
  }

  /// Abre as opções na tela do carro e espera a escolha (até 60 s).
  Future<int?> _pickOnCar(String title, int? current, bool radar,
      {Duration wait = const Duration(seconds: 60)}) async {
    _carPick?.complete(null);
    final c = _carPick = Completer<int?>();
    CarService.instance.speedEdit(title, current, radar);
    var timedOut = false;
    final v = await c.future.timeout(wait, onTimeout: () {
      timedOut = true;
      return null;
    });
    if (identical(_carPick, c)) _carPick = null;
    // Sem resposta: a lista não fica aberta cobrindo o mapa do carro.
    if (timedOut) CarService.instance.closeAsk();
    return v;
  }

  /// Folha de opções do alerta de velocidade (tolerância, máximo pessoal).
  void _showSpeedSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ValueListenableBuilder<SpeedAlertSettings>(
          valueListenable: _speedSvc.settings,
          builder: (_, s, __) {
            void save(SpeedAlertSettings n) => _speedSvc.save(n);
            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tr('Velocidade'),
                      style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                      tr('O velocímetro fica vermelho ao passar do limite da via (âmbar quando o limite é estimado).')),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Avisar por voz ao passar do limite')),
                    subtitle: Text(
                        tr('Só para limites de placa (não para os estimados)')),
                    value: s.roadAlert,
                    onChanged: (v) => save(SpeedAlertSettings(
                        roadAlert: v,
                        tolerance: s.tolerance,
                        personalMax: s.personalMax)),
                  ),
                  if (s.roadAlert) ...[
                    Text(tr('Avisar a partir de')),
                    Wrap(spacing: 8, children: [
                      for (final t in const [0, 5, 10])
                        ChoiceChip(
                          label: Text(t == 0 ? tr('Limite exato') : tr('+{0} km/h', [t])),
                          selected: s.tolerance == t,
                          onSelected: (_) => save(SpeedAlertSettings(
                              roadAlert: true,
                              tolerance: t,
                              personalMax: s.personalMax)),
                        ),
                    ]),
                  ],
                  const SizedBox(height: 16),
                  Text(tr('Alerta de velocidade máxima')),
                  Text(
                      tr('Avisa por voz quando você passar desta velocidade, em qualquer via.'),
                      style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    for (final v in const [0, 60, 80, 100, 110, 120, 140])
                      ChoiceChip(
                        label: Text(v == 0 ? tr('Desligado') : '$v km/h'),
                        selected: s.personalMax == v,
                        onSelected: (_) => save(SpeedAlertSettings(
                            roadAlert: s.roadAlert,
                            tolerance: s.tolerance,
                            personalMax: v)),
                      ),
                  ]),
                  const SizedBox(height: 16),
                  Text(
                    tr('Limites das vias: projeto Pardal (ODbL) – ANTT, DERs e © colaboradores do OpenStreetMap. Onde não há placa mapeada, o limite é estimado pelo tipo de via. Respeite sempre a sinalização.'),
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// Janela de SOS de um membro (ver no mapa, navegar, marcar resolvido).
  void _showAlertDialog(SosAlert a) {
    HapticFeedback.vibrate();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber, color: Colors.red, size: 48),
        title: Text(tr('SOS no comboio')),
        content: Text(tr('{0} pediu ajuda!{1}', [a.name, _dist(a.lat, a.lng)])),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _focus(a.lat, a.lng);
            },
            child: Text(tr('Ver no mapa')),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _goHelp(a.name, a.lat, a.lng);
            },
            child: Text(tr('Ir até lá')),
          ),
        ],
      ),
    );
  }

  /// Lista do grupo e das paradas.
  void _showGroup() {
    final sorted = [..._members]..sort((a, b) => a.name.compareTo(b.name));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            _sheetTitle(tr('Pilotos ({0})', [sorted.length])),
            if (_isLeader || _isCaptain)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Text(
                    _isLeader
                        ? tr('Toque no piloto para escolher o capitão e os ferrolhos.')
                        : tr('Você é o capitão: toque num piloto para passar a capitania.'),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            for (final m in sorted)
              ListTile(
                leading: CircleAvatar(
                  backgroundColor:
                      m.isStale ? Colors.grey : Color(m.bike.color),
                  backgroundImage: m.bike.photoUrl == null
                      ? null
                      : ResizeImage(NetworkImage(m.bike.photoUrl!), width: 96),
                  child: m.bike.photoUrl == null
                      ? Icon(m.bike.style.icon, color: Colors.white)
                      : null,
                ),
                title: Text(
                  [
                    m.uid == widget.uid ? tr('{0} (você)', [m.name]) : m.name,
                    if (_roleOf(m.uid) case final r?) r,
                    if (m.bike.displayName.isNotEmpty) m.bike.displayName,
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: _isLeader || (_isCaptain && m.uid != widget.uid)
                    ? IconButton(
                        icon: const Icon(Icons.manage_accounts),
                        tooltip: _isLeader ? tr('Capitão / ferrolho') : tr('Passar a capitania'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _editRoles(m);
                        },
                      )
                    : (_watchesGroup && _memberOffRoute(m)
                        ? const Icon(Icons.priority_high, color: Colors.amber)
                        : null),
                subtitle: Text(!m.hasLocation
                    ? tr('Sem localização ainda')
                    : m.isStale
                        ? tr('Sem sinal · última posição {0}', [_ago(m.updatedAt)])
                        : '${(m.speed * 3.6).round()} km/h${_dist(m.lat!, m.lng!)}'),
                onTap: _isLeader || (_isCaptain && m.uid != widget.uid)
                    ? () {
                        Navigator.pop(ctx);
                        _editRoles(m);
                      }
                    : m.hasLocation
                        ? () {
                            Navigator.pop(ctx);
                            _focus(m.lat!, m.lng!);
                          }
                        : null,
                onLongPress: () {
                  Navigator.pop(ctx);
                  _askRouteToMember(m);
                },
              ),
            _sheetTitle(tr('Paradas ({0})', [_stops.length])),
            if (_stops.isEmpty)
              ListTile(
                  title: Text(tr('Toque e segure no mapa para adicionar'))),
            for (var i = 0; i < _stops.length; i++)
              ListTile(
                leading: CircleAvatar(
                    backgroundColor: Colors.orange, child: Text('${i + 1}')),
                title: Text(_stops[i].name),
                subtitle: Text(_dist(_stops[i].lat, _stops[i].lng)
                    .replaceFirst(' · ', '')),
                onTap: () {
                  Navigator.pop(ctx);
                  _focus(_stops[i].lat, _stops[i].lng);
                },
              ),
          ]),
        ),
      ),
    );
  }

  /// Título das folhas de baixo.
  Widget _sheetTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium),
      );

  /// Copia o código da expedição para enviar ao grupo.
  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _code));
    _snack(tr('Código {0} copiado. Envie para o grupo!', [_code]));
  }

  /// Sair da expedição (ou, para o líder, encerrar para todos).
  /// Destino pedido no carro esperando "Sair do comboio?" (09/12).
  String? _carLeaveFor;

  /// Comboio pedido no carro esperando "Trocar de comboio?" (09/12).
  String? _carJoinNext;

  /// Sai do comboio pelo carro (sem diálogo no celular), fecha o mapa e,
  /// com a tela inicial na frente, faz [then] (rota nova ou outro comboio).
  Future<void> _leaveAndThen(void Function() then) async {
    await _voice.stop();
    await _leaveNow('leave');
    CarService.instance.clearNavigation();
    if (!mounted) return;
    Navigator.of(context).pop(true);
    Future.delayed(const Duration(milliseconds: 700), then);
  }

  Future<void> _leave() async {
    // O líder pode encerrar a expedição para todos (apaga do Firebase; cada
    // piloto fica com a viagem salva no próprio celular).
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isLeader ? tr('Sair ou encerrar?') : tr('Sair da expedição?')),
        content: Text(_isLeader
            ? tr('Sair: só você deixa o comboio.\n\nEncerrar para todos: a expedição acaba e é apagada do servidor. A viagem fica salva em "Minhas viagens" no celular de cada piloto.')
            : tr('Você deixará de compartilhar sua localização com o grupo. A viagem fica salva em "Minhas viagens".')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Ficar'))),
          if (_isLeader)
            TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                onPressed: () => Navigator.pop(ctx, 'end'),
                child: Text(tr('Encerrar para todos'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'leave'),
              child: Text(tr('Sair'))),
        ],
      ),
    );
    if (choice == null) return;
    await _leaveNow(choice);
    if (mounted) Navigator.pop(context, true);
  }

  /// Sai (ou encerra, [choice] = 'end') sem perguntar: grava a viagem,
  /// para de ouvir o grupo e tira o piloto da expedição.
  Future<void> _leaveNow(String choice) async {
    LiveTrip.stop();
    await _saveRecord();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _hazardSub?.cancel();
    if (choice == 'end') {
      try {
        await _svc.endExpedition(_code);
      } catch (e) {
        _snack(tr('Não foi possível encerrar: {0}', [e]));
      }
    } else {
      await _svc.leave(_code, widget.uid).catchError((_) {});
    }
    await NotificationService.unsubscribe(_code);
  }

  // ------------------------------------------------------------ histórico

  TrackRecorder? _recorder;
  String? _recordId;
  DateTime _recordStart = DateTime.now();
  Timer? _autosave;
  bool _hadExpedition = false;
  bool _endedByLeader = false;

  /// Começa a gravar a viagem para "Minhas viagens" (na expedição, a mesma
  /// viagem continua se reabrir no mesmo dia).
  void _startRecording() {
    if (widget.simulate) return;
    final now = DateTime.now();
    _recorder = TrackRecorder();
    _recordStart = now;
    if (_isExpedition) {
      // Mesma expedição no mesmo dia = a mesma viagem (continua a gravação).
      final day =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      _recordId = 'exp_${_code}_$day';
      HistoryService.instance.get(_recordId!).then((old) {
        if (old == null || !mounted) return;
        _recordStart = old.startedAt;
        _recorder?.seed(
          [
            for (final q in decodePolyline(old.trackPolyline))
              (q.latitude, q.longitude)
          ],
          old.distanceM,
          old.movingS,
          old.maxKmh,
        );
      });
    } else {
      _recordId = 'solo_${now.millisecondsSinceEpoch}';
    }
    // Salva a cada 2 min: se o celular desligar, a viagem não se perde.
    _autosave =
        Timer.periodic(const Duration(minutes: 2), (_) => _saveRecord());
  }

  /// Grava a viagem em "Minhas viagens" (só no celular, nada no Firebase).
  Future<void> _saveRecord() async {
    final rec = _recorder, id = _recordId;
    if (rec == null || id == null || rec.distanceM < 300) return;
    // Mantém os gastos já registrados na viagem (o salvamento automático
    // a cada 2 min não pode apagá-los).
    final old = await HistoryService.instance.get(id);
    await HistoryService.instance.save(TripRecord(
      expenses: old?.expenses ?? const [],
      riders: _isExpedition ? max(1, _members.length) : 1,
      id: id,
      expedition: _isExpedition,
      title: _isExpedition
          ? (_exp?.name ?? tr('Expedição {0}', [_code]))
          : (_trip?.title ?? tr('Só dirigir')),
      code: _isExpedition ? _code : null,
      startedAt: _recordStart,
      endedAt: DateTime.now(),
      distanceM: rec.distanceM,
      movingS: rec.movingS,
      maxKmh: rec.maxKmh,
      routePolyline: _exp?.plan.polyline ?? _trip?.plan.polyline ?? '',
      trackPolyline: rec.encoded(),
      stops: [
        for (final s in _stops)
          (name: s.name, lat: s.lat, lng: s.lng, type: s.type.name)
      ],
    ));
  }

  /// O líder encerrou a expedição (ela sumiu do servidor).
  Future<void> _onExpeditionEnded() async {
    if (_endedByLeader) return;
    _endedByLeader = true;
    await _saveRecord();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Expedição encerrada')),
        content: Text(tr('O líder encerrou a expedição. A sua viagem ficou salva em "Minhas viagens".')),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK')),
        ],
      ),
    );
    await NotificationService.unsubscribe(_code);
    if (mounted) Navigator.pop(context, true);
  }

  // ------------------------------------------------------------ helpers

  /// Mostra uma mensagem rápida no rodapé.
  void _snack(String msg) {
    // 01/12: todo aviso do celular também na tela do carro (antes só durante
    // a correção de velocidade): com o carro conectado o celular fica na tela
    // "UauGo está na tela do carro" e o aviso se perdia.
    if (_carEditing || CarService.instance.connected.value) CarService.instance.toast(msg);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// "há 5 min" a partir de uma data.
  String _ago(DateTime? t) {
    if (t == null) return 'agora';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'agora';
    if (d.inMinutes < 60) return tr('há {0} min', [d.inMinutes]);
    return tr('há {0} h', [d.inHours]);
  }

  /// Retorna " · 2,3 km" (distância até você) ou "" se sem GPS.
  /// Distância até o objeto da placa, para a tela do carro (" · 350 m").
  String _carDist((double, double)? at) {
    final me = _me;
    if (at == null || me == null) return '';
    final m = Geolocator.distanceBetween(me.latitude, me.longitude, at.$1, at.$2);
    final txt = m < 1000
        ? '${m.round()} m'
        : '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
    return ' · $txt';
  }

  String _dist(double lat, double lng) {
    if (_me == null) return '';
    final m = Geolocator.distanceBetween(
        _me!.latitude, _me!.longitude, lat, lng);
    final txt = m < 1000
        ? '${m.round()} m'
        : '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
    return tr(' · {0} de você', [txt]);
  }

  // O GPS atualiza a cada segundo. Para não reenviar todos os marcadores ao
  // mapa nativo toda vez, os que não mudaram são reaproveitados (mesmos
  // objetos) e só a minha moto é refeita.
  Set<Marker> _staticMarkers = {};
  int _staticSig = 0;

  /// Marcadores do mapa: os fixos (paradas, grupo, alertas, radares)
  /// reaproveitados e só a moto do piloto refeita a cada leitura (leve).
  // ---- "Você" deslizando entre as leituras do GPS (sem pulos)

  /// Posição desenhada do "Você" (vai de [_glideFrom] a [_glideTo] no mesmo
  /// tempo da câmera, 0,9 s), em vez de saltar a cada leitura.
  LatLng? _shownMe;
  LatLng? _glideFrom, _glideTo;
  DateTime _glideStart = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _glideTimer;
  // Um pouco MAIS que o intervalo do GPS (1 s): o deslize nunca termina
  // antes da leitura seguinte. Com 0,9 s o ícone parava 0,1 s a cada
  // segundo e andava "dando tranco, cavalgando" (05/11).
  static const _glideTime = Duration(milliseconds: 1100);

  /// Quanto o piloto já andou desde a leitura do GPS até o fim do deslize
  /// (idade da leitura + tempo do deslize, na velocidade atual). Sem isso o
  /// "Você" e a câmera ficavam ~1 s atrás do real (20–30 m na estrada).
  /// Até 40 m; parado ou devagar (< 3 m/s), zero.
  double _lead = 0;
  double _leadMeters(Position p) {
    final v = p.speed;
    if (!v.isFinite || v < 3) return 0;
    final age = DateTime.now().difference(p.timestamp).inMilliseconds / 1000;
    final secs = age.clamp(0.0, 1.5) + _glideTime.inMilliseconds / 1000;
    return (v * secs).clamp(0.0, 40.0).toDouble();
  }

  /// Passa a leitura ao road snapping. Só navegando (ou simulando) e
  /// dentro da rota a geometria da rota entra; fora dela, ou sem navegação,
  /// a exibição é a leitura do GPS filtrada (sem pulos nem deriva parado).
  void _feedSnapper(Position p) {
    _snapper.route =
        (_navigating || _sim != null) && !_offRoute ? _walker : null;
    final d = _snapper.update(
        GpsFix(
          lat: p.latitude,
          lng: p.longitude,
          accuracy: p.accuracy,
          speed: p.speed,
          heading: p.heading,
          headingAccuracy: p.headingAccuracy,
          time: DateTime.now(),
        ),
        exact: _sim != null);
    _logShownSource(d);
    // Diagnóstico A × B (só UauGo2/depuração, logcat local): leitura bruta,
    // precisão, distância da leitura até a rota e onde o ícone foi
    // desenhado. Leitura longe da rota = problema A (GPS); leitura em cima
    // da rota e ícone fora da linha na tela = problema B (renderização).
    if (kDebugMode) {
      final pr = _walker?.project(p.latitude, p.longitude);
      debugPrint('UauGoDiag raw=${p.latitude.toStringAsFixed(6)},'
          '${p.longitude.toStringAsFixed(6)} acc=${p.accuracy.toStringAsFixed(1)}'
          ' v=${p.speed.toStringAsFixed(1)} hdg=${p.heading.toStringAsFixed(0)}'
          ' rawOffRoute=${pr == null || !pr.offset.isFinite ? '-' : pr.offset.toStringAsFixed(1)}'
          ' shown=${d.lat.toStringAsFixed(6)},${d.lng.toStringAsFixed(6)}'
          ' src=${d.source.name} along=${d.along?.toStringAsFixed(0) ?? '-'}');
    }
    _drTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _onDrTick());
  }

  /// Sem leitura do GPS há 2,5 s (túnel, sinal perdido): o ícone e a câmera
  /// seguem pela última velocidade, na rota, por até 60 s.
  void _onDrTick() {
    if (kDebugMode) _logScreenAlignment();
    final me = _me;
    if (!mounted || _inBackground || _sim != null || me == null) return;
    final d = _snapper.tick(DateTime.now());
    if (d == null) return;
    _logShownSource(d);
    _glideMeTo(_shownPoint(me));
    _updateCamera(me);
  }

  /// Diagnóstico B (só depuração): onde o mapa põe, NA TELA, o ícone e o
  /// começo da linha da rota que deveria encostar nele. Se as coordenadas
  /// de tela diferem com as coordenadas geográficas iguais, é desenho.
  int _alignLogN = 0;
  Future<void> _logScreenAlignment() async {
    if (++_alignLogN % 3 != 0) return;
    final map = _map, shown = _shownMe;
    if (map == null || shown == null || _inBackground) return;
    final head = _routeHead;
    try {
      // As duas juntas (a câmera anda a cada 50 ms).
      final got = await Future.wait([
        map.getScreenCoordinate(shown),
        if (head.isNotEmpty) map.getScreenCoordinate(head.first),
      ]);
      final ps = got.first, hs = got.length > 1 ? got[1] : null;
      final gap = head.isEmpty
          ? '-'
          : distanceMeters(shown.latitude, shown.longitude,
                  head.first.latitude, head.first.longitude)
              .toStringAsFixed(1);
      final cam = _camShown;
      final vis = _visibleRoute;
      final trim = vis.isEmpty
          ? '-'
          : distanceMeters(shown.latitude, shown.longitude,
                  vis.first.latitude, vis.first.longitude)
              .toStringAsFixed(0);
      final wDbg = _walker, saDbg = _shownAlong;
      final iconAlong = wDbg?.project(shown.latitude, shown.longitude).along;
      final firstAlong = vis.isEmpty || wDbg == null
          ? null
          : wDbg.project(vis.first.latitude, vis.first.longitude).along;
      debugPrint('UauGoTrim sa=${saDbg?.toStringAsFixed(0)} icone=${iconAlong?.toStringAsFixed(0)} '
          'inicioLinha=${firstAlong?.toStringAsFixed(0)} pontos=${vis.length} rotaTotal=${_route.length}');
      debugPrint('UauGoScreen trim=${_shownAlong == null ? 'off' : 'on'} '
          'icone->inicioDaRotaLonga=${trim}m icon=${ps.x},${ps.y} headStart='
          '${hs == null ? '-' : '${hs.x},${hs.y}'} gapGeo=${gap}m '
          'zoom=${cam?.zoom.toStringAsFixed(1)} tilt=${cam?.tilt.toStringAsFixed(0)} '
          'brg=${cam?.bearing.toStringAsFixed(0)} '
          'dpr=${MediaQuery.of(context).devicePixelRatio}');
    } catch (_) {}
  }

  /// Registro da origem da posição desenhada (só no UauGo2/depuração).
  void _logShownSource(DisplayPosition d) {
    if (!kDebugMode || d.source == _lastShownSource) return;
    _lastShownSource = d.source;
    debugPrint('UauGoPos: exibindo por ${d.source.name}'
        ' (GPS ±${_snapper.raw?.accuracy.round()} m)');
  }

  /// Onde desenhar o "Você": a posição de exibição do road snapping
  /// (RoadSnapper), já adiantada pelo tempo do deslize. Sobre a rota, anda
  /// pela própria linha da rota; fora dela, na direção do veículo.
  LatLng _shownPoint(Position p) {
    final d = _snapper.display;
    if (d == null) return _ahead(p.latitude, p.longitude, _bearing, _lead);
    final w = _walker, along = d.along;
    if (along != null && w != null && identical(_snapper.route, w)) {
      final q = w.at(along + _lead);
      return LatLng(q.lat, q.lng);
    }
    return _ahead(d.lat, d.lng, d.bearing, _lead);
  }

  void _glideMeTo(LatLng to) {
    final from = _shownMe;
    // 1ª posição ou salto grande (ex.: GPS voltou): vai direto. Simulação
    // acelerada anda centenas de metros por segundo: ali só um salto de
    // verdade (> 3 km, arrastar a linha do tempo) vai direto.
    if (from == null ||
        distanceMeters(from.latitude, from.longitude, to.latitude, to.longitude) >
            _jumpMeters) {
      // Para o deslize E libera o relógio (antes ficava cancelado mas não
      // nulo: nunca mais religava e o ícone/câmera travavam, vídeo de 05/11).
      _glideTimer?.cancel();
      _glideTimer = null;
      _glideFrom = _glideTo = null;
      _shownMe = to;
      return;
    }
    _glideFrom = from;
    _glideTo = to;
    _ensureGlideTimer();
  }

  /// ~20 quadros por segundo: ícone e câmera andam juntos, sem pesar.
  void _ensureGlideTimer() {
    _glideStart = DateTime.now();
    _glideTimer ??= Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted || _inBackground) return;
      final t = (DateTime.now().difference(_glideStart).inMilliseconds /
              _glideTime.inMilliseconds)
          .clamp(0.0, 1.0);
      final a = _glideFrom, b = _glideTo;
      if (a != null && b != null) {
        setState(() => _shownMe = LatLng(
            a.latitude + (b.latitude - a.latitude) * t,
            a.longitude + (b.longitude - a.longitude) * t));
      }
      final ca = _camFrom, cb = _camTo, map = _map;
      if (ca != null && cb != null && map != null && (_follow)) {
        final c = _lerpCam(ca, cb, t);
        _camShown = c;
        map.moveCamera(CameraUpdate.newCameraPosition(c));
      }
      if (t >= 1) {
        _glideTimer?.cancel();
        _glideTimer = null;
      }
    });
  }

  // ---- "Você" fixo na tela (vista solo seguindo o veículo)

  Uint8List? _mePng;
  String _mePngKey = '';

  /// Altura da área do mapa (medida no build).
  double _mapH = 0;

  /// Largura da área do mapa (medida no build; deitado com os próximos
  /// passos abertos é só 60% da tela).
  double _mapW = 0;

  /// Margem lateral das faixas do topo, deitado: entre as colunas de botões.
  /// Com o mapa estreito (próximos passos abertos) sobrava quase nada e o
  /// "Radar fixo" saía uma letra por linha (iPhone, 25/11): aí a faixa fica
  /// com pelo menos 320 de largura, no meio.
  double _bannerSide(double side) {
    final w = _mapW;
    if (w <= 0 || w - 276 >= 320) return side;
    return max(8, (w - 320) / 2);
  }

  /// Desenho do "Você" (o mesmo do marcador), gerado uma vez por veículo.
  /// Com o norte para cima o mapa não gira: o desenho usa a vista do
  /// veículo no sentido em que ele anda (8 vistas). Antes era sempre a vista
  /// de trás, e indo para o sul a moto parecia andar de ré (iPhone, 04/12).
  void _ensureMePng() {
    final north = AppSettings.instance.northUp.value && _view == _MapView.solo;
    final dir = !north || _myBike.photoUrl != null
        ? 0
        : screenDir(_snapper.display?.bearing ?? _bearing, _mapBearing.value);
    final key = '${widget.userName}|${_myBike.cacheKey}|$dir';
    if (key == _mePngKey) return;
    _mePngKey = key;
    final cached = _mePngCache[key];
    if (cached != null) {
      _mePng = cached;
      return;
    }
    bikeMarkerPng(name: widget.userName, bike: _myBike, isMe: true, dir: dir).then((b) {
      _mePngCache[key] = b;
      if (mounted && key == _mePngKey) setState(() => _mePng = b);
    }).catchError((_) {});
  }
  final Map<String, Uint8List> _mePngCache = {};

  /// Vista solo seguindo o veículo: o app desenha o "Você".
  bool get _meDrawnByApp =>
      _follow && _view == _MapView.solo && _mePng != null && _me != null;

  /// Margem de cima do mapa na vista solo: o ponto seguido pela câmera
  /// (o veículo) fica a ~60% da altura do mapa, vendo à frente e acima da
  /// barra de baixo (na simulação a barra é mais alta: 56%; com 68% o
  /// ícone ficava atrás dela — teste no Galaxy, 16/11).
  double _soloPadTop(double h, double bottom) {
    if (_view != _MapView.solo || h <= 0) return 0;
    final f = _sim != null ? 0.56 : 0.60;
    // centro da área com margem = padTop + (h - padTop - bottom) / 2 = f*h
    return max(0.0, 2 * f * h - h + bottom);
  }

  Set<Marker> _buildMarkers() {
    final sig = Object.hashAll([
      identityHashCode(_stops),
      identityHashCode(_members),
      _memberTick,
      identityHashCode(_alerts),
      identityHashCode(_hazards),
      identityHashCode(_radarMarkers),
      identityHashCode(_policeMarkers),
      identityHashCode(_signalMarkers),
      identityHashCode(_chargers),
      _detail,
      _chargerIcon != null,
      _policeIcon != null,
      _bikeIcons.length,
      _hazardIcons.length,
      _radarIcons.length,
      // Refaz a cada 30 s para atualizar o "há X min" dos colegas.
      DateTime.now().millisecondsSinceEpoch ~/ 30000,
    ]);
    if (sig != _staticSig) {
      _staticSig = sig;
      _staticMarkers = _buildStaticMarkers();
    }
    final me = _me;
    if (me == null) return _staticMarkers;
    _ensureMePng();
    // Vista solo seguindo: o "Você" é desenhado pelo app, fixo no ponto
    // que a câmera segue (não sai de sincronia com o mapa).
    if (_meDrawnByApp) return _staticMarkers;
    final icon = _bikeIcon(widget.userName, _myBike, isMe: true);
    return {
      ..._staticMarkers,
      Marker(
        markerId: const MarkerId('me'),
        position: _shownMe ?? LatLng(me.latitude, me.longitude),
        zIndex: 3,
        anchor: icon != null ? bikeMarkerAnchor : const Offset(0.5, 1),
        icon: icon ??
            BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
        infoWindow: InfoWindow(title: tr('Você')),
      ),
    };
  }

  Set<Polyline> _prfPolylines = {};
  Object? _prfFor;
  bool _prfOn = true;

  /// Linhas do mapa: trechos da PRF (roxo tracejado) e a rota (azul).
  Set<Polyline> _buildPolylines() {
    final prfOn = AppSettings.instance.alerts.value.mobileStretches;
    if (!identical(_prfFor, _stretchesAround) || prfOn != _prfOn) {
      _prfFor = _stretchesAround;
      _prfOn = prfOn;
      _prfPolylines = {
        // Trechos onde a PRF pode fiscalizar com radar portátil.
        for (final s in AppSettings.instance.alerts.value.mobileStretches
            ? _stretchesAround
            : const <PrfStretch>[])
          Polyline(
            polylineId: PolylineId('prf_${s.id}'),
            points: [for (final (la, lo) in s.points) LatLng(la, lo)],
            width: 8,
            // Vermelho transparente (todo radar é vermelho); tracejado, não
            // confunde com a rota.
            color: Colors.red.withAlpha(110),
            patterns: [PatternItem.dash(24), PatternItem.gap(10)],
            consumeTapEvents: true,
            onTap: () => _snack(
                s.isPrf
                    ? tr('🚔 Trecho com possível radar portátil da PRF: BR-{0}, km {1} a {2}', [s.br, s.kmFrom.round(), s.kmTo.round()])
                    : tr('🚔 Trecho com possível radar portátil ({0}): {1}, km {2} a {3}', [s.org, s.roadLabel, s.kmFrom.round(), s.kmTo.round()])),
          ),
      };
    }
    return {
      ..._prfPolylines,
      if (_route.length >= 2) ..._routePolylines(),
      if (_route.length >= 2) ..._trafficPolylines(),
    };
  }

  List<Polyline>? _routeLines;

  /// Onde o ícone do veículo está, em metros pela rota, ou null fora da
  /// navegação. O ícone anda adiantado e deslizando entre as leituras do GPS;
  /// a rota some junto com ele (14/11: a rota sumia atrasada, atrás do ícone).
  double? get _shownAlong {
    final w = _walker;
    if ((!_navigating && _sim == null) || w == null || _offRoute) return null;
    // Com o veículo encaixado na rota (road snapping), a rota some junto com
    // ele mesmo que a leitura do GPS esteja longe da linha (antes dependia
    // só da leitura: GPS a mais de 60 m e a rota parava de sumir).
    final d = _snapper.display;
    final snappedAlong =
        d != null && identical(_snapper.route, w) ? d.along : null;
    final pr = _proj;
    if (snappedAlong == null && (pr == null || pr.offset > 60)) return null;
    final base = snappedAlong ?? pr!.along;
    final me = _shownMe;
    if (me == null) return base;
    if (identical(me, _shownAlongFor)) return _shownAlongValue;
    final q = w.project(me.latitude, me.longitude, around: base + _lead);
    _shownAlongFor = me;
    return _shownAlongValue = q.offset <= 30 ? q.along : base;
  }

  LatLng? _shownAlongFor;
  double? _shownAlongValue;

  /// Rota que falta: navegando na rota, o trecho já percorrido some (como
  /// no Waze/Google). A rota longa é refeita a cada 20 m; do ícone até ela
  /// vai um trecho curto ([_routeHead]), refeito a cada quadro do deslize.
  List<LatLng> get _visibleRoute {
    final w = _walker, sa = _shownAlong;
    if (w == null || sa == null) return _route;
    final step = (sa / 20).floor();
    final cached = _trimmedRoute;
    if (cached != null && step == _trimStep && identical(_trimBase, _route)) {
      return cached;
    }
    _trimStep = step;
    _trimBase = _route;
    return _trimmedRoute = [
      for (final (la, lo) in w.pointsAfter((step + 1) * 20.0)) LatLng(la, lo)
    ];
  }

  List<LatLng>? _trimmedRoute;
  List<LatLng>? _trimBase;
  int _trimStep = -1;

  /// Do ícone do veículo até o começo da rota longa (no máximo 20 m).
  List<LatLng> get _routeHead {
    final w = _walker, sa = _shownAlong;
    if (w == null || sa == null) return const [];
    final end = ((sa / 20).floor() + 1) * 20.0;
    return [for (final (la, lo) in w.pointsBetween(sa, end)) LatLng(la, lo)];
  }

  List<TrafficRun> _trafficRuns = const [];
  List<Polyline> _trafficLines = const [];
  Object? _trafficLinesFor;
  int _trafficLinesStep = -1;
  DateTime _trafficAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _trafficBusy = false;

  static const _trafficColors = [Color(0xFF2EA043), Color(0xFFF9A825), Color(0xFFD32F2F)];

  /// Trechos que faltam da rota, com a posição atual já descontada.
  List<(int, List<(double, double)>)> _trafficAhead() {
    final w = _walker;
    if (w == null) return const [];
    final along = _proj?.along ?? 0;
    return [
      // Livre fica na rota azul: só lento e parado ganham cor.
      for (final r in _trafficRuns)
        if (r.level > 0 && r.to > along)
          (r.level, w.pointsBetween(max(r.from, along), r.to)),
    ];
  }

  /// Amarelo e vermelho só em cima da rota (refeito a cada ~100 m).
  List<Polyline> _trafficPolylines() {
    if (_trafficRuns.isEmpty) return const [];
    final step = ((_proj?.along ?? 0) / 100).floor();
    if (identical(_trafficLinesFor, _trafficRuns) && step == _trafficLinesStep) {
      return _trafficLines;
    }
    _trafficLinesFor = _trafficRuns;
    _trafficLinesStep = step;
    var i = 0;
    return _trafficLines = [
      for (final (level, pts) in _trafficAhead())
        Polyline(
          polylineId: PolylineId('traffic_${i++}'),
          points: [for (final (la, lo) in pts) LatLng(la, lo)],
          width: 6,
          color: _trafficColors[level],
          zIndex: 3,
        ),
    ];
  }

  void _setTrafficRuns(List<TrafficRun> runs) {
    if (!mounted) return;
    setState(() => _trafficRuns = runs);
    CarService.instance.traffic(_trafficAhead());
  }

  /// Consulta o trânsito dos próximos 100 km da rota (a cada 5 min, ou ao
  /// trocar de rota). Sem resposta, a rota fica azul.
  Future<void> _refreshRouteTraffic() async {
    final w = _walker, p = _me;
    if (!AppSettings.instance.showTraffic.value || _saving || _sim != null ||
        !_navigating || !_online3d || _trafficBusy || w == null || p == null) {
      return;
    }
    if (DateTime.now().difference(_trafficAt) < const Duration(seconds: 60)) return;
    _trafficAt = DateTime.now();
    _trafficBusy = true;
    final from = _proj?.along ?? 0;
    final to = min(w.length, from + 100000);
    final pts = <LatLng>[
      LatLng(p.latitude, p.longitude),
      for (var i = 1; i <= 9; i++)
        if (w.at(from + (to - from) * i / 10) case final q) LatLng(q.lat, q.lng),
      if (w.at(to) case final q) LatLng(q.lat, q.lng),
    ];
    final got = await DirectionsService.routeTraffic(pts);
    _trafficBusy = false;
    if (!mounted || !identical(w, _walker)) return;
    if (got == null) return;
    _setTrafficRuns(trafficOnRoute(w, got.$1, got.$2, start: from));
    if (RouteEngineService.enabled) _onRouteDelay(to - from, got.$3, got.$4);
  }

  /// Só depuração (UauGo2): compara a linha azul com o traçado de alta
  /// qualidade do Google (Routes API) nos primeiros 3 km: quanto a linha
  /// se afasta da rua (16/11, Av. Leão XIII). Log "UauGoGeo".
  Future<void> _diagRouteGeometry() async {
    final w = _walker;
    if (w == null) return;
    final end = min(3000.0, w.length);
    final pts = [
      for (final f in [0.0, 0.33, 0.66, 1.0]) w.at(end * f),
    ];
    final got = await DirectionsService.routeTraffic(
        [for (final q in pts) LatLng(q.lat, q.lng)]);
    if (got == null || !identical(w, _walker)) {
      debugPrint('UauGoGeo sem resposta do Google');
      return;
    }
    final hq = got.$1;
    final mine = w.pointsBetween(0, end);
    var worst = 0.0;
    (double, double)? at;
    for (final q in hq) {
      final pr = w.project(q.$1, q.$2);
      if (pr.along > end) continue;
      if (pr.offset > worst) {
        worst = pr.offset;
        at = q;
      }
    }
    debugPrint('UauGoGeo linha=${mine.length} pontos, google HQ=${hq.length} pontos, '
        'maior afastamento ${worst.toStringAsFixed(1)} m em ${at?.$1.toStringAsFixed(6)},${at?.$2.toStringAsFixed(6)}');
  }

  /// Tempo de uso (prêmios no futuro): tempo e km rodando com o mapa
  /// aberto, só com GPS de verdade (simulação não conta).
  Position? _usageLast;
  void _countDrive(Position p) {
    if (_sim != null || widget.simulate) return;
    final last = _usageLast;
    _usageLast = p;
    if (last == null || p.accuracy > 50) return;
    final s = p.timestamp.difference(last.timestamp).inMilliseconds / 1000;
    final m = distanceMeters(last.latitude, last.longitude, p.latitude, p.longitude);
    // Andando de verdade: mais de 2 m/s e menos de 70 m/s (252 km/h).
    if (s <= 0 || s > 60 || m / s < 2 || m / s > 70) return;
    UsageService.instance.addDrive(s, m);
  }

  /// Rota azul com borda escura (a longa só é refeita quando muda; o trecho
  /// curto do ícone até ela acompanha o deslize do ícone).
  List<Polyline> _routePolylines() {
    final head = _routeHead;
    // Sem internet o mapa do Google pode ficar sem as ruas (fundo branco).
    // Desenhamos a ESTRADA da rota embaixo da linha azul (a rota inteira,
    // inclusive o trecho já passado): a moto segue "na estrada" mesmo sem o
    // desenho do Google. É um desenho nosso, como a linha azul (16/11).
    // Com o estado baixado o mapa tem as ruas: não precisa.
    final road = !_has3d && _route.length >= 2;
    return [
      if (road) ...[
        Polyline(
          polylineId: const PolylineId('offline_road_edge'),
          points: _route,
          width: 26,
          color: const Color(0xFF4A505A),
          zIndex: 0,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        ),
        Polyline(
          polylineId: const PolylineId('offline_road'),
          points: _route,
          width: 21,
          color: const Color(0xFF7D8590),
          zIndex: 0,
          jointType: JointType.round,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
        ),
      ],
      ..._routeBody(),
      if (head.length >= 2) ...[
        Polyline(
          polylineId: const PolylineId('route_head_border'),
          points: head,
          width: 9,
          color: _routeEdge,
          zIndex: 1,
        ),
        Polyline(
          polylineId: const PolylineId('route_head'),
          points: head,
          width: 6,
          color: _routeFill,
          zIndex: 2,
        ),
      ],
    ];
  }

  /// Cor da rota: azul de dia, ciano neon no mapa noturno.
  Color get _routeFill => _darkMap ? MapScreen.routeNeon : MapScreen.routeBlue;
  Color get _routeEdge => _darkMap ? MapScreen.routeNeonBorder : MapScreen.routeBorder;

  List<Polyline> _routeBody() {
    final l = _routeLines;
    final pts = _visibleRoute;
    final fill = _routeFill;
    if (l != null && identical(l.first.points, pts) && l.last.color == fill) return l;
    return _routeLines = [
      Polyline(
        polylineId: const PolylineId('route_border'),
        points: pts,
        width: 9,
        color: _routeEdge,
        zIndex: 1,
      ),
      Polyline(
        polylineId: const PolylineId('route'),
        points: pts,
        width: 6,
        color: fill,
        zIndex: 2,
      ),
    ];
  }

  /// 09/12 (Ricardo: afastando o mapa no celular, radares e semáforos
  /// cobriam a rota). Quanto mais longe, menos detalhe: 3 = tudo; 2 = sem
  /// semáforos; 1 = sem radares/polícia; 0 = sem alertas da comunidade.
  /// Paradas, grupo e SOS aparecem sempre.
  int _detail = 3;

  static int _detailFor(double zoom) =>
      zoom >= 14 ? 3 : zoom >= 12 ? 2 : zoom >= 11 ? 1 : 0;

  /// Marcadores que mudam pouco: paradas, grupo, SOS, alertas e radares.
  Set<Marker> _buildStaticMarkers() {
    final markers = <Marker>{};
    for (var i = 0; i < _stops.length; i++) {
      final s = _stops[i];
      markers.add(Marker(
        markerId: MarkerId('stop_${s.id}'),
        position: LatLng(s.lat, s.lng),
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
        infoWindow: InfoWindow(
          title: '${i + 1}. ${s.type.emoji} ${s.name}',
          snippet: tr('Toque para opções'),
          onTap: () => _stopOptions(s),
        ),
        // Um toque já abre as opções (turismo, hospedagem, navegar), 08/11.
        onTap: () => _stopOptions(s),
      ));
    }
    for (final m in _members) {
      if (!m.hasLocation || m.uid == widget.uid) continue;
      if (_groupGrid && _watchesGroup) continue; // visão em grade
      final icon = _bikeIcon(m.name, m.bike, heading: m.heading);
      markers.add(Marker(
        markerId: MarkerId('member_${m.uid}'),
        position: _memberPos(m),
        alpha: m.isStale ? 0.5 : 1,
        zIndex: 2,
        anchor: icon != null ? bikeMarkerAnchor : const Offset(0.5, 1),
        icon: icon ??
            BitmapDescriptor.defaultMarkerWithHue(m.isStale
                ? BitmapDescriptor.hueViolet
                : BitmapDescriptor.hueAzure),
        infoWindow: InfoWindow(
          title: m.bike.displayName.isEmpty
              ? m.name
              : '${m.name} · ${m.bike.displayName}',
          snippet: m.isStale
              ? tr('Sem sinal · {0}', [_ago(m.updatedAt)])
              : tr('{0} km/h · {1}', [(m.speed * 3.6).round(), _ago(m.updatedAt)]),
        ),
      ));
    }
    for (final a in _alerts) {
      markers.add(Marker(
        markerId: MarkerId('sos_${a.id}'),
        position: LatLng(a.lat, a.lng),
        zIndex: 10,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
        infoWindow: InfoWindow(
          title: tr('🚨 SOS: {0}', [a.name]),
          snippet: tr('Toque para traçar rota'),
          onTap: () => _navigate(a.lat, a.lng),
        ),
      ));
    }
    if (_policeIcon case final icon? when _detail >= 2) {
      for (final q in _policeMarkers) {
        markers.add(Marker(
          markerId: MarkerId('police_${q.id}'),
          position: LatLng(q.lat, q.lng),
          anchor: const Offset(0.5, 0.5),
          zIndex: 4,
          icon: icon,
          infoWindow: InfoWindow(title: tr('Posto policial')),
        ));
      }
    }
    // Eletropostos ao longo da rota (veículo elétrico ou plug-in, 12/11).
    if (_chargerIcon case final icon?) {
      for (final c in _chargers) {
        markers.add(Marker(
          markerId: MarkerId('charger_${c.lat}_${c.lng}'),
          position: LatLng(c.lat, c.lng),
          anchor: const Offset(0.5, 0.5),
          zIndex: 3,
          icon: icon,
          infoWindow: InfoWindow(
            title: '⚡ ${c.name}',
            snippet: tr('Toque para incluir como parada'),
            onTap: () => _insertSoloStop(c.name, c.lat, c.lng, StopType.fuel),
          ),
        ));
      }
    }
    if (_signalIcon case final icon? when _detail >= 3) {
      for (final (la, lo) in _signalMarkers) {
        markers.add(Marker(
          markerId: MarkerId('signal_${la}_$lo'),
          position: LatLng(la, lo),
          anchor: const Offset(0.5, 0.5),
          zIndex: 3,
          icon: icon,
          infoWindow: InfoWindow(title: tr('Semáforo')),
        ));
      }
    }
    for (final r in _detail >= 2 ? _radarMarkers : const <Never>[]) {
      final icon = _radarIcons[r.kind];
      if (icon == null) break;
      markers.add(Marker(
        markerId: MarkerId('radar_${r.id}'),
        position: LatLng(r.lat, r.lng),
        anchor: const Offset(0.5, 0.5),
        zIndex: 4,
        icon: icon,
        infoWindow: InfoWindow(
          title: switch (r.kind) {
            RadarKind.fixed => tr('Radar fixo'),
            RadarKind.section => tr('Radar de velocidade média'),
            RadarKind.redLight => tr('Radar de avanço de sinal'),
          },
          snippet: r.limit > 0 ? tr('Limite {0} km/h', [r.limit]) : null,
          onTap: () => _editRadar(r, r.limit > 0 ? r.limit : null),
        ),
      ));
    }
    for (final h in _detail >= 1 ? _activeHazards : const <Never>[]) {
      markers.add(Marker(
        markerId: MarkerId('hazard_${h.id}'),
        position: LatLng(h.lat, h.lng),
        anchor: const Offset(0.5, 0.5),
        zIndex: 5,
        icon: _hazardIcons[h.type] ??
            BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueYellow),
        onTap: () => setState(() {
          _shownHazard = h;
          _shownManually = true;
        }),
      ));
    }
    return markers;
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureLeftCol());
    // v2: o painel do 3D se encaixa no espaço livre entre os botões.
    if (_hud3d) WidgetsBinding.instance.addPostFrameCallback((_) => _layoutHud3d());
    const white = TextStyle(color: Colors.white);
    // Celular deitado: faixas só na metade esquerda e colunas de botões que
    // se ajustam à altura menor. Em pé, nada muda.
    final screen = MediaQuery.of(context).size;
    final landscape = screen.width > screen.height;
    // Navegando: o "voltar" pergunta antes de encerrar a rota.
    return PopScope(
      canPop: !_confirmExit,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askExitNavigation();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: _turnInfo() != null ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      child: Scaffold(
      // O mapa não muda de tamanho com o teclado: um redimensionamento durante
      // o fechamento da tela derrubava o app (defeito do Flutter com o mapa).
      resizeToAvoidBottomInset: false,
      // 05/12 (desenho de referência do Ricardo): navegando, SEM barra de
      // cima. A manobra é um cartão verde flutuante em cima à esquerda
      // (_turnRow) e a chegada o cartão branco embaixo (_arrivalCard), como
      // no Android Auto e no CarPlay. Parado/sem manobra: a barra de sempre.
      appBar: _turnInfo() != null ? null : AppBar(
        // 23/11 (padronização): navegando, a barra de cima mostra só a
        // próxima manobra (seta, distância e rua), igual no mapa e no 3D, em
        // pé e deitado. A chegada e os dados ficam no cartão branco no topo
        // do mapa (_arrivalCard). Sem rota: nome da viagem e o resumo.
        // Configurações e Sair ficam SEMPRE à direita, em todos os modos.
        // Navegando, a altura acompanha o tamanho da letra do celular
        // (05/12: com letra grande, em pé, a manobra saía cortada).
        toolbarHeight: landscape || _justDriving ? 52 : 90,
        titleSpacing: 12,
        // 04/12 (pedido do Ricardo, foto de referência): navegando, barra
        // VERDE com letra branca (a próxima manobra), em pé e deitado, igual
        // ao Android Auto e ao CarPlay. A chegada fica no cartão branco.
        // Toque no título: resumo da viagem (tempo, km, custo).
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _showTripSummary,
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                _isExpedition
                    ? (_exp?.name ?? tr('Expedição'))
                    : widget.simulate
                        ? tr('Simulação: {0}', [_trip?.title ?? ''])
                        : (_trip?.title ?? tr('Navegação')),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: landscape ? 16 : 19, fontWeight: FontWeight.bold)),
            if (!_justDriving) ...[
              if (!landscape) const SizedBox(height: 2),
              // cada linha encolhe para caber inteira (não corta com "...")
              for (final line in (_isExpedition ? _expeditionSubtitle() : _etaText())
                  .replaceAll('\n', landscape ? ' · ' : '\n')
                  .split('\n'))
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(line,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: landscape ? 16 : 18,
                          fontWeight: FontWeight.w700,
                          height: 1.2)),
                ),
            ],
          ],
        ),
        ),
        actions: [
          // Configurações: o mesmo botão em todos os modos (23/11).
          IconButton(
            tooltip: tr('Configurações'),
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
          ),
          // Expedição: roteiro, veículo, código e sair do grupo no menu.
          if (_isExpedition) _expeditionMenu(),
          // Sair: sempre visível (navegando encerra a navegação; senão sai do
          // mapa, perguntando antes quando é preciso).
          _exitNavButton(),
        ],
      ),
      // 23/11: deitado, com rota, o mapa (ou o 3D) fica com 60% da largura
      // e a lista dos próximos passos com 40%, em todos os modos e aparelhos.
      // Em pé, nada muda.
      body: _split(landscape, Stack(children: [
        // Arrastar, girar ou dar zoom com os dedos pausa o acompanhamento
        // (aparece o botão "Recentralizar"). Um toque simples não pausa.
        LayoutBuilder(builder: (context, box) {
          _mapH = box.maxHeight;
          _mapW = box.maxWidth;
          return Listener(
          onPointerDown: (e) {
            _touchStart = e.position;
            _armAutoRecenter();
          },
          onPointerMove: (e) {
            final s = _touchStart;
            if (_follow && s != null && (e.position - s).distance > 24) {
              setState(() => _follow = false);
            }
            _armAutoRecenter();
          },
          onPointerUp: (_) {
            _touchStart = null;
            _armAutoRecenter();
          },
          child: UauMap(
          initialCameraPosition: const CameraPosition(
              target: LatLng(-15.78, -47.93), zoom: 4), // Brasil
          myLocationEnabled: false, // usamos o marcador da moto
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false, // o sentido do mapa tem botão próprio
          // Sem internet o Google mostra pedaços de mapa velhos/quebrados.
          // Tiramos o desenho do Google (fundo limpo) e fica só a estrada
          // da rota, desenhada pelo app (_routePolylines). Volta sozinho
          // quando a internet volta.
          mapType: _online3d ? MapType.normal : MapType.none,
          // Trânsito do Google: vias em verde/laranja/vermelho (sem custo).
          // Na economia de bateria, sem trânsito e sem prédios 3D (menos
          // trabalho para o processador gráfico).
          // Modo leve (celulares mais simples): sem trânsito e sem prédios 3D.
          // A camada do Google pinta o mapa todo: o trânsito vai só na
          // linha da rota (_trafficPolylines).
          trafficEnabled: false,
          buildingsEnabled: !_saving && !AppSettings.instance.lightMode,
          // Mapa escuro à noite (ou sempre, conforme Configurações).
          dark: _darkMap,
          // Mantém o logo do Google acima da barra de navegação.
          padding: EdgeInsets.only(
              top: _soloPadTop(_mapH, MediaQuery.of(context).viewPadding.bottom),
              bottom: MediaQuery.of(context).viewPadding.bottom),
          markers: _buildMarkers(),
          polylines: _buildPolylines(),
          onMapCreated: (c) {
            _map = c;
            final p = _me;
            if (p != null) _updateCamera(p, force: true);
          },
          // (11/11) Zoom perto com os dedos NÃO liga mais o 3D: navegando o
          // mapa já fica no zoom 20, então qualquer arrasto entrava no 3D
          // mesmo com "Mapa" escolhido. A troca agora é só pelo botão 3D
          // (no mapa) ou tocando no minimapa (no 3D).
          onLongPress: _isExpedition
              ? _addStopAt
              : (_canAddSoloStop
                  ? _addSoloStopAt
                  : (_canStartRoute ? _startRouteAt : null)),
          // Giro do mapa para a bússola (também quando gira com os dedos).
          onCameraMove: (c) {
            if ((c.bearing - _mapBearing.value).abs() > 0.5) _mapBearing.value = c.bearing;
            final d = _detailFor(c.zoom);
            if (d != _detail) setState(() => _detail = d);
          },
        ),
        );
        }),

        // "Você" fixo no ponto que a câmera segue (vista solo): o mesmo
        // desenho do marcador, sem atraso entre ícone e mapa.
        if (_meDrawnByApp)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(builder: (context, box) {
                final bottom = MediaQuery.of(context).viewPadding.bottom;
                final top = _soloPadTop(box.maxHeight, bottom);
                final cy = top + (box.maxHeight - top - bottom) / 2;
                return Stack(children: [
                  Positioned(
                    left: box.maxWidth / 2 - bikeMarkerSize.width * bikeMarkerAnchor.dx,
                    top: cy - bikeMarkerSize.height * bikeMarkerAnchor.dy,
                    width: bikeMarkerSize.width,
                    height: bikeMarkerSize.height,
                    child: Image.memory(_mePng!, gaplessPlayback: true),
                  ),
                ]);
              }),
            ),
          ),

        // v2: estrada em 3D por cima do mapa (os avisos e botões ficam por cima).
        // Com a economia de memória marcada e o carro conectado: 3D só no
        // carro (os dois juntos deixavam o carro uns 3 s atrás do celular).
        // 06/12 (iPhone): a página escondida, mesmo transparente e com o
        // IgnorePointer, ficava por cima do mapa no iOS e recebia o toque
        // (o iOS entrega o dedo à vista nativa de cima): não dava para
        // arrastar o mapa. Escondida, no iPhone ela sai da tela (Offstage),
        // continuando carregada.
        if (_mount3dLogged())
          Positioned.fill(
            child: Offstage(
            offstage: !_show3d && Platform.isIOS,
            child: IgnorePointer(
            ignoring: !_show3d,
            child: Sim3DView(
              key: _kWeb3d,
              controller: _sim3d,
              // Toque no minimapa (ou pinça): volta ao mapa e fica nele.
              onBackToMap: () => _setMode3d(_Mode3d.map),
            ),
            ),
            ),
          ),
        // 29/11: enquanto a página do 3D carrega (até ~20 s num celular
        // simples) o mapa fica visível por baixo; o aviso diz que o 3D vem.
        if (_show3d && _mount3d && !_sim3d.shown.value)
          Positioned.fill(
            child: IgnorePointer(
              child: Align(
                alignment: const Alignment(0, -0.3),
                child: Material(
                  color: const Color(0xE60F1B2D),
                  borderRadius: BorderRadius.circular(24),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: Color(0xFFFF7A1A))),
                      const SizedBox(width: 10),
                      Text(tr('Abrindo o 3D…'),
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
              ),
            ),
          ),

        // Botões e faixas ficam acima da barra de navegação do Android
        // (no Samsung o app vai até a borda da tela).
        // Embaixo e nas laterais respeita a barra do Android (deitado ela
        // fica de lado e escondia o alerta e o velocímetro). Folgas pequenas
        // (câmera/cantos arredondados) são ignoradas para colar na borda.
        Positioned.fill(child: Padding(
          padding: EdgeInsets.only(
            left: _sideInset(MediaQuery.viewPaddingOf(context).left),
            right: _sideInset(MediaQuery.viewPaddingOf(context).right),
            // Em pé, tudo sobe a altura do cartão branco (ele vai de ponta a
            // ponta). Deitado ele fica só à esquerda: sobe só o velocímetro.
            bottom: MediaQuery.viewPaddingOf(context).bottom +
                (_turnInfo() != null && !landscape ? _arrivalH(context) : 0),
          ),
          child: Stack(children: [

        // Manobra (05/12): cartão verde flutuante em cima à esquerda; na
        // mesma linha, voltar, Configurações e Sair (a barra de cima saiu).
        if (_turnInfo() != null)
          Positioned(
            top: _turnTop(context, landscape),
            left: 6,
            right: 6,
            child: KeyedSubtree(key: _kTurnRow, child: _turnRow(landscape)),
          ),

        // Faixas no topo: SOS do grupo + alerta de perigo próximo
        Positioned(
          // 05/12 (foto do Ricardo): deitado navegando, o aviso vai na linha
          // de cima, ao lado do cartão verde (mais estreito), compacto e com
          // os metros contando; antes descia e cobria a tela toda.
          top: _topCompact ? MediaQuery.viewPaddingOf(context).top + 8 : _topFree(context, landscape),
          // Deitado: no meio, entre a coluna do velocímetro e a dos botões.
          left: _topCompact ? 6 + 44 + 4 + _kTurnWLand + 8 : landscape ? _bannerSide(140) : 8,
          right: _topCompact
              ? 8 + 48 + 4 + 44 + 8 + (_isExpedition ? 48 : 0)
              : landscape
                  ? _bannerSide(136)
                  : 8, // deitado: livra as 2 colunas de botões (52 + 6 + 52 + folga)
          child: Column(key: _kTopBanners, mainAxisSize: MainAxisSize.min, children: [
            // Sem internet: selo pequeno (o mapa do Google sai e fica a
            // estrada desenhada da rota). Não recebe toque; some sozinho.
            if (!_online3d)
              IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 5, 12, 5),
                    decoration: BoxDecoration(
                      color: const Color(0xE60F1B2D),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0x66FF7A1A)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.cloud_off_rounded, color: Color(0xFFFF7A1A), size: 16),
                      const SizedBox(width: 6),
                      Text(tr('Sem internet'),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
              ),
            if (_rerouting)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.blue.shade700,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Row(children: [
                      SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 3, color: Colors.white)),
                      SizedBox(width: 12),
                      Text(tr('Recalculando a rota...'),
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold)),
                    ]),
                  ),
                ),
              ),
            // "UauGo, procurar posto": até 3 opções, a perguntada em destaque.
            if (_found.isNotEmpty) _foundCard(),
            // "UauGo, ir para": ouvindo o destino (e o que já entendeu).
            ValueListenableBuilder<bool>(
              valueListenable: _voiceCmd.destListening,
              builder: (_, listening, __) => !listening
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: Theme.of(context).colorScheme.primary,
                        elevation: 6,
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: ValueListenableBuilder<String>(
                            valueListenable: _voiceCmd.destHeard,
                            builder: (_, heard, __) => Row(children: [
                              const Icon(Icons.mic, color: Colors.white),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                    heard.isEmpty
                                        ? _voiceCmd.destPrompt.value
                                        : '“$heard”',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold)),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
            ),
            if (_trafficBanner != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.deepOrange.shade700,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                    child: Row(children: [
                      Expanded(
                        child: Text(_trafficBanner!,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () =>
                            setState(() => _trafficBanner = null),
                      ),
                    ]),
                  ),
                ),
              ),
            if (_helpTarget case final help?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: Colors.teal.shade700,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
                    child: Row(children: [
                      Expanded(
                        child: Text(tr('🧭 Indo até {0}', [help.name]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: Colors.white),
                        onPressed: _endHelp,
                        child: Text(tr('Cancelar')),
                      ),
                    ]),
                  ),
                ),
              ),
            if (_alerts.isNotEmpty)
              Material(
                color: Colors.red.shade700,
                elevation: 6,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Column(children: [
                    for (final a in _alerts.take(3))
                      Row(children: [
                        const Icon(Icons.warning_amber, color: Colors.white),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('{0} pediu ajuda · {1}{2}', [a.uid == widget.uid ? tr('Você') : a.name, _ago(a.createdAt), _dist(a.lat, a.lng)]),
                            style: white,
                          ),
                        ),
                        TextButton(
                            onPressed: () => _focus(a.lat, a.lng),
                            child: const Text('VER', style: white)),
                        TextButton(
                            onPressed: () => _svc.resolveAlert(_code, a.id),
                            child: const Text('OK', style: white)),
                      ]),
                  ]),
                ),
              ),
            if (_askHazard != null) ...[
              if (_alerts.isNotEmpty) const SizedBox(height: 8),
              _askBanner(_askHazard!),
            ] else if (_askRadar != null) ...[
              if (_alerts.isNotEmpty) const SizedBox(height: 8),
              _askRadarBanner(_askRadar!),
            ] else if (_shownHazard != null) ...[
              if (_alerts.isNotEmpty) const SizedBox(height: 8),
              _hazardBanner(_shownHazard!),
            ],
            if (_radarBanner != null && _topCompact) ...[
              const SizedBox(height: 6),
              _compactBanner(
                color: _bannerBlinkRed ? Colors.red.shade600 : Colors.amber,
                fg: _bannerBlinkRed ? Colors.white : Colors.black,
                emoji: _radarBanner!.emoji,
                title: _radarBanner!.text,
                dist: _bannerRadar == null ? null : formatDistance(_bannerRadar!.m),
                onTap: _radarBanner!.onTap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: (_bannerRadar?.m ?? 99999) <= 400
                      ? BorderSide(color: Colors.red.shade700, width: 4)
                      : BorderSide.none,
                ),
                onClose: () => setState(() => _radarBanner = null),
              ),
            ] else if (_radarBanner != null) ...[
              const SizedBox(height: 8),
              Material(
                // Amarelo: aviso de radar/velocidade/polícia chama atenção.
                // Radar perto (400 m): borda vermelha; acima do limite dele:
                // pisca vermelho/amarelo.
                color: _bannerBlinkRed ? Colors.red.shade600 : Colors.amber,
                elevation: 6,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: (_bannerRadar?.m ?? 99999) <= 400
                      ? BorderSide(color: Colors.red.shade700, width: 4)
                      : BorderSide.none,
                ),
                child: InkWell(
                  // Tocar ou segurar: confirmar/corrigir a velocidade.
                  onTap: _radarBanner!.onTap,
                  onLongPress: _radarBanner!.onTap,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                  child: Row(children: [
                    Text(_radarBanner!.emoji,
                        style: const TextStyle(fontSize: 30)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(_radarBanner!.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: _bannerBlinkRed ? Colors.white : Colors.black,
                              fontSize: 16,
                              fontWeight: FontWeight.bold)),
                    ),
                    // Distância até o radar, contando (antes ficava embaixo).
                    if (_bannerRadar case final r?)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(formatDistance(r.m),
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                color: _bannerBlinkRed ? Colors.white : Colors.black,
                                fontSize: 22,
                                fontWeight: FontWeight.w900)),
                      ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.black),
                      onPressed: () => setState(() => _radarBanner = null),
                    ),
                  ]),
                ),
                ),
              ),
            ],
            if (_passingSuggestion != null) ...[
              const SizedBox(height: 8),
              Material(
                color: Colors.teal.shade700,
                elevation: 6,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(children: [
                    const Icon(Icons.shield, color: Colors.white),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tr('{0}, do seu clube, está em {1} (~{2} km). Avisar que você está passando?', [_passingSuggestion!.name, _passingSuggestion!.city, _passingSuggestion!.distanceKm]),
                        style: white,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        final m = _passingSuggestion!;
                        setState(() => _passingSuggestion = null);
                        confirmAndNotify(context,
                            clubId: _clubId!,
                            member: m,
                            purpose: ClubPurpose.passing);
                      },
                      child: const Text('AVISAR', style: white),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () =>
                          setState(() => _passingSuggestion = null),
                    ),
                  ]),
                ),
              ),
            ],
            if (_alerts.isEmpty &&
                _shownHazard == null &&
                _passingSuggestion == null &&
                _stops.isEmpty &&
                _isLeader)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.route),
                  title: Text(tr('Monte o roteiro da viagem')),
                  subtitle: Text(tr('Saída, paradas, pernoites e destino')),
                  onTap: _openPlan,
                ),
              ),
            // Música (como no Waze): em pé, ícone redondo à direita, logo abaixo
            // das faixas; deitado, fica no topo da coluna da direita. Na
            // expedição a coluna da direita é alta: vai para a da esquerda.
          ]),
        ),

        // Controles da música (pílula compacta que o piloto arrasta).
        if (_sim == null)
          Positioned.fill(
            child: LayoutBuilder(builder: (_, box) => _musicPill(box.biggest)),
          ),

        // Controles da simulação (pausar, velocidade, linha do tempo)
        if (_sim != null)
          Positioned(left: 8, bottom: landscape ? 4 : 16,
              right: landscape ? null : 8,
              width: landscape
                  ? min(MediaQuery.of(context).size.width * 0.6, 620)
                  : null,
              child: KeyedSubtree(key: _kSimBar, child: _simControls())),

        // Recentralizar (aparece ao arrastar o mapa) + Iniciar / encerrar.
        // Deitado: à esquerda, para não tapar o marcador do piloto no centro.
        // Em pé, fica entre as colunas de botões das laterais (não cobre).
        Positioned(
          // Em pé: depois do velocímetro (136 de largura desde 14/11, placa
          // do limite maior).
          // 08/12: deitado com o minimapa aberto, fica à direita dele.
          left: landscape
              ? (_miniMapAvailable && _miniMapOn && !(_groupGrid && _watchesGroup)
                  ? max(210.0, _leftColW + 12 + 160 + 12)
                  : 210)
              : 146,
          right: landscape ? null : 76,
          // Em pé, acima do radar móvel / alerta (no 3D eles vão até 100):
          // com 104 o "Recentralizar" ficava atrás da câmera (testador, 16/11).
          // Deitado (23/11): acima da linha do alerta/radar/3D, que agora
          // fica também no 3D e divide a largura com os próximos passos.
          bottom: _sim != null ? (landscape ? 64 : 196) : (landscape ? 96 : 128),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!_follow && _me != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                // Compacto: não cobre o perigo/radar móvel do canto.
                child: FittedBox(fit: BoxFit.scaleDown, child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.blue.shade700,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    elevation: 6,
                  ),
                  onPressed: _recenter,
                  icon: const Icon(Icons.navigation, size: 18),
                  label: Text(tr('Recentralizar'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                )),
              ),
            if (_tripButton() case final btn?)
              FittedBox(fit: BoxFit.scaleDown, child: btn),
          ]),
        ),

        // Velocímetro (toque para configurar os alertas de velocidade)
        Positioned(
          left: 6,
          top: landscape ? _topFree(context, landscape) : null,
          // Embaixo, mas acima do logo do Google (o mapa exige que ele apareça).
          // 3D deitado: sem mapa (nem logo), alinhado com a base da linha de
          // botões, que fica a 12 da borda (17/11).
          bottom: _sim != null
              // Deitado: acima do cartão branco (05/12: cobria o "KM/H").
              ? (landscape ? max(64.0, _turnInfo() != null ? _arrivalH(context) + 4 : 0) : 196)
              : 36 + (landscape && _turnInfo() != null ? _arrivalH(context) : 0),
          child: _landscapeFit(landscape, Alignment.bottomLeft, Column(
            key: _kLeftCol,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_sim == null && !landscape && _isExpedition) ...[
                _musicButton(),
                const SizedBox(height: 12),
              ],
              // Bússola (só no mapa; no 3D não faz sentido, 15/11): a ponta
              // vermelha aponta para o norte e gira com o mapa. Toque: troca
              // entre seguir a direção e norte para cima.
              if (!_show3d) ...[
                ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.instance.northUp,
                  builder: (_, north, __) => ValueListenableBuilder<double>(
                    valueListenable: _mapBearing,
                    builder: (_, bearing, __) => CompassButton(
                      bearing: bearing,
                      tooltip: north ? tr('Norte para cima') : tr('Seguindo a direção'),
                      onPressed: () async {
                        await AppSettings.instance.setNorthUp(!north);
                        _snack(!north
                            ? tr('Mapa com o norte para cima')
                            : tr('Mapa seguindo a sua direção'));
                        if (_me != null) _updateCamera(_me!, force: true);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              // Zoom: na mesma coluna do velocímetro, logo acima dele (assim
              // nunca fica atrás dele nem dos botões da direita). Só no mapa:
              // no 3D o zoom não muda nada (pedido do Ricardo, 14/11).
              if (!_show3d) ...[
                FloatingActionButton.small(
                  heroTag: 'zoomIn',
                  tooltip: tr('Aproximar'),
                  onPressed: () => _zoom(1),
                  child: const Icon(Icons.add, size: 28),
                ),
                const SizedBox(height: 6),
                FloatingActionButton.small(
                  heroTag: 'zoomOut',
                  tooltip: tr('Afastar'),
                  onPressed: () => _zoom(-1),
                  child: const Icon(Icons.remove, size: 28),
                ),
              ],
              const SizedBox(height: 12),
              // Radar à frente: distância até ele (some ao passar). Com a
              // faixa amarela na tela, a distância vai nela.
              if (_bannerRadar == null)
              if (_radarPill case final r?)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.indigo, width: 3),
                  ),
                  child: Text(
                      tr('{0} {1}{2}em {3} m', [r.emoji, r.kmh ?? '', r.kmh != null ? ' ' : '', r.m]),
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w900,
                          fontSize: 16)),
                ),
              // Velocidade reduzida à frente.
              if (_reducedAhead case (final lim, final m))
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.red, width: 3),
                  ),
                  child: Text(tr('↓ {0} em {1} m', [lim, m]),
                      style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w900,
                          fontSize: 16)),
                ),
              // Também no 3D: o velocímetro fica no canto, igual ao mapa (antes
              // ficava no meio, no painel da página; pedido de 08/11).
              // Deitado (05/12): o velocímetro vai para a direita, embaixo,
              // ao lado dos botões (igual ao Android Auto).
              if (!landscape) _speedoWidget(),
            ],
          )),
        ),

        // Minimapa da expedição (08/12): a rota inteira com um pontinho por
        // piloto, à direita da coluna da esquerda, embaixo. Só deitado
        // (pedido do Ricardo: em pé não cabe sem cobrir botões); no carro
        // sempre.
        // Capitão/ferrolho com a grade aberta: a grade ocupa o lugar (alterna
        // com o minimapa: fecha a grade e o minimapa volta).
        if (_miniMapAvailable && landscape && !(_groupGrid && _watchesGroup))
          Positioned(
            left: _leftColW + 12,
            bottom: (_sim != null
                    ? max(64.0, _turnInfo() != null ? _arrivalH(context) + 4 : 0)
                    : 36 + (_turnInfo() != null ? _arrivalH(context) : 0)) +
                6,
            child: _miniMapOn
                ? ExpeditionMiniMap(
                    route: _routeRecs,
                    riders: _miniRiders(),
                    width: landscape ? 160 : 140,
                    height: landscape ? 110 : 104,
                    meLabel: tr('Você'),
                    onClose: () => _setMiniMap(false),
                  )
                : _miniMapButton(),
          ),

        // Simulação deitado: sem a fileira de botões de baixo, o velocímetro
        // fica embaixo à direita, ao lado da coluna de botões.
        if (landscape && _sim != null)
          Positioned(right: 6 + 52 + 12, bottom: 12,
              child: KeyedSubtree(key: _kSpeedo, child: _speedoWidget())),

        // Capitão/ferrolhos: grade com os apelidos (⚠️ = fora do trajeto).
        if (_groupGrid && _watchesGroup)
          Positioned(
            // Deitado, a coluna da esquerda (zoom) também fica no alto: a
            // grade vai ao lado dela (08/12, cobria o + e o −).
            left: landscape ? _leftColW + 12 : 8,
            // Logo abaixo da faixa da próxima curva (ou no topo, parado).
            top: _topFree(context, landscape) + (_rerouting ? 64 : 0),
            child: _groupGridPanel(),
          ),

        // Reportar perigo e, ao lado, o radar móvel com UM toque (o alerta
        // mais usado, precisa ser rápido): à esquerda do SOS, no mapa e no 3D
        // (pedido de 04/11), em pé ou deitado.
        // 23/11: o mesmo tamanho (56) e lugar no mapa e no 3D.
        if (_sim == null && !landscape)
        Positioned(
          right: 6 + 88 + 10,
          bottom: 24 + (88 - _kHazardBtn) / 2,
          child: Row(key: _kBottomLeft, mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end, children: [
            // Deitado: o 3D fica aqui, ao lado do radar móvel (17/11), no
            // mapa E no 3D (23/11: mesmo botão, mesmo lugar; no 3D mostra o
            // mapa para voltar).
            if (landscape && (_show3dButton || _show3d)) ...[
              _button3d(),
              const SizedBox(width: 10),
              if (_show3d && AppSettings.view3dChoice) ...[
                _buttonView3d(),
                const SizedBox(width: 10),
              ],
            ],
            // Radar móvel à esquerda, alerta amarelo ao lado do SOS (13/11).
            SizedBox(
              width: _kHazardBtn,
              height: _kHazardBtn,
              child: FloatingActionButton(
                heroTag: 'radar',
                tooltip: tr('Avisar radar móvel aqui'),
                backgroundColor: HazardType.radar.color,
                foregroundColor: Colors.white,
                onPressed: _quickRadar,
                child: Text(HazardType.radar.emoji,
                    style: const TextStyle(fontSize: 24)),
              ),
            ),
            const SizedBox(width: 10),
            _hazardButton(),
          ]),
        ),

        // 15/12 (desenho do Ricardo): deitado no mapa 2D, embaixo à direita
        // ficam Alerta, SOS, Pedidos ao grupo (só expedição) e o velocímetro
        // com a placa, ao lado da coluna de botões. O radar móvel fica só
        // dentro de Alertas.
        if (_sim == null && landscape)
          Positioned(
            right: 6 + _rightColW + 10,
            bottom: 12,
            child: () {
              final row = Row(key: _kBottomLeft, mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center, children: [
                _hazardButton(),
                const SizedBox(width: 10),
                _sosButton(_kHazardBtn),
                if (_isExpedition) ...[
                  const SizedBox(width: 10),
                  _requestsButton(),
                ],
              ]);
              final speedo = KeyedSubtree(key: _kSpeedo, child: _speedoWidget());
              // 3D (desenho do Ricardo): o velocímetro fica em cima da
              // fileira; no mapa 2D, ao lado dela.
              return _show3d
                  ? Column(mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [speedo, const SizedBox(height: 8), row])
                  : Row(mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [row, const SizedBox(width: 12), speedo]);
            }(),
          ),

        // Botões (os mesmos no mapa e no 3D, 23/11)
        Positioned(
          right: 6,
          // Navegando deitado: só abaixo da engrenagem e do Sair (o cartão
          // verde fica à esquerda), para a coluna não apertar.
          top: landscape
              ? (_turnInfo() != null ? MediaQuery.viewPaddingOf(context).top + 8 + 44 + 8 : 8)
              : null,
          // Deitado, a barra da simulação fica só na esquerda (60% da
          // largura): a coluna usa a altura toda (com 196 ela encolhia até
          // os botões ficarem minúsculos, 13/11).
          // 15/12 (desenho do Ricardo): deitado a coluna desce até o rodapé
          // e cabem música, visão, 3D, voz e lupa numa coluna só.
          bottom: _sim != null && !landscape ? 196 : landscape ? 12 : 24,
          child: _rightColumn(landscape, Column(key: _kRightCol, mainAxisSize: MainAxisSize.min, children: [
            if (_clubId != null) ...[
              FloatingActionButton(
                heroTag: 'club',
                onPressed: _showClubActions,
                tooltip: tr('Clube'),
                backgroundColor: Colors.teal,
                child: const Icon(Icons.shield, color: Colors.white),
              ),
              const SizedBox(height: 12),
            ],
            // Música no topo da coluna da direita (em pé também desde 23/11).
            if (_sim == null && (landscape || !_isExpedition)) _musicButton(),
            // Visão: SOLO (primeira pessoa) ou COMBOIO (de cima). Só no mapa:
            // o 3D já é sempre em primeira pessoa (23/11).
            if (!_show3d) ...[
              _sideFab(
                heroTag: 'view',
                tooltip: _view == _MapView.convoy
                    ? tr('Visão: comboio (toque para solo)')
                    : tr('Visão: solo (toque para comboio)'),
                onPressed: _toggleView,
                child: Icon(_view == _MapView.convoy ? Icons.groups : Icons.person),
              ),
              const SizedBox(height: 12),
            ],
            // v2: 3D (estrada em primeira pessoa) ou mapa de cima.
            // Toque: no mapa vai para o 3D, no 3D volta ao mapa (11/11).
            // Segurar: escolher a visão.
            // 15/12 (desenho do Ricardo): deitado no mapa 2D o 3D volta para
            // a coluna da direita (embaixo ficam Alerta, SOS e o velocímetro).
            if (_show3dButton || _show3d) ...[
              _button3d(),
              const SizedBox(height: 12),
              // Visão do 3D (28/11): painel ou veículo na estrada.
              if (_show3d && AppSettings.view3dChoice) ...[
                _buttonView3d(),
                const SizedBox(height: 12),
              ],
            ],
            ValueListenableBuilder<bool>(
              valueListenable: _voice.alertsOn,
              builder: (_, on, __) => _sideFab(
                heroTag: 'voice',
                tooltip: tr('Voz'),
                onPressed: _showVoiceSettings,
                child: Icon(on ? Icons.volume_up : Icons.volume_off),
              ),
            ),
            const SizedBox(height: 12),
            if (_canAddSoloStop) ...[
              _sideFab(
                heroTag: 'addStop',
                tooltip: tr('Adicionar parada (ou segure no mapa)'),
                onPressed: _addSoloStopBySearch,
                // 26/11: lupa (busca), em todos os modos.
                child: const Icon(Icons.search),
              ),
              const SizedBox(height: 12),
            ],
            if (_canStartRoute) ...[
              _sideFab(
                heroTag: 'newRoute',
                tooltip: tr('Traçar rota (ou segure no mapa)'),
                onPressed: _startRouteBySearch,
                // 26/11: lupa também ao navegar sem rota (igual às paradas).
                child: const Icon(Icons.search),
              ),
              const SizedBox(height: 12),
            ],
            if (_watchesGroup) ...[
              _sideFab(
                heroTag: 'groupGrid',
                tooltip: _groupGrid ? tr('Ver os pilotos no mapa') : tr('Ver em grade (apelidos)'),
                onPressed: () => setState(() => _groupGrid = !_groupGrid),
                child: Badge(
                  isLabelVisible: _members.any(_memberOffRoute),
                  backgroundColor: Colors.amber,
                  label: Text('${_members.where(_memberOffRoute).length}',
                      style: const TextStyle(color: Colors.black)),
                  child: Icon(_groupGrid ? Icons.place : Icons.view_list),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_isExpedition) ...[
              FloatingActionButton(
                heroTag: 'group',
                onPressed: _showGroup,
                tooltip: tr('Grupo e paradas'),
                child: Badge(
                  label: Text('${_members.length}'),
                  child: const Icon(Icons.groups),
                ),
              ),
              const SizedBox(height: 12),
            ],
            // 08/12 (Ricardo): sem o botão "grupo todo / só o meu veículo":
            // o Solo (1 pessoa) / Comboio (3 pessoas) já faz isso.
            if (_sim == null && _isExpedition && !landscape) ...[
              const SizedBox(height: 16),
              _requestsButton(),
            ],
            if (_sim == null && !landscape) ...[
              const SizedBox(height: 20),
              _sosButton(88),
            ],
          ])),
        ),
      ]))),
        // Chegada e dados (05/12): cartão branco EMBAIXO à esquerda, como no
        // desenho; tudo o que fica embaixo sobe a altura dele (_arrivalH).
        if (_turnInfo() != null)
          Positioned(
            left: _sideInset(MediaQuery.viewPaddingOf(context).left) + 8,
            right: landscape ? null : _sideInset(MediaQuery.viewPaddingOf(context).right) + 8,
            width: landscape ? _arrivalW(context) : null,
            bottom: MediaQuery.viewPaddingOf(context).bottom + 8,
            height: _arrivalH(context) - 8,
            child: _arrivalCard(),
          ),
      ])),
    )));
  }


  /// Reportar perigo: tocar ou segurar abre as opções.
  Widget _hazardButton() => Semantics(
        label: tr('Reportar perigo'),
        button: true,
        child: GestureDetector(
          onLongPress: _showReportSheet,
          child: SizedBox(
            width: _kHazardBtn,
            height: _kHazardBtn,
            child: FloatingActionButton(
              heroTag: 'hazard',
              backgroundColor: Colors.amber,
              foregroundColor: Colors.black,
              onPressed: _showReportSheet,
              child: const Icon(Icons.warning_amber_rounded, size: 30),
            ),
          ),
        ),
      );

  /// Pedidos ao grupo ("Preciso abastecer"...), só na expedição.
  Widget _requestsButton() => FloatingActionButton(
    heroTag: 'requests',
    tooltip: tr('Pedidos ao grupo'),
    backgroundColor: Colors.orange.shade700,
    foregroundColor: Colors.white,
    onPressed: _showGroupRequests,
    child: const Icon(Icons.campaign, size: 30),
  );

  /// SOS: um toque abre as opções; segurar pede ajuda direto.
  Widget _sosButton(double size) => GestureDetector(
    onLongPress: _sosHold,
    onTap: () => _showEmergency(openChat: false),
    // Localização em tempo real ligada: pontinho vermelho (borda
    // branca) no canto do SOS; "Estou bem" fica nas opções.
    child: ValueListenableBuilder<String?>(
      valueListenable: LiveSos.active,
      builder: (_, token, sos) => Stack(clipBehavior: Clip.none, children: [
        sos!,
        if (token != null)
          Positioned(
            right: 2,
            top: 2,
            child: Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: Colors.red.shade700,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
              ),
            ),
          ),
      ]),
      child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.red,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [
          BoxShadow(blurRadius: 10, color: Colors.black54)
        ],
      ),
      child: Text('SOS',
          style: TextStyle(
              color: Colors.white,
              fontSize: size * 26 / 88,
              fontWeight: FontWeight.w900)),
    ),
    ),
  );

  /// Mapa na tela toda, em pé e deitado. 04/12: o painel dos próximos
  /// passos (deitado, 40% da direita) saiu; a manobra fica na barra verde e
  /// a chegada no cartão branco, como no Android Auto e no CarPlay.
  Widget _split(bool landscape, Widget map) =>
      // Sempre a mesma estrutura (Row > Expanded > mapa): ao girar o celular
      // o mapa é o MESMO, não é recriado (iPhone travava, 25/11).
      Row(children: [Expanded(child: map)]);

  // ---- "UauGo, procurar posto": lugares no caminho

  /// Resultados oferecidos agora (até 3) e qual está sendo perguntado.
  List<FoundPlace> _found = [];

  /// 28/12 (Ricardo, shopping no Android Auto): a lista que está na tela do
  /// carro. O toque vale por ela: [_found] é da conversa por voz e some no
  /// "não" (ou quando o microfone entende um "não"), e o toque ficava mudo.
  /// free = busca livre (shopping, hotel...), não uma categoria de parada.
  ({List<FoundPlace> list, bool free}) _carFound = (list: const [], free: false);
  int _foundIdx = 0;

  /// Procura o lugar: navegando, ao longo da rota e só o que está à frente;
  /// sem rota, perto. Fala o mais próximo e pergunta se inclui como parada.
  Future<void> _voiceFind(FindCommand c, {String? heard}) async {
    var cat = c.category;
    var cheap = c.cheap;
    String? text;
    if (cat == null) {
      // Fora da lista ("procurar pizzaria"...): ouve o pedido livre.
      final said = heard ??
          await _voiceCmd.listenFree(tr('O que você procura? Fale agora'), carMic: true);
      if (!mounted) return;
      if (said == null || said.trim().isEmpty) {
        _voice.reply(tr('Não entendi. Diga, por exemplo: {0}, procurar posto.', [voiceWakeDisplay]));
        return;
      }
      // A IA (Gemini) entende o pedido; sem internet, usa o texto como está.
      final ai = await PlacesService().interpret(said);
      if (!mounted) return;
      if (ai != null && ai.action == 'saved' && ai.saved.isNotEmpty) {
        await _voiceGoTo(saved: ai.saved);
        return;
      }
      if (ai != null && ai.action == 'goto' && ai.query.isNotEmpty) {
        await _goToSpoken(ai.query);
        return;
      }
      cat = FindCategory.values.where((f) => f.name == ai?.category).firstOrNull;
      cheap = ai?.cheap ?? false;
      if (cat == null) {
        text = ai != null && ai.query.isNotEmpty ? ai.query : cleanFindQuery(said);
        cat = findWords[text.toLowerCase()];
        if (cat != null) text = null;
      }
    }
    if (_sim != null) {
      _voice.reply(tr('Na simulação a busca de lugares fica desligada.'));
      return;
    }
    final p = _me;
    if (p == null) {
      _voice.reply(tr('Ainda sem a sua posição pelo GPS.'));
      return;
    }
    final what = '${cat?.spoken ?? text}${cheap ? ' barato' : ''}';
    _lastFindSpoken = cat?.spoken;
    _voice.reply(tr('Procurando {0}.', [what]));
    final trip = _trip, w = _walker, pr = _proj;
    final onRoute = _navigating && trip != null && w != null && pr != null &&
        pr.offset < 250 && trip.plan.polyline.isNotEmpty;
    final r = await PlacesService().find(cat,
        text: text,
        cheap: cheap,
        lat: p.latitude,
        lng: p.longitude,
        polyline: onRoute ? trip.plan.polyline : null);
    if (!mounted) return;
    if (r.limit) {
      _voice.reply(tr('Limite de buscas de hoje atingido. Tente amanhã.'));
      return;
    }
    final ranked = rankFound(r.places,
        alongOf: onRoute
            ? (la, lo) {
                final q = w.project(la, lo);
                return (along: q.along, offset: q.offset);
              }
            : null,
        riderAlong: onRoute ? pr.along : null,
        distanceTo: (la, lo) =>
            distanceMeters(p.latitude, p.longitude, la, lo));
    if (ranked.isEmpty) {
      _voice.reply(
          tr('Não encontrei {0} {1}.', [what, onRoute ? tr('à frente na rota') : tr('por perto')]));
      return;
    }
    setState(() {
      _found = ranked.take(3).toList();
      _foundIdx = 0;
    });
    // 01/12: no carro, as opções também aparecem na tela (antes só a voz).
    _carFound = (list: List.of(_found), free: cat == null);
    CarService.instance.found(tr('Encontrei: {0}', [what]), [
      for (final f in _found)
        (
          name: f.name,
          info: [
            formatDistance(f.meters.round()),
            if (f.onRoute) tr('no caminho'),
            if (f.status.known) openLabel(f.status),
          ].join(' · '),
        ),
    ]);
    _offerFound();
  }

  /// Fala a opção atual e pergunta se inclui como parada.
  void _offerFound() {
    final f = _found[_foundIdx];
    final open = openSpoken(f.status);
    _voice.reply(tr('{0}, a {1}{2}. {3}', [
      f.name,
      spokenDistance(f.meters),
      '${f.onRoute ? tr(', no caminho') : ''}${open.isEmpty ? '' : ', $open'}',
      _isExpedition
          ? tr('No comboio, combine a parada com o líder.')
          : tr('Adicionar como parada? Diga sim ou não.'),
    ]));
  }

  /// "Não": oferece a próxima opção (ou encerra).
  void _nextFound() {
    if (_foundIdx + 1 >= _found.length) {
      setState(() => _found = []);
      CarService.instance.closeAsk();
      _voice.reply(tr('Sem mais opções.'));
      return;
    }
    setState(() => _foundIdx++);
    _offerFound();
  }

  /// "Sim" (ou toque): navegando, inclui o lugar como próxima parada (o
  /// destino continua o mesmo); sem rota, abre a rota até ele.
  Future<void> _addFoundStop(FoundPlace f) async {
    setState(() => _found = []);
    CarService.instance.closeAsk();
    if (_isExpedition) {
      _voice.reply(tr('No comboio, combine a parada com o líder.'));
      return;
    }
    final trip = _trip, p = _me;
    if (trip == null || _arrivedAtDestination || !_navigating || p == null) {
      // Sem rota: a tela inicial abre a prévia da rota até o lugar.
      await _voice.stop();
      if (!mounted) return;
      Navigator.of(context).pop();
      SharedPlaceService.instance
        ..fromVoice = true
        ..pending.value = 'geo:${f.lat},${f.lng}?q=${f.lat},${f.lng}'
            '(${Uri.encodeComponent(f.name)})';
      return;
    }
    final stopType = FindCategory.values
            .where((c) => c.spoken == _lastFindSpoken)
            .firstOrNull
            ?.stopType ??
        StopType.waypoint;
    await _insertSoloStop(f.name, f.lat, f.lng, stopType);
  }

  /// Navegando sozinho: inclui a parada como a PRÓXIMA do caminho (antes do
  /// destino) e recalcula a rota a partir de onde o piloto está.
  Future<void> _insertSoloStop(
      String name, double lat, double lng, StopType type) async {
    final trip = _trip, p = _me;
    if (trip == null || p == null) return;
    var next = 1;
    while (next < trip.stops.length - 1 &&
        _stopArrived.contains(trip.stops[next].id)) {
      next++;
    }
    setState(() => _rerouting = true);
    final nt = await TripService.build(
      title: trip.title,
      points: [
        TripPoint(tr('Sua posição'), p.latitude, p.longitude, type: StopType.meet),
        TripPoint(name, lat, lng, type: type),
        for (final s in trip.stops.skip(next))
          TripPoint(s.name, s.lat, s.lng, type: s.type),
      ],
      avoidTolls: trip.plan.avoidTolls,
      avoidHighways: trip.plan.avoidHighways,
      vias: TripService.viasAhead(trip, p.latitude, p.longitude),
      heading: _movingHeading(p),
    );
    if (!mounted) return;
    setState(() => _rerouting = false);
    if (nt == null) {
      _voice.reply(tr('Não consegui incluir a parada. Confira a internet.'));
      return;
    }
    _applyTrip(nt);
    _voice.reply(tr('Parada incluída: {0}.', [name]));
  }

  /// Carro pediu "posto (ou comida...) no caminho": procura à frente na rota
  /// e manda até 6 opções para a tela do carro (o toque vira "stopat:").
  Future<void> _carFindStop(String catName) async {
    final car = CarService.instance;
    final cat = FindCategory.values.where((c) => c.name == catName).firstOrNull;
    final charger = catName == 'charger';
    final trip = _trip, w = _walker, pr = _proj, p = _me;
    if (_isExpedition) {
      car.toast(tr('No comboio, combine a parada com o líder.'));
      return car.results(const []);
    }
    if ((cat == null && !charger) || p == null) return car.results(const []);
    final onRoute = trip != null && w != null && pr != null &&
        pr.offset < 250 && trip.plan.polyline.isNotEmpty;
    final r = await PlacesService().find(cat,
        text: charger ? 'eletroposto' : null,
        lat: p.latitude,
        lng: p.longitude,
        polyline: onRoute ? trip.plan.polyline : null);
    if (!mounted) return;
    if (r.limit) {
      car.toast(tr('Limite de buscas de hoje atingido. Tente amanhã.'));
      return car.results(const []);
    }
    final ranked = rankFound(r.places,
        alongOf: onRoute
            ? (la, lo) {
                final q = w.project(la, lo);
                return (along: q.along, offset: q.offset);
              }
            : null,
        riderAlong: onRoute ? pr.along : null,
        distanceTo: (la, lo) => distanceMeters(p.latitude, p.longitude, la, lo));
    _carStopType = cat?.stopType ?? StopType.fuel;
    await car.results([
      for (final f in ranked.take(6))
        (
          id: '${f.lat},${f.lng}',
          name: f.name,
          info: [
            formatDistance(f.meters.round()),
            if (f.onRoute) tr('no caminho'),
            if (f.status.known) openLabel(f.status),
            if (f.address.isNotEmpty) f.address,
          ].join(' · '),
        ),
    ]);
  }

  /// Tipo da parada da última busca do carro (posto, comida...).
  StopType _carStopType = StopType.waypoint;

  /// "Adicione uma parada em X" pedido ao Assistente/Gemini.
  Future<void> _assistantStop(String geo) async {
    final car = CarService.instance;
    final me = _me!;
    final p = await SharedPlaceService.instance.resolve(geo);
    var (lat, lng, name) = (p?.lat, p?.lng, p?.label);
    final q = p?.query;
    if (p != null && !p.hasCoords && q != null) {
      final places = PlacesService();
      final r = await places.searchSpoken(q, nearLat: me.latitude, nearLng: me.longitude);
      final d = r.isEmpty
          ? null
          : await places.details(
              r[pickSpoken(q, [for (final s in r) (title: s.title, meters: s.meters)])]);
      (lat, lng, name) = (d?.lat, d?.lng, d?.name);
    }
    if (!mounted) return;
    if (lat == null || lng == null) {
      car.notice(tr('Não encontrei {0}.', [q ?? '']));
      return;
    }
    _carStopType = StopType.waypoint;
    await _carStopAt('$lat,$lng|${name ?? tr('Parada')}');
  }

  /// Carro escolheu a parada ("lat,lng|nome"): entra como a próxima do
  /// caminho; o destino continua o mesmo.
  Future<void> _carStopAt(String arg) async {
    final car = CarService.instance;
    final i = arg.indexOf('|');
    final ll = (i < 0 ? arg : arg.substring(0, i)).split(',');
    final name = i < 0 ? tr('Parada') : arg.substring(i + 1);
    final lat = double.tryParse(ll.first), lng = ll.length > 1 ? double.tryParse(ll[1]) : null;
    if (lat == null || lng == null) return;
    if (_isExpedition) {
      car.toast(tr('No comboio, combine a parada com o líder.'));
      return;
    }
    if (_trip == null || _me == null) {
      car.toast(tr('Inicie uma rota para incluir paradas.'));
      return;
    }
    final type = _carStopType;
    _carStopType = StopType.waypoint;
    await _insertSoloStop(name, lat, lng, type);
    if (!mounted) return;
    car.toast(tr('Parada incluída: {0}.', [name]));
  }

  /// Parada do meio da rota normal, ainda não visitada: dá para cancelar.
  bool _canCancelSoloStop(Stop s) {
    final t = _trip;
    if (_isExpedition || t == null) return false;
    final i = t.stops.indexWhere((x) => x.id == s.id);
    return i > 0 && i < t.stops.length - 1 && !_stopArrived.contains(s.id);
  }

  /// Próxima parada do meio (para "UauGo, cancelar parada").
  Stop? get _nextSoloStop {
    final t = _trip;
    if (t == null) return null;
    for (var i = 1; i < t.stops.length - 1; i++) {
      if (!_stopArrived.contains(t.stops[i].id)) return t.stops[i];
    }
    return null;
  }

  /// Parada esperando o "sim" de "Cancelar a parada X?".
  Stop? _pendingCancelStop;

  /// Tira a parada [s] e recalcula a rota de onde o piloto está.
  Future<void> _removeSoloStop(Stop s) async {
    final trip = _trip, p = _me;
    if (trip == null || p == null) return;
    final rest = [
      for (var i = 1; i < trip.stops.length; i++)
        if (trip.stops[i].id != s.id && !_stopArrived.contains(trip.stops[i].id))
          trip.stops[i]
    ];
    if (rest.isEmpty) return;
    setState(() => _rerouting = true);
    final nt = await TripService.build(
      title: trip.title,
      points: [
        TripPoint(tr('Sua posição'), p.latitude, p.longitude, type: StopType.meet),
        for (final x in rest) TripPoint(x.name, x.lat, x.lng, type: x.type),
      ],
      avoidTolls: trip.plan.avoidTolls,
      avoidHighways: trip.plan.avoidHighways,
      vias: TripService.viasAhead(trip, p.latitude, p.longitude),
      heading: _movingHeading(p),
    );
    if (!mounted) return;
    setState(() => _rerouting = false);
    if (nt == null) {
      _voice.reply(tr('Não consegui tirar a parada. Confira a internet.'));
      CarService.instance.toast(tr('Não consegui tirar a parada. Confira a internet.'));
      return;
    }
    _applyTrip(nt);
    _voice.reply(tr('Parada cancelada: {0}.', [s.name]));
    CarService.instance.toast(tr('Parada cancelada: {0}.', [s.name]));
  }

  /// Paradas que ainda faltam (sem a saída e o destino), para cancelar.
  List<Stop> _cancellableStops() {
    final t = _trip;
    if (t == null || !_canAddSoloStop) return const [];
    return [
      for (var i = 1; i < t.stops.length - 1; i++)
        if (!_stopArrived.contains(t.stops[i].id)) t.stops[i]
    ];
  }

  /// Rota normal em andamento (sozinho): dá para incluir paradas.
  /// Na simulação também (09/11): a simulação passa a seguir a rota nova.
  bool get _canAddSoloStop =>
      !_isExpedition && (_navigating || _sim != null) && _trip != null &&
      !_arrivedAtDestination;

  /// "Só dirigir" (ou já chegou ao destino): dá para traçar uma rota.
  bool get _canStartRoute =>
      !_isExpedition && _sim == null && (_trip == null || _arrivedAtDestination);

  /// Botão "Traçar rota": busca o destino e abre a prévia da rota.
  Future<void> _startRouteBySearch() async {
    final p = _me;
    final picked = await Navigator.of(context).push<PickedPlace>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PlaceSearchPage(
          near: p == null ? null : LatLng(p.latitude, p.longitude),
          title: tr('Para onde?'),
          // Comandos de voz ligados: abre ouvindo, como a lupa das paradas.
          listenFirst: _voiceCmd.enabled.value),
    ));
    if (picked == null || !mounted) return;
    await _openRouteTo(picked.name, picked.lat, picked.lng);
  }

  /// Segurou no mapa ("Só dirigir"): rota até aquele ponto.
  Future<void> _startRouteAt(LatLng pos) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Traçar rota até aqui?')),
        content: Text(tr('Na prévia dá para incluir paradas antes de iniciar.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Traçar rota'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _openRouteTo(tr('Ponto no mapa'), pos.latitude, pos.longitude);
  }

  /// Sai do "Só dirigir" e a tela inicial abre a prévia da rota até o lugar.
  Future<void> _openRouteTo(String name, double lat, double lng) async {
    await _voice.stop();
    if (!mounted) return;
    Navigator.of(context).pop();
    SharedPlaceService.instance.pending.value =
        'geo:$lat,$lng?q=$lat,$lng(${Uri.encodeComponent(name)})';
  }

  /// Botão "Adicionar parada": busca o lugar por nome (perto do piloto).
  Future<void> _addSoloStopBySearch() async {
    final p = _me;
    final picked = await Navigator.of(context).push<PickedPlace>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PlaceSearchPage(
          near: p == null ? null : LatLng(p.latitude, p.longitude),
          title: tr('Parada no caminho'),
          // Comandos de voz ligados: abre ouvindo, como a tela de alertas.
          listenFirst: _voiceCmd.enabled.value),
    ));
    if (picked == null || !mounted) return;
    await _insertSoloStop(picked.name, picked.lat, picked.lng, StopType.waypoint);
  }

  /// Segurou no mapa (rota normal): parada naquele ponto.
  Future<void> _addSoloStopAt(LatLng pos) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Parada aqui')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: tr('Nome (ex.: posto, almoço)')),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim().isEmpty ? tr('Parada') : ctrl.text),
              child: Text(tr('Incluir na rota'))),
        ],
      ),
    );
    if (name == null || !mounted) return;
    await _insertSoloStop(name.trim(), pos.latitude, pos.longitude, StopType.waypoint);
  }

  /// Categoria da última busca (tipo da parada ao incluir).
  String? _lastFindSpoken;

  // ---- Veículo parado no acostamento (opção; alerta para quem vem atrás)
  DateTime? _stoppedSince;
  DateTime _lastFastAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _movingSince;
  String? _myStoppedAlert;

  /// Parado mais de 2 min numa rodovia (via de 80+ km/h, vindo a mais de
  /// 60 km/h, longe de semáforo): publica "veículo parado". Voltou a andar
  /// (10 s): tira o alerta.
  /// Perto (400 m) de uma parada programada da rota ou do comboio, inclusive
  /// a saída e o destino: parar ali é o plano, não um veículo na pista.
  bool _nearPlannedStop(Position p) => [..._stops, ...?_trip?.stops].any((s) =>
      distanceMeters(p.latitude, p.longitude, s.lat, s.lng) < 400);

  void _checkStoppedOnShoulder(Position p) {
    // Automático para todos (segurança de quem vem atrás); o alerta não
    // mostra quem é. "Não avisar" no aviso tira na hora (ex.: parou num posto).
    if (_sim != null) return;
    final now = DateTime.now();
    final v = _speedMs;
    if (v > 16.7) _lastFastAt = now;
    if (v > 5) {
      _stoppedSince = null;
      _movingSince ??= now;
      final id = _myStoppedAlert;
      if (id != null && now.difference(_movingSince!) > const Duration(seconds: 10)) {
        _myStoppedAlert = null;
        if (id != 'pendente' && id != 'removido') _hazardSvc.removeMine(id);
      }
      return;
    }
    _movingSince = null;
    if (v > 1.5) return;
    _stoppedSince ??= now;
    final highway = (_roadLimit?.kmh ?? 0) >= 80;
    if (_myStoppedAlert != null ||
        _nearPlannedStop(p) ||
        AuthService.isAnonymous ||
        !highway ||
        now.difference(_stoppedSince!) < const Duration(minutes: 2) ||
        now.difference(_lastFastAt) > const Duration(minutes: 5) ||
        PoiService.instance.signalNear(p.latitude, p.longitude, meters: 150)) {
      return;
    }
    _myStoppedAlert = 'pendente';
    _hazardSvc
        .report(HazardType.stoppedVehicle, p.latitude, p.longitude, widget.uid,
            heading: _bearing)
        .then((id) {
      _myStoppedAlert = id;
      if (!mounted) return;
      // 01/12: no carro o aviso também aparece (antes só no celular), com o
      // mesmo "Não avisar"; some sozinho junto com o do celular (8 s).
      final car = CarService.instance;
      if (car.connected.value) {
        car.ask('UauGo', tr('Você está parado: quem vem atrás vê "veículo parado".'),
            yes: 'stopped:ok', no: 'stopped:remove', yesLabel: tr('OK'), noLabel: tr('Não avisar'));
        Future.delayed(const Duration(seconds: 8), () {
          if (_myStoppedAlert == id) car.closeAsk();
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('Você está parado: quem vem atrás vê "veículo parado".')),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: tr('Não avisar'),
          onPressed: () {
            _hazardSvc.removeMine(id);
            _myStoppedAlert = 'removido'; // não marca de novo nesta parada
          },
        ),
      ));
    }).catchError((_) {
      _myStoppedAlert = null;
    });
  }

  /// Diálogo "Trocar a rota?" aberto (aceita "sim"/"não" por voz).
  BuildContext? _voiceConfirmCtx;

  /// "UauGo, ir para": ouve o destino (Google) e leva ao "Para onde?" da
  /// tela inicial já pesquisando. Navegando, pergunta antes de trocar a rota.
  Future<void> _voiceGoTo({String? saved}) async {
    if (_isExpedition) {
      _voice.reply(tr('No comboio, o destino segue o roteiro do grupo.'));
      return;
    }
    // "UauGo, ir para casa": local salvo (não precisa da pesquisa por voz).
    if (saved != null) {
      await SavedPlacesService.instance.load();
      final p = SavedPlacesService.instance.get(saved);
      if (!mounted) return;
      if (p == null) {
        _voice.reply(tr('Você ainda não salvou {0}. Salve na tela inicial.', [saved == savedHome ? tr('casa') : tr('o trabalho')]));
        return;
      }
      if (_confirmExit && !await _confirmNewRoute(p.name)) return;
      await _voice.stop();
      if (!mounted) return;
      Navigator.of(context).pop();
      SharedPlaceService.instance
        ..fromVoice = true
        ..pending.value = 'geo:${p.lat},${p.lng}?q=${p.lat},${p.lng}'
            '(${Uri.encodeComponent(p.name)})';
      return;
    }
    if (!_voiceCmd.routeByVoice.value) {
      _voice.reply(tr('Ligue a pesquisa de trajeto por voz nas configurações.'));
      return;
    }
    final text = (await _voiceCmd.recognizeDestination())?.trim();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      if (_voiceCmd.lastDenied) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(VoiceCommandService.deniedMessage)));
        CarService.instance.toast(VoiceCommandService.deniedMessage);
        return;
      }
      _voice.reply(tr('Não entendi o destino.'));
      return;
    }
    await _goToSpoken(text);
  }

  /// Vai ao destino falado: a tela inicial pesquisa e abre a rota (navegando,
  /// pergunta antes de trocar).
  Future<void> _goToSpoken(String text) async {
    if (_isExpedition) {
      _voice.reply(tr('No comboio, o destino segue o roteiro do grupo.'));
      return;
    }
    if (_confirmExit && !await _confirmNewRoute(text)) return;
    await _voice.stop();
    if (!mounted) return;
    Navigator.of(context).pop();
    // A tela inicial pesquisa o destino (como um endereço recebido).
    SharedPlaceService.instance
      ..fromVoice = true
      ..pending.value = text;
  }

  /// "Trocar a rota para X?" (aceita "sim"/"não" por voz).
  Future<bool> _confirmNewRoute(String text) async {
    {
      _voice.reply(tr('Trocar a rota para {0}? Diga sim ou não.', [text]));
      // 23/12: a pergunta só aparecia no celular; no carro não havia onde
      // tocar e o "ir para" ficava parado nela.
      final car = CarService.instance;
      if (car.connected.value) {
        car.ask(tr('Trocar a rota?'),
            tr('Novo destino: "{0}".\nA rota atual será encerrada.', [text]),
            yes: 'newroute:yes',
            no: 'newroute:no',
            yesLabel: tr('Trocar'),
            noLabel: tr('Não'));
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          _voiceConfirmCtx = ctx;
          return AlertDialog(
            title: Text(tr('Trocar a rota?')),
            content: Text(tr('Novo destino: "{0}".\nA rota atual será encerrada.', [text])),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(tr('Não'))),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(tr('Sim, trocar'))),
            ],
          );
        },
      );
      _voiceConfirmCtx = null;
      if (car.connected.value) car.closeAsk();
      return ok == true && mounted;
    }
  }

  /// Opções encontradas ("procurar posto"): nome, distância e "Adicionar".
  Widget _foundCard() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: scheme.surfaceContainerHigh,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: Text(tr('Encontrados {0}', [_isExpedition ? '' : tr('(toque para incluir)')]),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: tr('Fechar'),
                onPressed: () {
                  setState(() => _found = []);
                  CarService.instance.closeAsk();
                },
              ),
            ]),
            for (var i = 0; i < _found.length; i++)
              ListTile(
                dense: true,
                selected: i == _foundIdx,
                contentPadding: EdgeInsets.zero,
                title: Text(_found[i].name,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text([
                        formatDistance(_found[i].meters.round()),
                        if (_found[i].onRoute) tr('no caminho'),
                        if (_found[i].price == 'PRICE_LEVEL_INEXPENSIVE') tr('barato'),
                      ].join(' · ')),
                      if (_found[i].status.known) OpenStatusText(_found[i].status),
                    ]),
                trailing: _isExpedition
                    ? null
                    : FilledButton.tonal(
                        onPressed: () => _addFoundStop(_found[i]),
                        child: Text(tr('Incluir'))),
              ),
          ]),
        ),
      ),
    );
  }

  // ---- Modo carro (Android Auto)

  /// Próxima manobra "de verdade" (pula "Continue para...") e a distância
  /// até ela (pela rota, quando houver).
  /// v2: a visão 3D cabe aqui? (sozinho, primeira pessoa, com rota)
  /// Vale também no comboio (na visão solo): os outros pilotos aparecem na
  /// pista com o veículo de cada um (_feedRiders3d).
  bool get _canShow3d =>
      _view == _MapView.solo && _routeRecs.length >= 2 && !_routeStraight &&
      (_navigating || _sim != null) && _has3d;

  /// Botão do 3D: onde ele já pode abrir e também na expedição com roteiro,
  /// mesmo na visão do comboio ou antes de iniciar a navegação (14/11: o 3D
  /// não aparecia na expedição). O toque passa para a visão solo e inicia.
  bool get _show3dButton =>
      _canShow3d ||
      (_isExpedition && _sim == null && _routeRecs.length >= 2 && _has3d &&
          _nav != null && !_show3d);

  /// Sem internet, mas com o estado baixado: mapa, 3D e rota continuam (27/12).
  bool get _offMap => OfflineMap.active.value != null;
  bool get _has3d => _online3d || _offMap;

  /// O mapa baixado entrou ou saiu (internet, divisa de estado).
  void _onOfflineMap() {
    if (!mounted) return;
    _streets3dKey = null; // minimapa: agora sai do outro arquivo
    setState(() {});
    _sendMode3dToCar();
    if (_has3d) WidgetsBinding.instance.addPostFrameCallback((_) => _feed3d());
  }

  /// Sem internet e sem o estado baixado, o 3D sai. Duas falhas seguidas (30 s) para um
  /// túnel curto não ficar trocando de tela.
  bool _online3d = true;
  int _offlineChecks = 0;
  Timer? _onlineTimer;
  Timer? _routeTrafficTimer;

  bool _onlineBusy = false;
  Future<void> _checkOnline() async {
    if (_onlineBusy) return;
    _onlineBusy = true;
    var ok = false;
    // Pedido de verdade (resposta 204 vazia): só o nome (DNS) o celular
    // responde do próprio cache mesmo sem internet.
    // 29/11: internet lenta (Wi-Fi fraco ou 4G na estrada, ~2,5 s por ida e
    // volta) passava dos 4 s com o HTTPS (várias idas e voltas) e o app dizia
    // "Sem internet" e tirava o 3D sem motivo. Agora HTTP simples (uma ida e
    // volta) e até 9 s para responder.
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 9);
    try {
      final req = await c
          .headUrl(Uri.parse('http://clients3.google.com/generate_204'))
          .timeout(const Duration(seconds: 9));
      final res = await req.close().timeout(const Duration(seconds: 9));
      ok = res.statusCode == 204 || res.statusCode == 200;
      await res.drain<void>();
    } catch (_) {
    } finally {
      c.close(force: true);
    }
    // 01/12: com o celular travado e o Android Auto, o teste acima falhava
    // (rede do app limitada em segundo plano) com o celular online: o app
    // achava que estava sem internet e parava de alimentar o 3D do carro,
    // que ficava travado. Se o próprio Android diz que a rede tem internet,
    // vale como online.
    if (!ok) ok = await CarService.instance.androidOnline() ?? false;
    _onlineBusy = false;
    if (!mounted) return;
    _offlineChecks = ok ? 0 : _offlineChecks + 1;
    final on = ok || _offlineChecks < 2;
    CarService.instance.offline(!on);
    if (on == _online3d) return;
    // Antes de tirar o 3D: há mapa baixado aqui?
    if (!on) await OfflineMap.confirm();
    if (!mounted) return;
    final showing = _show3d;
    setState(() => _online3d = on);
    _sendMode3dToCar();
    // Navegando com o carro: avisa na hora (antes só avisava se precisasse
    // recalcular ou se estivesse no 3D).
    if (!on && _offMap) {
      if (_navigating) _showTrafficBanner(tr('📵 Sem internet: usando o mapa baixado'));
      return;
    }
    if (!on && !showing && _navigating && CarService.instance.connected.value) {
      _showTrafficBanner(tr('📵 Sem internet: siga a rota azul. O mapa volta com a conexão.'));
    }
    if (on) {
      _sim3dSig = ''; // página nova: manda a rota de novo
      WidgetsBinding.instance.addPostFrameCallback((_) => _feed3d());
    } else if (showing) {
      _showTrafficBanner(tr('📵 Sem internet: voltei para o mapa. O 3D volta com a conexão.'));
      if (_me case final p?) _updateCamera(p, force: true);
    }
  }

  /// v2: escolha da visão (3D sempre / mapa / mapa + 3D nas saídas).
  Future<void> _chooseMode3d() async {
    final m = await showModalBottomSheet<_Mode3d>(
      context: context,
      builder: (ctx) => SafeArea(
        // Deitado a tela é baixa: a lista precisa rolar.
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text(tr('Visão da navegação'), style: Theme.of(ctx).textTheme.titleMedium),
              subtitle: Text(tr('Sem internet, o 3D funciona nos estados baixados.')),
            ),
            for (final x in _Mode3d.shown)
              ListTile(
                leading: Icon(x.icon),
                title: Text(x.label),
                subtitle: Text(x.hint),
                trailing: x == _mode3d ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, x),
              ),
          ]),
        ),
      ),
    );
    if (m != null && mounted) _setMode3d(m);
  }

  void _sendMode3dToCar() => CarService.instance.mode3d(switch (_mode3d) {
        _ when !_has3d => 0,
        _Mode3d.map => 0,
        _Mode3d.exits => 1,
        _Mode3d.always => 2,
      });

  void _setMode3d(_Mode3d m, {bool save = true}) {
    setState(() => _mode3d = m);
    _sendMode3dToCar();
    _manual3dUntil = DateTime(0);
    if (save) SharedPreferences.getInstance().then((p) => p.setString('mode3d', m.name));
    switch (m) {
      case _Mode3d.always:
        _set3d(true);
      case _Mode3d.map:
        _set3d(false);
      case _Mode3d.exits:
        final p = _me;
        _set3d(p != null && _nearExit(p));
    }
  }

  /// Modo "nas saídas": 3D de 400 m antes até 400 m depois da manobra.
  static const _exit3dMeters = 400.0;

  /// Última saída/rotatória em que entrou no 3D: ponto e posição na rota.
  (double, double)? _exit3dPoint;
  double? _exit3dAlong;

  /// Dentro da faixa de 400 m antes ou depois de saída, bifurcação ou
  /// rotatória? Depois de passar, conta pela rota (ou em linha reta, se
  /// saiu dela).
  bool _nearExit(Position p) {
    if (!_navigating && _sim == null) return false;
    final nav = _nav;
    final ra = _riderAlong;
    if (nav != null && !nav.finished) {
      // Olha as próximas manobras (não só a primeira): às vezes vem um
      // "continue"/"siga" curto antes da saída.
      for (var i = nav.nextIndex; i < nav.steps.length && i < nav.nextIndex + 4; i++) {
        final s = nav.steps[i];
        final d = (ra != null ? nav.routeDistanceTo(i, ra) : null) ??
            distanceMeters(p.latitude, p.longitude, s.lat, s.lng);
        if (d > _exit3dMeters) break;
        if (_isExitStep(s)) {
          _exit3dPoint = (s.lat, s.lng);
          _exit3dAlong = ra == null ? null : ra + d;
          return true;
        }
      }
    }
    final pt = _exit3dPoint;
    if (pt == null) return false;
    final a = _exit3dAlong;
    final inside = ra != null && a != null
        ? ra <= a + _exit3dMeters
        : distanceMeters(p.latitude, p.longitude, pt.$1, pt.$2) <= _exit3dMeters;
    if (!inside) {
      _exit3dPoint = null;
      _exit3dAlong = null;
    }
    return inside;
  }

  /// Saída, rampa, bifurcação ou "mantenha-se" (Google em português ou
  /// inglês: o texto segue o idioma do app). Curva leve em via rápida
  /// (acima de 50 km/h) também costuma ser uma saída.
  bool _isExitStep(NavStep s) {
    final m = s.maneuver;
    // Retorno também: a alça do retorno é tão confusa quanto uma saída.
    if (RegExp('ramp|fork|keep|roundabout|uturn').hasMatch(m)) return true;
    if (m.startsWith('turn-slight') && _speedMs > 14) return true;
    return RegExp(
            r'sa[íi]da|bifurca|rotat[óo]ria|retorno|mantenha-se|pegue a rampa|pegue o acesso|'
            r'\bexit\b|\bfork\b|\bkeep (left|right)\b|take the ramp|slip road|roundabout',
            caseSensitive: false)
        .hasMatch(s.text);
  }

  /// Modo "nas saídas": entra no 3D perto de saídas e volta ao mapa depois.
  void _autoExit3d(Position p) {
    if (_mode3d != _Mode3d.exits || DateTime.now().isBefore(_manual3dUntil)) return;
    final want = _nearExit(p);
    if (want == _show3d) return;
    // Sem piscar: fica no 3D pelo menos 8 s e no mapa pelo menos 4 s
    // (saídas próximas ligavam e desligavam a cada 2-3 s, testes em SP).
    final since = DateTime.now().difference(_exit3dToggledAt);
    if (since < (want ? const Duration(seconds: 4) : const Duration(seconds: 8))) {
      return;
    }
    _exit3dToggledAt = DateTime.now();
    _set3d(want);
  }

  DateTime _exit3dToggledAt = DateTime.fromMillisecondsSinceEpoch(0);


  /// v2: painel do 3D (no lugar do velocímetro e da faixa da próxima curva).
  void _feedHud3d() {
    final p = _me;
    final kmh = p == null ? null : _speedMs * 3.6;
    final level = kmh == null
        ? SpeedLevel.normal
        : SpeedAlerter.level(kmh, _roadLimit, _speedSvc.settings.value.personalMax);
    final turn = p != null && (_sim != null ? _simStarted : _navigating) ? _upcomingTurn(p) : null;
    final nav = _nav;
    final last = turn != null && nav != null && identical(turn.step, nav.steps.last);
    String? eta, rem;
    final w = _walker, trip = _trip;
    if (w != null && trip != null) {
      final left = p == null ? w.length : _leftOn(w, p);
      rem = formatDistance(left.round());
      // Também na simulação (17/11: "--:--" no 3D do carro, enquanto o mapa
      // do carro mostrava a chegada).
      final secs = (left / (_etaSpeed ?? trip.averageSpeed)).round();
      eta = formatTime(DateTime.now().add(Duration(seconds: secs)));
    }
    _sim3d.hud({
      'kmh': kmh?.round(),
      'lim': _roadLimit?.kmh,
      'over': level != SpeedLevel.normal,
      if (turn != null) ...{
        'm': turn.step.maneuver,
        'd': turn.meters.round(),
        't': turn.step.text,
        'last': last,
      },
      'eta': eta,
      'rem': rem,
    });
  }

  // v2: botões que o painel do 3D não pode cobrir (medidos na tela).
  final _kTopBanners = GlobalKey();
  final _kTurnRow = GlobalKey();
  final _kWeb3d = GlobalKey(), _kLeftCol = GlobalKey(), _kRightCol = GlobalKey();
  final _kBottomLeft = GlobalKey(), _kSimBar = GlobalKey(), _kCarRow = GlobalKey();
  // Velocímetro deitado (à direita): o minimapa fica logo acima dele.
  final _kSpeedo = GlobalKey();

  /// Botão quadrado do 3D deitado, no visual do Android Auto (56, cantos 14).
  /// v2: posição do painel do 3D em função dos outros botões: entre a coluna
  /// da esquerda e a da direita, e acima do que estiver embaixo (alerta,
  /// câmera, controles da simulação). Se os botões mudarem de lugar ou de
  /// tamanho, o painel acompanha.
  void _layoutHud3d() {
    if (!mounted || !_hud3d) return;
    Rect? rect(GlobalKey k) {
      final b = k.currentContext?.findRenderObject();
      if (b is! RenderBox || !b.attached || !b.hasSize) return null;
      final r = b.localToGlobal(Offset.zero) & b.size;
      // Coluna vazia (deitado, sem o velocímetro) mede NaN: ignorar (05/12).
      return r.left.isFinite && r.top.isFinite && r.right.isFinite && r.bottom.isFinite ? r : null;
    }
    final web = rect(_kWeb3d);
    if (web == null) return;
    final lc = rect(_kLeftCol), rc = rect(_kRightCol);
    // Sempre entre as colunas (nunca por baixo delas): se o espaço for
    // pequeno, a página compacta o painel para caber.
    final left = (lc != null ? lc.right : web.left) + 6;
    var right = (rc != null ? rc.left : web.right) - 6;
    // O mais alto dos botões de baixo que ficam na faixa do painel.
    var top = web.bottom - 8;
    for (final k in [_kBottomLeft, _kSimBar]) {
      final r = rect(k);
      if (r == null || r.right <= left || r.left >= right) continue;
      // Celular deitado: cabe AO LADO do alerta/radar, embaixo. Subir por
      // cima deles deixava o velocímetro no meio da tela (06/11).
      if (k == _kBottomLeft && r.left - 6 - left >= 300) {
        right = min(right, r.left - 6);
        continue;
      }
      top = min(top, r.top);
    }
    // Avisos do app no topo: o minimapa e a frase do 3D descem para baixo.
    final tb = rect(_kTopBanners);
    var topUsed = tb == null || tb.height < 4 ? 0.0 : tb.bottom - web.top;
    // Cartão verde da manobra (05/12): o minimapa desce para baixo dele.
    final tr0 = rect(_kTurnRow);
    if (tr0 != null) topUsed = max(topUsed, tr0.bottom - web.top);
    // A faixa ocupada no topo vai de ponta a ponta com o cartão verde.
    final topL = tr0 != null ? tr0.left : tb?.left;
    final topR = tr0 != null ? tr0.right : tb?.right;
    // Deitado (linha de botões do carro): Chegada entre o velocímetro e os
    // botões, manobra esticada logo acima deles (igual ao Android Auto).
    final sp = MediaQuery.of(context).orientation == Orientation.landscape && tr0 != null
        ? rect(_kSpeedo)
        : null;
    final row = rect(_kCarRow);
    Map<String, int>? car;
    if (row != null && lc != null) {
      car = {
        'sr': (lc.right - web.left).round(),
        'bl': (row.left - web.left).round(),
        'bw': row.width.round(),
        'bb': (web.bottom - row.bottom).round(),
        'bt': (web.bottom - row.top).round(),
      };
    }
    _sim3d.layout(
      top: max(0.0, topUsed),
      topLeft: topL == null ? null : topL - web.left,
      topRight: topR == null ? null : topR - web.left,
      left: left - web.left,
      right: web.right - right,
      bottom: web.bottom - top + 8,
      car: car,
      // Barra do Android por cima da base da página: o guidão/capô fica
      // logo acima dela (23/11).
      inset: MediaQuery.viewPaddingOf(context).bottom,
      // Deitado navegando (05/12): o minimapa vai à direita, ao lado da
      // coluna de botões, como no Android Auto (à esquerda ficava em cima do
      // velocímetro e da estrada).
      miniRight: tr0 != null && rc != null &&
              MediaQuery.of(context).orientation == Orientation.landscape
          ? web.right - rc.left + 8
          : null,
      // Logo abaixo do cartão verde (e da engrenagem), mesmo com aviso.
      // Com o velocímetro no canto, o minimapa fica fora do cartão verde:
      // pode subir até logo abaixo da engrenagem.
      miniTop: tr0 == null
          ? null
          : sp != null && _sim == null
              ? MediaQuery.viewPaddingOf(context).top + 8 + 44 + 8 - web.top
              : tr0.bottom - web.top + 8,
      // 05/12: centrado logo acima do velocímetro (deitado).
      miniCenter: sp == null ? null : sp.center.dx - web.left,
      miniBottom: sp == null ? null : sp.top - web.top - 6,
    );
  }

  /// v2: rodovias reais (faixas e saídas) em volta do piloto, a cada 1 km.
  (double, double)? _roads3dAt;
  String _roads3dSig = '';
  bool _roads3dBusy = false;
  void _feedRoads3d() {
    final p = _me;
    if (p == null) return;
    ViasService.instance.ensure(p.latitude, p.longitude);
    final at = _roads3dAt;
    final moved = at == null ||
        distanceMeters(at.$1, at.$2, p.latitude, p.longitude) > 1000;
    if ((!moved && _roads3dSig == _sim3dSig) || _roads3dBusy) return;
    _roads3dBusy = true;
    final sig = _sim3dSig;
    ViasService.instance.nearJson(p.latitude, p.longitude, 2200).then((json) {
      _roads3dBusy = false;
      // null: ainda baixando (ou fora dos estados com pacote).
      if (json == null || !mounted) return;
      _roads3dAt = (p.latitude, p.longitude);
      _roads3dSig = sig;
      _sim3d.roads(json);
    }, onError: (_) { _roads3dBusy = false; });
  }

  /// Minimapa (o mesmo mapa da tela grande): os 9 quadrados em volta; troca
  /// quando o piloto muda de quadrado (cada um tem ~2,2 km).
  String? _streets3dKey;
  bool _streets3dBusy = false;
  void _feedStreets3d() {
    final p = _me;
    if (p == null || _streets3dBusy) return;
    final key = MiniMapService.keyOf(p.latitude, p.longitude);
    if (key == _streets3dKey) return;
    _streets3dBusy = true;
    MiniMapService.instance.nearJson(p.latitude, p.longitude).then((json) {
      _streets3dBusy = false;
      if (!mounted || json == null) return;
      _streets3dKey = key;
      _sim3d.streets(json);
    }, onError: (_) { _streets3dBusy = false; });
  }

  /// v2: o painel do 3D substitui o velocímetro e a faixa da próxima curva.
  bool get _hud3d =>
      _show3d && _canShow3d &&
      !(CarService.instance.connected.value && AppSettings.instance.lightMode);

  /// Página do 3D montada: aparecendo, ou no modo "3D nas saídas" a viagem
  /// toda (escondida, transparente e parada). No Galaxy A14 a página leva 8
  /// a 21 s para carregar: abrir só na saída deixava a tela vazia ou a saída
  /// passava sem 3D (bateria de testes em SP, 06/11). Economia de memória:
  /// só abre na hora.
  bool get _mount3d =>
      _canShow3d &&
      !(CarService.instance.connected.value && AppSettings.instance.lightMode) &&
      (_show3d || _recent3d() ||
          (_mode3d == _Mode3d.exits &&
              (!AppSettings.instance.lightMode || _exitSoon())));

  /// 29/11: voltou ao mapa há menos de 1 min: a página do 3D continua
  /// montada (escondida e parada). Tocar de novo no 3D aparece na hora; antes
  /// cada toque criava uma página nova (8 a 30 s no Galaxy A14) e várias
  /// seguidas acabavam a memória do app.
  DateTime _last3dOn = DateTime.fromMillisecondsSinceEpoch(0);
  bool _recent3d() {
    if (_show3d) _last3dOn = DateTime.now();
    return DateTime.now().difference(_last3dOn) < const Duration(minutes: 1);
  }

  /// Celular com pouca memória: monta o 3D só perto das saídas — 1,5 km ou
  /// 90 s antes (o que for maior) e até 2 min depois de ter aparecido.
  DateTime _last3dShown = DateTime.fromMillisecondsSinceEpoch(0);
  bool _exitSoon() {
    if (_show3d) _last3dShown = DateTime.now();
    if (DateTime.now().difference(_last3dShown) < const Duration(minutes: 2)) {
      return true;
    }
    final nav = _nav, ra = _riderAlong;
    if (nav == null || nav.finished || ra == null) return false;
    final reach = max(1500.0, _speedMs * 90);
    for (var i = nav.nextIndex; i < nav.steps.length && i < nav.nextIndex + 6; i++) {
      final d = nav.routeDistanceTo(i, ra);
      if (d == null || d > reach) break;
      if (_isExitStep(nav.steps[i])) return true;
    }
    return false;
  }

  /// v2: liga/desliga a visão 3D. Voltando ao mapa, ele já vem acompanhando.
  void _set3d(bool on) {
    if (on == _show3d) return;
    final wasMounted = _mount3d;
    if (!on) _last3dOn = DateTime.now(); // continua montada por 1 min
    setState(() {
      _show3d = on;
      _follow = true;
      if (!on) _zoomOffset = 0;
    });
    _sim3d.visible(on);
    if (on) {
      // Página nova (não estava montada): manda a rota de novo.
      if (!wasMounted) _sim3dSig = '';
      WidgetsBinding.instance.addPostFrameCallback((_) => _feed3d());
    } else if (_me case final p?) {
      _updateCamera(p, force: true);
    }
  }

  bool _off3d = false;
  int _off3dCount = 0;

  /// A barra da simulação pulou de lugar (para frente ou para trás): recomeça
  /// a posição na rota, as manobras e o estado de "fora da rota".
  /// Arrastando a barra da simulação (sem avisos até soltar).
  bool _simSeeking = false;

  /// Tira as faixas de radar/pedágio do ponto antigo (pulo na simulação).
  void _clearAlertBanners() => setState(() {
        _radarBanner = null;
        _activeRadar = null;
        _activeRadarLast = null;
        _radarPill = null;
      });

  /// Depois de pular na simulação: o que ficou para trás conta como passado
  /// (paradas visitadas, "metade do trajeto" já dita), para não falar tudo
  /// de uma vez no ponto novo.
  void _markPassedAfterJump() {
    final w = _walker, p = _me;
    if (w == null || p == null) return;
    final pr = w.project(p.latitude, p.longitude);
    if (pr.offset > 250) return;
    if (pr.along >= w.length / 2) _halfwaySaid = true;
    for (var i = 0; i < _stops.length - 1; i++) {
      final a = _stopAlong(i);
      if (a != null && a < pr.along - 50) {
        _stopArrived.add(_stops[i].id);
        _stopNearAnnounced.add(_stops[i].id);
      }
    }
  }

  void _afterSimJump() {
    _proj = null;
    _riderAlong = null;
    _navSynced = false;
    _offRoute = false;
    _offRouteCount = 0;
    _off3d = false;
    _off3dCount = 0;
    _roads3dAt = null;
    _exit3dPoint = null;
    _exit3dAlong = null;
  }

  /// v2: a cena 3D solta da rota e segue o GPS? Só com 3 leituras seguidas,
  /// longe da rota (conforme a precisão do GPS) e indo para outra direção
  /// (ou bem longe dela). Sem internet o GPS piora e "pula": uma leitura
  /// ruim não pode tirar a cena da rota.
  bool _isOff3d(({double along, double offset, double bearing}) pr, Position? me) {
    if (me == null) return _off3d;
    final acc = me.accuracy;
    if (_off3d) {
      if (pr.offset < max(15.0, acc)) {
        _off3d = false;
        _off3dCount = 0;
      }
      return _off3d;
    }
    // Rotatória/curva perto: a linha da rota corta a rotatória e o rumo muda
    // a cada segundo; a cena soltava da rota, seguia o GPS e voltava, "indo e
    // voltando" (05/11). Ali só solta bem longe e depois de mais leituras.
    final curve = (_nav?.steps ?? const <NavStep>[]).any((st) =>
        st.maneuver.isNotEmpty &&
        distanceMeters(me.latitude, me.longitude, st.lat, st.lng) < 150);
    final far = pr.offset > (curve ? max(45.0, acc * 2) : max(18.0, acc * 1.5));
    final turned = _speedMs > 2 &&
        angleDiff(me.heading >= 0 ? me.heading : _bearing, pr.bearing) > 30;
    _off3dCount = far && (turned || pr.offset > max(60.0, acc * 2.5)) ? _off3dCount + 1 : 0;
    if (_off3dCount >= (curve ? 5 : 3)) _off3d = true;
    return _off3d;
  }

  /// v2: mantém a visão 3D com a rota, as manobras e a posição atuais.
  void _feed3d() {
    final car = CarService.instance.connected.value;
    if (!_canShow3d || (!_show3d && !car && !_mount3d)) return;
    _sim3d.visible(_show3d);
    final steps = _nav?.steps ?? const <NavStep>[];
    final pr = _proj;
    final w = _walker;
    // Rota longa: só um trecho vai para a página (2 km atrás a 60 km à
    // frente). Com a rota inteira (expedição de 6.837 km, 17/11) a página
    // travava no Galaxy A14, o Android fechava processos por memória e o
    // app caía para o mapa com "Sem internet".
    final along = pr?.along ?? 0;
    var from = 0, to = _routeRecs.length;
    var base = 0.0;
    if (w != null && w.length > _win3dLimit && w.cumulative.length == _routeRecs.length) {
      final cum = w.cumulative;
      if (_win3dTo <= _win3dFrom ||
          along < _win3dStart + 500 ||
          along > _win3dEnd - 15000 ||
          !identical(_win3dWalker, w)) {
        final a = max(0.0, along - 2000), b = along + 60000;
        var i = 0;
        while (i < cum.length - 1 && cum[i + 1] < a) {
          i++;
        }
        var j = i + 1;
        while (j < cum.length - 1 && cum[j] < b) {
          j++;
        }
        _win3dFrom = i;
        _win3dTo = j + 1;
        _win3dStart = cum[i];
        _win3dEnd = cum[j];
        _win3dWalker = w;
      }
      from = _win3dFrom;
      to = _win3dTo;
      base = _win3dStart;
    } else {
      _win3dFrom = _win3dTo = 0;
    }
    final partial = from > 0 || to < _routeRecs.length;
    final sig = '$_routeSig|${steps.length}|$from|$to';
    if (sig != _sim3dSig) {
      _sim3dSig = sig;
      final pts = partial ? _routeRecs.sublist(from, to) : _routeRecs;
      // Só as manobras do trecho (a página procura cada uma na linha).
      final st = !partial
          ? steps
          : [
              for (final s in steps)
                if (_win3dWalker != null &&
                    () {
                      final d = _win3dWalker!.project(s.lat, s.lng).along;
                      return d >= _win3dStart - 50 && d <= _win3dEnd + 50;
                    }())
                  s
            ];
      // Trecho que não chega ao destino: sem o pin de chegada no fim.
      _sim3d.route(pts, st, _trip?.title ?? '', partialEnd: to < _routeRecs.length);
    }
    _sim3d.dark(_darkMap);
    // Primeira pessoa (23/11): guidão na moto, capô no carro, cabine no
    // caminhão/ônibus, conforme "Meu veículo".
    // 28/11: ou o veículo na estrada, câmera atrás (escolha em "Meu veículo").
    _sim3d.vehicle(_cockpitKind(_myBike.style),
        view: AppSettings.instance.view3d.value,
        model: _vehicle3d(_myBike.style),
        color: _myBike.color);
    _feedMeSprite3d();
    if (pr != null) {
      final me = _me;
      _sim3d.update(max(0.0, pr.along - base), _speedMs, _isOff3d(pr, me),
          lat: me?.latitude, lng: me?.longitude, heading: _bearing);
    }
    _feedHud3d();
    _feedRoads3d();
    _feedStreets3d();
    _feedRiders3d();
    final me = _me;
    if (me != null && DateTime.now().difference(_alerts3dAt).inSeconds >= 4) {
      _alerts3dAt = DateTime.now();
      _sim3d.alerts(_withRouteAlong(_alertsFor3d(me)));
    }
  }

  /// Navegando: cada alerta leva a distância PELA ROTA (al), medida como a
  /// da faixa com a contagem. No 3D o objeto fica no "0 m" da faixa (14/11:
  /// radar, pedágio e lombada apareciam antes do ponto real).
  List<Map<String, Object?>> _withRouteAlong(List<Map<String, Object?>> list) {
    final w = _walker;
    if (w == null || (!_navigating && _sim == null)) return list;
    for (final a in list) {
      final la = a['la'], lo = a['lo'];
      if (la is! double || lo is! double) continue;
      final q = w.project(la, lo);
      if (q.offset <= 60) a['al'] = q.along.roundToDouble();
    }
    return list;
  }

  /// v2: o que vira objeto na pista 3D (a página só mostra o que cai na rota).
  List<Map<String, Object?>> _alertsFor3d(Position p) => [
        // Só os radares que o app também avisa: com limite ou sentido e na
        // pista da rota (não na marginal/alça ao lado). Antes o 3D mostrava
        // radar de 40 que não existia na pista (05/11).
        for (final r in _radarMarkers.take(40))
          if (!r.unverified && (_walker == null || _radarOnRouteRoad(r, _walker!)))
          {
            'la': r.lat,
            'lo': r.lng,
            'k': switch (r.kind) {
              RadarKind.fixed => 'radar',
              RadarKind.section => 'radarAvg',
              RadarKind.redLight => 'radarRed',
            },
            'lim': r.limit,
            'dir': r.direction,
          },
        for (final q in PoiService.instance.near(p.latitude, p.longitude, 3000))
          if (sameDirection(q.heading, _bearing, _speedMs))
          {
            'la': q.lat,
            'lo': q.lng,
            'k': switch (q.kind) {
              PoiKind.bump => 'bump',
              PoiKind.policePost => 'post',
              PoiKind.toll => 'toll',
              PoiKind.tollMotoFree => 'tollMoto',
            },
          },
        for (final h in _activeHazards)
          if (distanceMeters(p.latitude, p.longitude, h.lat, h.lng) < 5000 &&
              _sameSide(p, h))
            {
              'la': h.lat,
              'lo': h.lng,
              'k': switch (h.type) {
                HazardType.radar => 'mradar',
                HazardType.fixedRadar => 'radar',
                _ => h.type.name,
              },
              'e': h.type.emoji,
              'n': h.type.label,
            },
        for (final q in _signalMarkers.take(40)) {'la': q.$1, 'lo': q.$2, 'k': 'signal'},
      ];

  ({NavStep step, double meters})? _upcomingTurn(Position p) {
    final nav = _nav;
    if (nav == null || nav.finished) return null;
    var i = nav.nextIndex;
    while (i < nav.steps.length - 1 && nav.steps[i].isSilent) {
      i++;
    }
    final s = nav.steps[i];
    final ra = _riderAlong;
    final d = (ra != null ? nav.routeDistanceTo(i, ra) : null) ??
        distanceMeters(p.latitude, p.longitude, s.lat, s.lng);
    return (step: s, meters: d);
  }

  /// A imagem do veículo no carro é a mesma do celular (foto ou ícone).
  String _carBikeSig = '';
  /// Ícones dos colegas para o carro (08/12): o mesmo desenho do celular
  /// (foto, ou carro/moto na cor salva, com o nome), só quando mudam.
  String _carMemberIconsSig = '';
  int _carMemberIconsGen = 0;
  void _sendMemberIconsToCar() {
    final list = [
      for (final m in _members)
        if (m.uid != widget.uid) m
    ];
    final sig = list.map((m) => '${m.name}|${m.bike.cacheKey}').join(';');
    if (sig == _carMemberIconsSig) return;
    _carMemberIconsSig = sig;
    // 08/12: um desenho antigo (ex.: veículo padrão antes do salvo chegar)
    // que termina depois do novo não pode sobrescrever o certo.
    final gen = ++_carMemberIconsGen;
    () async {
      final out = <String, Uint8List>{};
      for (final m in list) {
        try {
          // 15/12: veículo do colega do tamanho do nosso (saía gigante no
          // Android Auto); o carro ajusta pelo tamanho P/M/G escolhido.
          out[m.name] = await bikeMarkerPng(
              name: m.name,
              bike: m.bike,
              scale: Platform.isIOS ? 1 : 0.5,
              spriteFrac: 0.55);
        } catch (_) {}
      }
      if (gen != _carMemberIconsGen) return;
      CarService.instance.memberIcons(out);
    }();
  }

  void _sendVehicleToCar() {
    final sig = _myBike.cacheKey;
    if (sig == _carBikeSig) return;
    _carBikeSig = sig;
    CarService.instance.sendVehicle(_myBike);
  }

  /// Pins da tela do carro: radares (1 fixo, 2 média, 3 sinal) e postos
  /// policiais (4), como no celular.
  void _sendPoisToCar() {
    if (!CarService.instance.connected.value) return;
    // Com rota: só os radares à frente, na via e no sentido dela (a mesma
    // regra dos avisos). Sem rota, os mais próximos.
    final w = _walker, pr = _proj;
    final byRoute = w != null && pr != null && pr.offset < 60 &&
        (_navigating || _sim != null) && !_offRoute;
    final radars = byRoute
        ? _radarMarkers.where((r) =>
            radarAheadOnRoute(r,
                    project: w.project, riderAlong: pr.along, range: 10000) !=
                null &&
            _radarOnRouteRoad(r, w))
        : _radarMarkers.take(40);
    CarService.instance.pois([
      for (final r in radars)
        (r.lat, r.lng, switch (r.kind) {
          RadarKind.fixed => 1,
          RadarKind.section => 2,
          RadarKind.redLight => 3,
        }),
      for (final q in _policeMarkers.take(20)) (q.lat, q.lng, 4),
      for (final c in _chargers.take(25)) (c.lat, c.lng, 5),
    ]);
  }

  /// Aviso curto na faixa do grupo do carro (pedidos e confirmações).
  void _noteToCar(String text) {
    _carNote = text;
    _carNoteUntil = DateTime.now().add(const Duration(seconds: 15));
    _sendGroupToCar();
  }

  String? _carNote;
  DateTime _carNoteUntil = DateTime(0);

  /// Expedição na tela do carro: botões do grupo e a faixa (o que importa
  /// mais vem primeiro: meu SOS, SOS de outro piloto, pedido a confirmar).
  void _sendGroupToCar() {
    if (!CarService.instance.connected.value) return;
    final car = CarService.instance;
    if (!_isExpedition) return car.group(on: false);
    final mine = _alerts.where((a) => a.uid == widget.uid).firstOrNull;
    if (mine != null) {
      return car.group(on: true, urgent: true, action: 'sosCancel:${mine.id}',
          text: tr('🚨 SOS enviado · toque para cancelar'));
    }
    final other = _alerts.firstOrNull;
    if (other != null) {
      return car.group(on: true, urgent: true,
          text: tr('🚨 SOS: {0}{1}', [other.name, _dist(other.lat, other.lng)]));
    }
    final ack = _pendingAck;
    if (ack != null) {
      return car.group(on: true, action: 'ack:${ack.id}',
          text: tr('{0} {1} · toque para confirmar',
              [ack.kind.emoji, groupRequestSpeech(ack.name, ack.kind)]));
    }
    final note = DateTime.now().isBefore(_carNoteUntil) ? _carNote : null;
    car.group(on: true, text: note);
  }

  /// Alertas da comunidade na tela do carro: os mais perto, com os do piloto
  /// marcados (ele pode remover lá).
  void _sendHazardsToCar() {
    if (!CarService.instance.connected.value) return;
    final list = [..._activeHazards];
    final p = _me;
    if (p != null) {
      double d(Hazard h) => Geolocator.distanceBetween(
          p.latitude, p.longitude, h.lat, h.lng);
      list.sort((a, b) => d(a).compareTo(d(b)));
    }
    CarService.instance.hazards([
      for (final h in list.take(30))
        (h.id, h.lat, h.lng, h.type.emoji, h.type.label, h.createdBy == widget.uid),
    ]);
  }

  /// Manda para a tela do carro a manobra, a chegada, o radar e a posição.
  void _sendToCar(Position p) {
    if (_sim == null) EmergencyService.instance.update(p.latitude, p.longitude);
    // Próximos passos: a lista lateral do celular deitado (23/11) usa os
    // mesmos dados, então atualiza sempre, com ou sem o carro.
    _publishUpcoming(p);
    if (!CarService.instance.connected.value) return;
    final ec = AppSettings.instance.emergencyContact.value;
    CarService.instance.emergency(ec?.$1, _sosPhone(ec?.$2));
    _sendVehicleToCar();
    _sendGroupToCar();
    final turn = _navigating || _sim != null ? _upcomingTurn(p) : null;
    final w = _walker;
    final left = w == null ? 0.0 : _leftOn(w, p);
    final speed = _etaSpeed ?? _trip?.averageSpeed ?? 16.7;
    final pill = _radarPill;
    if (_isExpedition) _sendMemberIconsToCar();
    if (_isExpedition) {
      CarService.instance.members([
        for (final m in _members)
          if (m.hasLocation && m.uid != widget.uid)
            () {
              final q = _memberPos(m);
              return (m.name, q.latitude, q.longitude, m.bike.color, m.isStale);
            }(),
      ]);
    }
    // Na rota: o carro mostra o veículo EM CIMA da rota (como o celular).
    // O GPS cru com sinal ruim deixava o ícone ao lado da estrada no carro,
    // fora da linha azul (foto do testador na SP-305, 14/11).
    // Posição e sentido do road snapping: valem com o celular em segundo
    // plano (no carro o celular fica na tela "use a tela do carro" e o
    // sentido da câmera do celular não mudava: o carro andava "de
    // ponta-cabeça", com o norte fixo para cima — painel, 16/11).
    final shown = _snapper.display;
    final pr = _proj;
    final snapAlong =
        shown != null && w != null && identical(_snapper.route, w) ? shown.along : null;
    final onRoute = (_navigating || _sim != null) && w != null && !_offRoute &&
        (snapAlong != null || (pr != null && pr.offset <= 50));
    final at = !onRoute ? null : w.at(snapAlong ?? pr!.along);
    // Linha do carro detalhada perto do veículo (anda junto com ele).
    if (onRoute) CarService.instance.routeAt(snapAlong ?? pr!.along);
    CarService.instance.update(
      convoy: _isExpedition && _view == _MapView.convoy,
      watchGroup: _watchesGroup,
      miniMap: _miniMapOn,
      lat: at?.lat ?? shown?.lat ?? p.latitude,
      lng: at?.lng ?? shown?.lng ?? p.longitude,
      // Parado, o road snapping mantém o último sentido (não volta ao norte).
      bearing: shown?.bearing ?? _bearing,
      speedKmh: (_speedMs * 3.6).round(),
      limitKmh: _roadLimit?.kmh ?? 0,
      // 24/11: velocímetro vermelho e faixa do radar piscando no carro,
      // com o mesmo critério do celular.
      speedOver: SpeedAlerter.level(_speedMs * 3.6, _roadLimit,
              _speedSvc.settings.value.personalMax) !=
          SpeedLevel.normal,
      radarOver: _blinkTimer != null,
      dark: _darkMap,
      text: turn?.step.text,
      maneuver: turn?.step.maneuver ?? '',
      meters: turn?.meters ?? 0,
      remainingM: left,
      nextStop: _nextStopParts(),
      eta: DateTime.now().add(Duration(seconds: (left / speed).round())),
      // A faixa do radar já leva a distância: sem pílula repetida.
      // 01/12: sem radar, a velocidade reduzida à frente (igual ao celular).
      alert: pill == null || _bannerRadar != null
          ? (_bannerRadar == null && _reducedAhead != null
              ? tr('↓ {0} em {1} m', [_reducedAhead!.$1, _reducedAhead!.$2])
              : null)
          : tr('{0} {1}{2}em {3} m', [pill.emoji, pill.kmh ?? '', pill.kmh != null ? ' ' : '', pill.m]),
      // Faixa amarela (igual à do celular): radar/polícia/perigo à frente.
      banner: _radarBanner != null
          ? '${_radarBanner!.emoji} ${_radarBanner!.text}'
              // 12/12 (Ricardo): a placa do carro sempre com a distância.
              '${_bannerRadar != null ? ' · ${_bannerRadar!.m} m' : _carDist(_radarBanner!.at)}'
          : (_shownHazard != null
              ? '${_shownHazard!.type.emoji} ${_shownHazard!.type.label} a '
                  '${_dist(_shownHazard!.lat, _shownHazard!.lng).replaceFirst(' · ', '')}'
              // 01/12: "Recalculando a rota..." também no carro.
              : (_rerouting ? '🔄 ${tr('Recalculando a rota...')}' : null)),
      vehicle: _myBike.style.isMoto ? '🏍️' : (_myBike.style.isHeavy ? '🚚' : '🚗'),
      onRoute: onRoute,
    );
  }

  /// Carro conectou (ou reconectou): reenvia a rota e os pins.
  /// "Continuar a rota?" aberta no carro, esperando a resposta.
  bool _askingResume = false;

  /// O carro parou a navegação sozinho (desligou ao descer no posto, outro
  /// app...): a rota fica guardada e o celular pergunta ao voltar.
  bool _carPaused = false;

  /// Voltou ao carro com uma rota em andamento: "Continuar a rota?" na tela
  /// do carro (testador perdeu a rota ao descer para abastecer, 12/11).
  void _askResumeOnCar() {
    final trip = _trip;
    if (trip == null || _isExpedition || _sim != null || _arrivedAtDestination) return;
    // Uma pergunta por vez (ela se empilhava: carro conectando + app reaberto).
    if (_askingResume) return;
    _askingResume = true;
    // Até a resposta, a rota fica parada: sem voz nem manobras no carro
    // (antes a navegação já seguia falando por trás da pergunta, 12/11).
    if (_navigating) {
      _carPaused = true;
      setState(() {
        _navigating = false;
        _applyWakelock();
      });
      _voice.stop();
      CarService.instance.clearNavigation();
    }
    final w = _walker, p = _me;
    final left = w != null && p != null ? _leftOn(w, p) : null;
    CarService.instance.ask(
      tr('Continuar a rota?'),
      left == null
          ? tr('Rota para {0}.', [trip.title])
          : tr('Rota para {0}. Faltam {1}.', [trip.title, formatDistance(left.round())]),
    );
  }

  /// "Sim": volta a navegar (a rota recalcula sozinha se saiu dela).
  void _resumeFromCar() {
    if (_trip == null || _sim != null || widget.simulate) return;
    _carPaused = false;
    if (!_navigating) {
      setState(() {
        _navigating = true;
        _applyWakelock();
        _follow = true;
        _navSynced = false;
      });
    }
    ActiveTrip.save(_trip!);
    if (_sim == null && _bgGps != _keepGpsInBackground) _startGps();
    if (_routeRecs.length >= 2) CarService.instance.route(_carRoute);
    CarService.instance.toast(tr('Rota retomada'));
    _lastPlaceToCar();
  }

  /// Parado, o GPS não manda posição nova e o mapa do carro ficava aberto no
  /// continente, sem a rota (27/12): manda a última conhecida.
  void _lastPlaceToCar() {
    final p = _me;
    if (p == null) return;
    CarService.instance.updateNow();
    _sendToCar(p);
  }

  void _onCarConnected() {
    if (!mounted) return;
    // 08/12: carro (re)conectado recebe de novo os veículos dos colegas e o seu.
    if (CarService.instance.connected.value) {
      _carMemberIconsSig = '';
      _carBikeSig = '';
    }
    // Carro entrou/saiu com o celular bloqueado: liga ou desliga a economia
    // de segundo plano (01/12) e o GPS no serviço.
    _applyWakelock();
    _syncBackgroundWork();
    if (_sim == null && _inBackground && _bgGps != _keepGpsInBackground) {
      _keepGpsInBackground ? _keepGpsGoing() : _stopGps();
    }
    if (CarService.instance.connected.value && _trip != null &&
        (_navigating || _carPaused)) {
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted && CarService.instance.connected.value) _askResumeOnCar();
      });
    }
    // 08/12 (Ricardo): desconectou o Android Auto com a rota traçada. Ao
    // sair, o carro manda "parar navegação" (carstop) e a rota ficava
    // pausada no celular: sem o botão 3D e "Sair" encerrava sem perguntar.
    // A viagem segue no celular, navegando normalmente.
    if (!CarService.instance.connected.value && _trip != null &&
        (_carPaused || _askingResume) && _sim == null && !widget.simulate) {
      _askingResume = false;
      _resumeFromCar();
    }
    setState(() {}); // o 3D do celular sai/volta com o carro
    // Carro desconectou parado: corrige os pedágios marcados "Não".
    if (!CarService.instance.connected.value && _tollsToFix.isNotEmpty && _speedMs < 2) {
      _fixPendingTolls();
    }
    // Carro conectou/desconectou: GPS no serviço (segue com o celular
    // bloqueado) ou volta ao normal, mesmo com o app fora da tela.
    if (_sim == null && _bgGps != _keepGpsInBackground) {
      if (_keepGpsInBackground && _inBackground) {
        _keepGpsGoing();
      } else {
        (_keepGpsInBackground || !_inBackground) ? _startGps() : _stopGps();
      }
    }
    if (!CarService.instance.connected.value) return;
    if (_routeRecs.length >= 2) CarService.instance.route(_carRoute, force: true);
    final ec = AppSettings.instance.emergencyContact.value;
    CarService.instance.emergency(ec?.$1, _sosPhone(ec?.$2), force: true);
    _sendPoisToCar();
    _sendHazardsToCar();
    CarService.instance.offline(!_online3d, force: true);
    // Carro conectou com o app fora da tela: o relógio da internet volta.
    if (_onlineTimer == null || !_onlineTimer!.isActive) {
      _onlineTimer = Timer.periodic(const Duration(seconds: 10), (_) => _checkOnline());
    }
    _sendGroupToCar();
    _sendMode3dToCar();
    _carBikeSig = ''; // reconectou: manda a imagem do veículo de novo
    _sendVehicleToCar();
    _sim3d.resendToCar();
    _feed3d();
    _lastPlaceToCar();
  }

  /// Botão da tela do carro.
  /// Lugar escolhido na busca do carro ("lat,lng|nome"), à espera do toque.
  String? _carSearchPick;

  Future<void> _onCarAction(String a) async {
    if (!mounted) return;
    // Parada no caminho pedida na tela do carro (12/11).
    if (a.startsWith('findstop:')) {
      await _carFindStop(a.substring(9));
      return;
    }
    if (a.startsWith('stopat:')) {
      await _carStopAt(a.substring(7));
      return;
    }
    // Lugar da busca do carro: navegando sozinho, pergunta se é parada no
    // caminho ou destino novo (como nos locais salvos); senão, abre a rota.
    if (a.startsWith('searchgo:')) {
      _carSearchPick = a.substring(9);
      if (_isExpedition || !_navigating || _trip == null || _me == null ||
          _arrivedAtDestination) {
        return _onCarAction('searchpick:1');
      }
      // Espera a tela da busca terminar de fechar no carro.
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      CarService.instance.found(
          _carSearchPick!.substring(_carSearchPick!.indexOf('|') + 1),
          [
            (name: '📍 ${tr('Parada no caminho')}', info: tr('O destino atual continua')),
            (name: '🏁 ${tr('Novo destino')}', info: tr('Troca a rota atual')),
          ],
          pick: 'searchpick');
      return;
    }
    if (a.startsWith('searchpick:')) {
      final p = _carSearchPick;
      _carSearchPick = null;
      if (p == null) return;
      if (a == 'searchpick:0') {
        _carStopType = StopType.waypoint;
        return _carStopAt(p);
      }
      final i = p.indexOf('|');
      return _onCarAction('navigate:geo:${p.substring(0, i)}'
          '?q=${Uri.encodeComponent(p.substring(i + 1))}');
    }
    // Cancelar parada pela tela do carro (08/12): lista as que faltam e o
    // toque tira a escolhida (o destino continua).
    if (a == 'stops:cancel') {
      final l = _cancellableStops();
      if (l.isEmpty) {
        CarService.instance.toast(tr('Nenhuma parada para cancelar'));
        return;
      }
      CarService.instance.found(tr('Cancelar qual parada?'),
          [for (final s in l) (name: s.name, info: s.address)],
          pick: 'stopcancel');
      return;
    }
    // Compartilhar a viagem (29/12): cada toque roda a opção daquela linha.
    if (a.startsWith('sharepick:')) {
      final i = int.tryParse(a.substring(10)) ?? -1;
      final opts = _shareOpts;
      _shareOpts = const [];
      if (i >= 0 && i < opts.length) await opts[i]();
      return;
    }
    if (a.startsWith('stopcancel:')) {
      final i = int.tryParse(a.substring(11)) ?? -1;
      final l = _cancellableStops();
      if (i < 0 || i >= l.length) return;
      await _removeSoloStop(l[i]);
      return;
    }
    // Opção da busca por voz tocada na tela do carro = "sim" para ela.
    if (a.startsWith('foundpick:')) {
      final i = int.tryParse(a.substring(10)) ?? -1;
      final (:list, :free) = _carFound;
      _carFound = (list: const [], free: false);
      // Lista feita antes de o mapa abrir: quem sabe os lugares é o serviço.
      if (list.isEmpty) return CarService.instance.pickVoiceFound(i);
      if (i < 0 || i >= list.length) return;
      await _voice.stop();
      if (!mounted) return;
      if (free && !_isExpedition) {
        // Como na busca digitada: entrada do lugar e, com rota aberta,
        // "parada no caminho" ou "novo destino".
        setState(() => _found = []);
        await CarService.instance.goToPlace(list[i].name, list[i].lat, list[i].lng);
        return;
      }
      await _addFoundStop(list[i]);
      return;
    }
    // Destino pedido ao Assistente/Gemini no carro: rota nova, inicia sozinha.
    // 09/12 (Ricardo): no comboio, um destino próprio pergunta se quer sair
    // do comboio (antes só avisava que o destino é o do grupo).
    if (a.startsWith('navigate:') && _isExpedition) {
      _carLeaveFor = a.substring(9);
      final q = Uri.tryParse(_carLeaveFor!.replaceFirst('geo:', 'geo://'))?.queryParameters['q'];
      CarService.instance.ask(
          tr('Sair do comboio?'),
          q == null || q.isEmpty
              ? tr('No comboio o destino é o do grupo. Para ir a outro lugar, você sai do comboio.')
              : tr('Para ir até {0}, você sai do comboio. O grupo continua sem você.', [q]),
          yes: 'leavego:yes',
          no: 'leavego:no',
          yesLabel: tr('Sair e ir'),
          noLabel: tr('Ficar no comboio'));
      return;
    }
    // "UauGo, ir para" navegando: resposta tocada na tela do carro.
    if (a == 'newroute:yes' || a == 'newroute:no') {
      final c = _voiceConfirmCtx;
      if (c != null && c.mounted) Navigator.of(c).pop(a == 'newroute:yes');
      return;
    }
    if (a == 'leavego:no') {
      _carLeaveFor = null;
      return;
    }
    if (a == 'leavego:yes') {
      final geo = _carLeaveFor;
      _carLeaveFor = null;
      if (geo == null || !_isExpedition) return;
      await _leaveAndThen(() {
        SharedPlaceService.instance.fromVoice = true;
        SharedPlaceService.instance.pending.value = geo;
      });
      CarService.instance.toast(tr('Você saiu do comboio. Calculando a rota…'));
      return;
    }
    // 09/12: entrar num comboio pela tela do carro.
    if (a.startsWith('joinexp:')) {
      final code = a.substring(8);
      if (_isExpedition && code == _code) {
        CarService.instance.toast(tr('Você já está neste comboio.'));
        return;
      }
      if (_isExpedition) {
        _carJoinNext = code;
        CarService.instance.ask(
            tr('Trocar de comboio?'),
            tr('Você sai deste comboio e entra no {0}.', [code]),
            yes: 'leavejoin:yes',
            no: 'leavejoin:no',
            yesLabel: tr('Trocar'),
            noLabel: tr('Ficar'));
        return;
      }
      // Sozinho ("Dirigir agora" ou rota própria): fecha o mapa e entra.
      await _voice.stop();
      CarService.instance.clearNavigation();
      if (!mounted) return;
      Navigator.of(context).pop();
      Future.delayed(const Duration(milliseconds: 700), () {
        CarService.instance.joinRequest.value = code;
      });
      return;
    }
    if (a == 'leavejoin:no') {
      _carJoinNext = null;
      return;
    }
    if (a == 'leavejoin:yes') {
      final code = _carJoinNext;
      _carJoinNext = null;
      if (code == null || !_isExpedition) return;
      await _leaveAndThen(() => CarService.instance.joinRequest.value = code);
      return;
    }
    if (a.startsWith('navigate:') && _navigating && isAddStop(a) &&
        _trip != null && _me != null) {
      return _assistantStop(a.substring(9));
    }
    if (a.startsWith('navigate:')) {
      CarService.instance.toast(tr('Buscando o destino…'));
      await _voice.stop();
      CarService.instance.clearNavigation();
      if (!mounted) return;
      Navigator.of(context).pop();
      // Depois de fechar a tela (a inicial só aceita quando está na frente).
      final geo = a.substring(9);
      Future.delayed(const Duration(milliseconds: 700), () {
        SharedPlaceService.instance.fromVoice = true;
        SharedPlaceService.instance.pending.value = geo;
      });
      return;
    }
    switch (a) {
      // "Test drive" pedido pelo Android Auto (exigência da Play): anda
      // sozinho pela rota. Na simulação, só dá a partida; navegando de
      // verdade, abre a simulação desta viagem a partir de onde está.
      case 'autodrive':
        await _autoDrive();
        return;
      // Troca 3D/mapa feita no carro (botão 3D ou toque no minimapa):
      // vale também no celular.
      case 'view:3d':
        // 08/12 (Ricardo): na expedição o 3D do carro não entrava. Igual ao
        // botão 3D do celular: começa a navegar e sai da visão Comboio.
        if (_isExpedition && !_navigating && _sim == null) _startNavigation();
        if (_view == _MapView.convoy) await _toggleView();
        if (_mode3d != _Mode3d.always) _setMode3d(_Mode3d.always);
        CarService.instance.updateNow();
        final pv3 = _me;
        if (pv3 != null) _sendToCar(pv3);
        return;
      case 'view:map':
        if (_mode3d != _Mode3d.map) _setMode3d(_Mode3d.map);
        return;
      // Grupo pela tela do carro. Na simulação nada vai para o grupo.
      case 'sos' when _sim != null:
        CarService.instance.toast(tr('Na simulação nada é enviado ao grupo.'));
      case final x when x.startsWith('group:') && _sim != null:
        CarService.instance.toast(tr('Na simulação nada é enviado ao grupo.'));
      // SOS sozinho pela tela do carro: compartilha a posição em tempo real
      // (o carro abre os telefones de emergência para ligar).
      case 'soslive' when _sim != null:
        CarService.instance.toast(tr('Na simulação nada é enviado.'));
      case 'soslive':
        // 08/12 (Ricardo): como o SOS do celular: abre a mensagem pronta para
        // o contato de emergência (com a localização em tempo real).
        if (_sosToContact()) {
          CarService.instance.toast(tr('SOS pronto no celular: toque em Enviar.'));
        } else {
          _sosMessage();
          CarService.instance.toast(tr('Localização em tempo real ligada'));
        }
      case 'sos':
        await _sendSos();
        CarService.instance.toast(tr('SOS enviado aos pilotos'));
      case final x when x.startsWith('sosCancel:'):
        _svc.resolveAlert(_code, x.substring(10));
        CarService.instance.toast(tr('SOS cancelado'));
      case final x when x.startsWith('group:'):
        final kind = GroupRequest.values
            .where((k) => k.name == x.substring(6))
            .firstOrNull;
        if (kind == null) return;
        await _sendGroupRequest(kind);
        CarService.instance.toast(tr('Enviado ao grupo: {0}', [kind.label]));
      case final x when x.startsWith('ack:'):
        final r = _pendingAck;
        if (r == null || r.id != x.substring(4)) return;
        await _ackRequest(r);
        CarService.instance.toast(tr('Pedido confirmado'));
      // Remover o próprio alerta pela tela do carro.
      case final x when x.startsWith('unhazard:'):
        final id = x.substring(9);
        final h = _hazards.where((e) => e.id == id).firstOrNull;
        if (h == null || h.createdBy != widget.uid) return;
        _hazardSvc.dismiss(h, force: true);
        setState(() {
          if (_shownHazard?.id == id) _shownHazard = null;
          _hazards = [for (final e in _hazards) if (e.id != id) e];
        });
        _sendHazardsToCar();
        CarService.instance.toast(tr('Alerta removido'));
      // Aviso "Você está parado" no carro (01/12).
      case 'stopped:ok':
        break;
      case 'stopped:remove':
        final id = _myStoppedAlert;
        if (id == null || id == 'pendente' || id == 'removido') return;
        _hazardSvc.removeMine(id);
        _myStoppedAlert = 'removido'; // não marca de novo nesta parada
        CarService.instance.toast(tr('Alerta removido'));
      case 'hazard:yes' || 'hazard:no':
        // Resposta no carro a "Ainda está lá?".
        final h = _askHazard;
        if (h == null) return;
        _askTimer?.cancel();
        setState(() => _askHazard = null);
        final still = a == 'hazard:yes';
        _voteHazard(h, still);
        CarService.instance.toast(still ? tr('Confirmado. Obrigado!') : tr('Obrigado! Vou avisar que não está mais.'));
      // Pedágio: "O valor está certo?" no carro.
      case 'toll:yes' || 'toll:no':
        await _answerTollFromCar(a == 'toll:yes');
      // Lupa do carro (26/11): com os comandos de voz ligados, já ouve o que
      // procurar (posto, farmácia...) e responde falando, como "UauGo,
      // procurar posto". Na simulação / sem conta: só a lista.
      case 'findvoice' || 'findvoice:auto':
        if (_sim == null && _voiceCmd.carTapListens &&
            (a == 'findvoice' || !AuthService.isAnonymous)) {
          await _findByVoiceFromCar(tapped: a == 'findvoice');
        }
      // Busca de destino do carro (07/12): já ouve para onde ir.
      case 'destvoice' || 'destvoice:auto':
        if (_voiceCmd.carTapListens) await _destByVoiceFromCar();
      // Lista de alertas do carro fechada ou alerta tocado: para de ouvir.
      case 'hazard:voicecancel':
        if (_carVoiceBusy) {
          _carVoiceCancelled = true;
          await _voiceCmd.cancelDestination();
        }
      // Na simulação / sem conta: abrir a lista não ouve (o aviso vem ao tocar).
      case 'hazard:voice:auto' when _sim != null || AuthService.isAnonymous:
        break;
      // "Falar o alerta" na tela do carro (26/11): a lista já abre ouvindo,
      // como a tela de alertas do celular, e marca o que entendeu.
      case 'hazard:voice' || 'hazard:voice:auto'
          when _sim == null && !AuthService.isAnonymous:
        await _alertByVoiceFromCar(tapped: a == 'hazard:voice');
      // Alertas do carro: sem conta ou na simulação nada é enviado (avisa
      // em vez de dizer "enviado").
      case 'radar' || 'hazard' when _sim != null:
        CarService.instance.toast(tr('Na simulação os alertas não são enviados.'));
      case final x when x.startsWith('hazard:') && _sim != null:
        CarService.instance.toast(tr('Na simulação os alertas não são enviados.'));
      // 08/12 (Play, "Visual info on phone"): sem conta o carro nem mostra
      // alerta/radar; se chegar, ignora (não pede para mexer no celular).
      case 'radar' || 'hazard' when AuthService.isAnonymous:
        break;
      case final x when x.startsWith('hazard:') && AuthService.isAnonymous:
        break;
      case 'radar':
        await _reportHazard(HazardType.radar);
        CarService.instance.toast(tr('Alerta enviado: radar móvel'));
      case 'hazard':
        await _reportHazard(HazardType.danger);
        CarService.instance.toast(tr('Alerta enviado: {0}', [HazardType.danger.label]));
      // Lista de alertas do carro: "hazard:police", "hazard:pothole"...
      case final x when x.startsWith('hazard:'):
        final t = HazardType.fromName(x.substring(7));
        if (t == null) return;
        await _reportHazard(t);
        CarService.instance.toast(tr('Alerta enviado: {0}', [t.label]));
      // Configurações tocadas na tela do carro (⚙): "cfg:<nome>:1|0".
      case final x when x.startsWith('cfg:'):
        final parts = x.split(':');
        if (parts.length < 3) return;
        await CarSettings.apply(parts[1], parts[2] == '1');
        if (mounted) setState(() {});
        final p = _me;
        if (p != null) _sendToCar(p);
      case 'toggleview':
        // Botão SOLO/COMBOIO do carro: troca a visão (vale no celular também).
        await _toggleView();
        // 08/12 (Ricardo): o carro só mudava na próxima leitura do GPS (e
        // no 3D nada mudava). Agora troca na hora; o Comboio sai do 3D.
        if (_view == _MapView.convoy &&
            !_members.any((m) => m.uid != widget.uid && m.hasLocation)) {
          CarService.instance.toast(tr('Nenhum outro piloto com localização ainda'));
        }
        CarService.instance.updateNow();
        final pv = _me;
        if (pv != null) _sendToCar(pv);
      case 'pilots':
        // Capitão, ferrolho ou líder no carro: os pilotos do grupo, quem
        // saiu do trajeto primeiro (como a grade do celular).
        final l = _carPilotList();
        if (l.isEmpty) {
          CarService.instance.toast(tr('Nenhum outro piloto na expedição'));
          return;
        }
        _carPilots = l;
        final me = _me;
        CarService.instance.found(tr('Pilotos do grupo'), [
          for (final m in l)
            (
              name: '${_memberOffRoute(m) ? '⚠️ ' : ''}${m.name}',
              info: [
                if (_memberOffRoute(m)) tr('fora do trajeto'),
                if (m.isStale) tr('sem sinal')
                else if (m.hasLocation) '${(m.speed * 3.6).round()} km/h',
                if (me != null && m.hasLocation)
                  formatDistance(Geolocator.distanceBetween(
                          me.latitude, me.longitude, m.lat!, m.lng!)
                      .round()),
              ].join(' · '),
            ),
        ], pick: 'pilot');
      case final x when x.startsWith('pilot:'):
        final i = int.tryParse(x.substring(6)) ?? -1;
        if (i < 0 || i >= _carPilots.length) return;
        final m = _carPilots[i];
        if (!m.hasLocation) {
          CarService.instance.toast(tr('{0} ainda sem localização', [m.name]));
          return;
        }
        // Só capitão, ferrolho e líder traçam rota até o piloto.
        if (!_watchesGroup) {
          CarService.instance.toast(m.name);
          return;
        }
        CarService.instance.ask(
          tr('Traçar rota até {0}?', [m.name]),
          m.isStale
              ? tr('Sem sinal agora: a rota vai até a última posição recebida.')
              : tr('A rota vai até a posição atual do piloto.'),
          yes: 'pilotgo:${m.uid}',
          no: 'pilotno',
          yesLabel: tr('Traçar rota'),
          noLabel: tr('Cancelar'),
        );
      case 'pilotno':
        break;
      case 'minimap':
        await _setMiniMap(!_miniMapOn);
        CarService.instance.toast(_miniMapOn ? tr('Minimapa ligado') : tr('Minimapa desligado'));
      case final x when x.startsWith('pilotgo:'):
        final uid = x.substring(8);
        final m = _members.where((e) => e.uid == uid).firstOrNull;
        if (m == null || !m.hasLocation || !_watchesGroup) return;
        if (_isCaptain) {
          await _navigate(m.lat!, m.lng!);
        } else {
          await _goHelp(m.name, m.lat!, m.lng!, uid: m.uid);
        }
      case 'bannertap':
        // Tocou na faixa amarela no carro: mesmas opções do celular.
        final tap = _radarBanner?.onTap;
        if (tap == null) {
          CarService.instance.toast(tr('Este aviso não tem correção.'));
          return;
        }
        _editFromCar = true;
        tap();
      // Velocímetro tocado no carro: limite da via (como segurar no celular).
      case 'roadspeed':
        _editFromCar = true;
        _editRoadSpeed();
      case 'summary':
        _sendSummaryToCar();
      case 'share':
        await _shareTrip(car: true);
      case final x when x.startsWith('tollpick:'):
        _carTollPick?.complete(int.tryParse(x.substring(9)));
        _carTollPick = null;
      case final x when x.startsWith('speedpick:'):
        _carPick?.complete(int.tryParse(x.substring(10)));
        _carPick = null;
      case 'carstop':
        // 28/11 (Play, Android Auto): outro app de navegação começou durante
        // a simulação ("test drive" do revisor) e o UauGo seguia falando.
        // Agora a simulação termina, com a voz e a tela do carro.
        if (_sim != null || widget.simulate) {
          await _voice.stop();
          CarService.instance.clearNavigation();
          await _endSimulation();
          return;
        }
        // O carro pediu para parar (não foi o motorista): pausa sem apagar.
        if (!_navigating) return;
        // Carro já desconectado (o "parar" chega junto com a saída do
        // Android Auto): a navegação continua no celular (08/12).
        if (!CarService.instance.connected.value) return;
        _carPaused = true;
        setState(() {
          _navigating = false;
          _applyWakelock();
        });
        await _voice.stop();
        CarService.instance.clearNavigation();
      case 'resume:yes':
        if (!_askingResume) return; // toque repetido na mesma pergunta
        _askingResume = false;
        _resumeFromCar();
      case 'resume:no':
        if (!_askingResume) return;
        _askingResume = false;
        _carPaused = false;
        if (!_navigating) setState(() => _navigating = true);
        await _onCarAction('stop');
      case 'stop':
        // 08/12 (Play: "End Navigation does not stop"): rota na tela sem
        // navegar (prévia, pausada pelo carro, simulação parada) também
        // encerra; antes só dizia "Nenhuma navegação em andamento".
        _carPaused = false;
        _askingResume = false;
        LiveTrip.stop();
        // Para já (voz, narração e tela do carro), mesmo com o celular
        // bloqueado: antes só encerrava ao desbloquear o celular.
        setState(() {
          _navigating = false;
          _applyWakelock();
        });
        if (_helpTarget != null) _endHelp();
        // Encerrada pelo carro: apaga a viagem salva NA HORA. Com o celular
        // bloqueado a tela só fechava depois, e ao ligar o carro de novo o
        // Android Auto retomava a viagem encerrada (relato de testador, 06/11).
        if (!_isExpedition) {
          ActiveTrip.clear();
          MinimizedTrip.trip.value = null;
        }
        // 15/12 (Ricardo: com o iPhone bloqueado a rota ficava no CarPlay
        // depois de encerrar): o carro é limpo ANTES de esperar a voz parar
        // (com o celular bloqueado essa espera podia não terminar).
        CarService.instance.clearNavigation();
        if (!_isExpedition) CarService.instance.clear();
        CarService.instance.toast(tr('Navegação encerrada'));
        try {
          await _voice.stop().timeout(const Duration(seconds: 2));
        } catch (_) {}
        if (!mounted) return;
        if (_isExpedition) {
          setState(() {
            _navigating = false;
            _applyWakelock();
          });
        } else {
          Navigator.of(context).pop();
        }
    }
  }

  /// Deitado: a coluna encolhe para caber na altura (em pé, sem mudança).
  /// Coluna de botões da direita. Deitado (17/11): em vez de espremer a
  /// coluna inteira até caber (os botões ficavam minúsculos), os botões
  /// mantêm o tamanho e abrem uma 2ª coluna à esquerda quando não cabem; o
  /// SOS (último) fica no canto de baixo à direita.
  Widget _rightColumn(bool landscape, Column col) {
    if (!landscape) return col;
    // Tira só os espaços entre botões (SizedBox vazio); botão também pode
    // ser um SizedBox (com filho).
    final items = col.children.where((w) => !(w is SizedBox && w.child == null)).toList();
    const gap = 4.0;
    return LayoutBuilder(
      key: col.key,
      builder: (_, c) {
        // Quantos cabem numa coluna, de baixo para cima: o último (SOS) tem
        // ~90, os outros 52.
        var n = items.length;
        if (c.maxHeight.isFinite) {
          // 15/12: deitado o SOS saiu da coluna (foi para a fileira de
          // baixo); todos os botões têm ~52.
          var used = 52.0;
          n = 1;
          while (n < items.length && used + gap + 52 <= c.maxHeight) {
            used += gap + 52;
            n++;
          }
        }
        final right = items.sublist(items.length - n);
        final left = items.sublist(0, items.length - n);
        // A coluna extra fica no alto (embaixo, à esquerda do SOS, ficam a
        // câmera e o alerta); a da direita, embaixo, termina no SOS.
        Widget column(List<Widget> ws, MainAxisAlignment align) => Column(
              mainAxisAlignment: align,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < ws.length; i++) ...[
                  if (i > 0) const SizedBox(height: gap),
                  ws[i],
                ],
              ],
            );
        return SizedBox(
          height: c.maxHeight.isFinite ? c.maxHeight : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 08/12 (print do Ricardo): a coluna extra descia até a fileira
              // de baixo (3D, câmera, alerta) e o último botão cobria o ⚠.
              // Agora ela para acima da fileira; se não couber, abre outra.
              for (final chunk in () {
                final cap = c.maxHeight.isFinite
                    ? max(1, ((c.maxHeight - 80 + gap) / (52 + gap)).floor())
                    : left.length;
                return [
                  for (var i = 0; i < left.length; i += cap)
                    left.sublist(i, min(left.length, i + cap))
                ].reversed;
              }()) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 80),
                  child: column(chunk, MainAxisAlignment.start),
                ),
                const SizedBox(width: gap),
              ],
              column(right, MainAxisAlignment.end),
            ],
          ),
        );
      },
    );
  }

  Widget _landscapeFit(bool landscape, Alignment alignment, Widget child) =>
      landscape
          ? FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: child)
          : child;

  /// "Dirigir agora" sem destino: só radares, perigos e velocidade.
  bool get _justDriving => !_isExpedition && _trip == null && _sim == null;

  /// Rota em andamento: sair da tela pede confirmação.
  bool get _confirmExit =>
      _sim != null ? _simStarted : _navigating && !_arrivedAtDestination;

  /// Encerrar a simulação: nada dela fica guardado para reabrir sozinho.
  Future<void> _endSimulation() async {
    await ActiveTrip.clear();
    _simSaved = false;
    if (mounted) Navigator.of(context).pop();
  }

  /// "Voltar" durante a navegação: pergunta se quer mesmo sair (a rota é
  /// encerrada). Na expedição, sair do mapa não tira do comboio.
  Future<void> _askExitNavigation() async {
    // "Voltar" não encerra a rota sozinho: minimizar mantém tudo como
    // está (ao abrir o app, volta para cá); encerrar só se o piloto pedir.
    if (_sim != null) {
      // Simulação: sair perde o andamento, então pergunta antes.
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Sair da simulação?')),
          content: Text(tr('A simulação em andamento será perdida.')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Continuar'))),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Sair'))),
          ],
        ),
      );
      if (leave != true || !mounted) return;
      await _voice.stop();
      // Saiu da simulação: nada dela fica guardado para reabrir sozinho.
      await ActiveTrip.clear();
      _simSaved = false;
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_justDriving ? tr('Sair do Dirigir agora?') : tr('Sair da navegação?')),
        content: Text(_justDriving
            ? tr('Minimizar ou Encerrar voltam para a tela inicial e desligam os avisos.')
            : _isExpedition
                ? tr('Minimizar volta para a tela inicial; você continua no comboio. Encerrar para a navegação.')
                : tr('Minimizar volta para a tela inicial e guarda a rota para você retomar (a voz e os avisos param até lá). Encerrar apaga a rota.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'stay'),
              child: Text(tr('Continuar'))),
          TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, 'end'),
              child: Text(tr('Encerrar'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'min'),
              child: Text(tr('Minimizar'))),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'stay') return;
    // Minimizar: volta para a tela inicial; ela pergunta se quer retomar.
    if (choice == 'min' && !_isExpedition) MinimizedTrip.trip.value = _trip;
    await _voice.stop();
    CarService.instance.clearNavigation();
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------ navegação

  /// "Iniciar" na expedição: liga a narração, o painel de manobras e a
  /// primeira pessoa.
  void _startNavigation() {
    AnalyticsService.event('expedition_start');
    if (_nav == null) {
      _snack(_isLeader
          ? tr('Monte o roteiro primeiro (botão de rota no topo)')
          : tr('O líder ainda não montou o roteiro'));
      return;
    }
    setState(() {
      _navigating = true;
      _applyWakelock();
      _view = _MapView.solo;
      _follow = true;
      _navSynced = false;
    });
    final p = _me;
    if (p != null) _updateCamera(p, force: true);
  }

  bool _arrivedAtDestination = false;

  /// Chegou ao destino final: a navegação termina sozinha (narração e
  /// recálculo de rota param).
  /// - Sozinho: salva a viagem em "Minhas viagens", desliga o GPS e mostra
  ///   "Você chegou"; a tela fecha sozinha em 20 s (dá para ficar no mapa).
  /// - Expedição: só a navegação para; continua compartilhando a posição
  ///   com o grupo até sair da expedição.
  /// - Simulação: a moto de mentira para.
  Future<void> _onArrivedDestination(Stop s) async {
    if (_arrivedAtDestination) return;
    _arrivedAtDestination = true;
    ActiveTrip.clear();
    CarService.instance.upcoming.value = const []; // o GPS para: limpa já
    setState(() {
      _navigating = false;
      _applyWakelock();
      _offRoute = false;
    });
    final sim = _sim;
    if (sim != null) {
      sim.paused.value = true;
      _voice.narrate(tr('Você chegou ao destino: {0}. Fim da simulação.', [spokenPlace(s.name)]),
          force: true);
      return;
    }
    LiveTrip.stop(arrived: true);
    if (_isExpedition) {
      _voice.alert(tr('Você chegou ao destino: {0}. Navegação encerrada.', [spokenPlace(s.name)]));
      _snack(tr('🏁 Chegada! A navegação foi encerrada; você continua no comboio.'));
      await _fixPendingTolls();
      return;
    }
    _voice.alert(tr('Você chegou ao destino: {0}. Viagem encerrada.', [spokenPlace(s.name)]));
    await _saveRecord();
    _stopGps();
    if (!mounted) return;
    await _fixPendingTolls();
    if (!mounted) return;
    var autoClose = true;
    BuildContext? dialogCtx;
    final timer = Timer(const Duration(seconds: 20), () {
      final c = dialogCtx;
      if (autoClose && c != null && c.mounted) Navigator.of(c).pop('close');
    });
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        dialogCtx = ctx;
        return AlertDialog(
          title: Text(tr('🏁 Você chegou!')),
          content: Text(tr('{0}\n\nA navegação foi encerrada e a viagem ficou salva em "Minhas viagens".\n\nEsta tela fecha sozinha em 20 segundos.', [s.name])),
          actions: [
            if (_tollsSeen.isNotEmpty)
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'tolls'),
                  child: Text(tr('Conferir pedágios ({0})', [_tollsSeen.length]))),
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'stay'),
                child: Text(tr('Ficar no mapa'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'close'),
                child: Text(tr('Fechar'))),
          ],
        );
      },
    );
    autoClose = false;
    timer.cancel();
    if (!mounted) return;
    if (choice == 'tolls') {
      // Parado no destino: confere os pedágios da viagem e depois fecha.
      await TollConfirmSheet.show(context, _tollsSeen.values.toList());
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (choice == 'stay') {
      _startGps(); // só o mapa e os avisos, sem navegação
    } else {
      Navigator.of(context).pop();
    }
  }

  /// "Encerrar" (com confirmação): na expedição desliga a navegação; sozinho
  /// fecha a tela.
  Future<void> _stopNavigation() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_justDriving ? tr('Sair do Dirigir agora?') : tr('Encerrar navegação?')),
        content: Text(_justDriving
            ? tr('Os avisos de radar, perigos e velocidade param.')
            : _isExpedition
                ? tr('A narração e o painel de manobras param. Você continua no comboio, compartilhando a posição com o grupo.')
                : tr('A navegação será encerrada.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Continuar'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Encerrar'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    LiveTrip.stop();
    if (_helpTarget != null) _endHelp();
    await _voice.stop();
    await _fixPendingTolls();
    if (!mounted) return;
    if (_isExpedition) {
      setState(() {
        _navigating = false;
        _applyWakelock();
        _view = _MapView.convoy;
      });
      final p = _me;
      if (p != null) _updateCamera(p, force: true);
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _autoDrive() async {
    if (_sim != null) {
      if (!_simStarted) _startSimulation();
      return;
    }
    final trip = _trip;
    if (trip == null || _isExpedition || trip.plan.polyline.isEmpty) {
      CarService.instance.toast(tr('Escolha um destino para simular a viagem.'));
      return;
    }
    final w = _walker, p = _me;
    var at = 0.0;
    if (w != null && p != null && w.length > 0) {
      at = (w.project(p.latitude, p.longitude).along / w.length).clamp(0.0, 0.99);
    }
    await _voice.stop();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (_) => MapScreen(
          uid: widget.uid,
          userName: widget.userName,
          trip: trip,
          simulate: true,
          simStart: at),
    ));
  }

  /// "Iniciar simulação": a moto de mentira começa a andar.
  void _startSimulation() {
    final sim = _sim;
    if (sim == null) return;
    setState(() => _simStarted = true);
    _navSynced = false;
    sim.paused.value = false;
  }

  /// Botão das laterais do mapa: pequeno (40) no mapa; no 3D, 64 com ícone
  /// maior, para tocar de luva na moto (14/11: pequenos demais no 3D).
  Widget _sideFab({
    required Object heroTag,
    String? tooltip,
    required VoidCallback? onPressed,
    required Widget child,
  }) {
    // 23/11: o mesmo botão (desenho e tamanho) no mapa e no 3D, em pé e
    // deitado (antes 40 em pé, 52 deitado e 64 no 3D).
    return SizedBox(
      width: _kSideBtn,
      height: _kSideBtn,
      child: FloatingActionButton(
          heroTag: heroTag, tooltip: tooltip, onPressed: onPressed, child: child),
    );
  }

  /// Tamanho dos botões laterais e da linha de baixo (alerta, radar).
  static const _kSideBtn = 52.0;
  static const _kHazardBtn = 56.0;

  /// Botão 3D/mapa: o desenho do botão 3D do modo mapa é o oficial
  /// (23/11). Toque: no mapa vai para o 3D, no 3D volta ao mapa; segurar:
  /// escolher a visão. Mesmo lugar e tamanho no mapa e no 3D.
  Widget _button3d() => GestureDetector(
        onLongPress: _chooseMode3d,
        child: _sideFab(
          heroTag: '3d',
          tooltip: _show3d ? tr('Ver o mapa') : tr('Ver em 3D'),
          onPressed: _toggle3dMap,
          child: _show3d ? const Icon(Icons.map) : const _Label3d(),
        ),
      );

  /// O mesmo veículo do mapa 2D (imagens de trás e de ¾, na cor do piloto)
  /// para a visão "veículo na estrada" do 3D. Tipo sem imagem: desenho 3D.
  void _feedMeSprite3d() {
    final key = '${_myBike.style.name}|${_myBike.color}';
    if (key == _meSprite3dKey) return;
    _meSprite3dKey = key;
    () async {
      final r = await vehicleSpritePng(_myBike.style, _myBike.color, 0);
      final q = await vehicleSpritePng(_myBike.style, _myBike.color, 1);
      if (!mounted || key != _meSprite3dKey) return;
      _sim3d.meSprite(r == null || q == null
          ? null
          : jsonEncode({
              'r': 'data:image/png;base64,${base64Encode(r)}',
              'q': 'data:image/png;base64,${base64Encode(q)}',
            }));
    }();
  }

  String _meSprite3dKey = '';

  /// Visão do 3D (28/11): abre "Meu veículo" já na escolha entre o painel e
  /// o veículo na estrada (jeito de videogame).
  Widget _buttonView3d() => _sideFab(
        heroTag: 'view3d',
        tooltip: tr('Visão do 3D'),
        onPressed: () => _editBike(view3d: true),
        child: const Icon(Icons.videogame_asset),
      );

  /// Ícone de música: o do app que está tocando (abre/fecha os controles)
  /// ou o de liberar/abrir o app de música.
  Widget _musicButton() => ValueListenableBuilder<MediaState?>(
        valueListenable: MediaService.instance.state,
        builder: (_, m, __) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: m != null && m.title.isNotEmpty
              // Tocando: ícone redondo do app (Spotify...); o toque
              // abre/fecha os controles.
              ? FloatingActionButton.small(
                  heroTag: 'music',
                  tooltip: m.artist.isEmpty ? m.title : '${m.title} · ${m.artist}',
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  backgroundColor: Colors.white,
                  onPressed: () => setState(() => _musicOpen = !_musicOpen),
                  child: m.appIcon != null
                      ? Image.memory(m.appIcon!, width: 40, height: 40, gaplessPlayback: true)
                      : const Icon(Icons.music_note, color: Colors.black87),
                )
              : FloatingActionButton.small(
                  heroTag: 'music',
                  tooltip: tr('Música'),
                  onPressed: _onMusicButton,
                  child: const Icon(Icons.music_note),
                ),
        ),
      );

  /// Folga lateral: só a da barra de navegação do Android (≥ 40 px); a da
  /// câmera/canto (menor) não afasta os botões da borda.
  static double _sideInset(double v) => v >= 40 ? v : 0;

  /// Botão de música: sem a opção ou sem o acesso do Android, explica e leva
  /// à liberação; liberado e nada tocando, abre o app de música.
  Future<void> _onMusicButton() async {
    // 09/12 (Ricardo: no iPhone o botão não fazia nada): o iPhone não deixa
    // ver nem controlar a música de outro app; o botão abre o app de música.
    if (Platform.isIOS) return _openIosMusicApp();
    final s = AppSettings.instance;
    final access = await MediaService.instance.hasAccess();
    if (!mounted) return;
    if (s.mediaControls.value && access) {
      await MediaService.instance.start();
      if (!await MediaService.instance.openMusicApp() && mounted) {
        _snack(tr('Nenhum app de música encontrado no celular.'));
      }
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Controles de música no mapa')),
        content: Text(tr('Para ver a música e usar anterior, tocar/pausar e próxima sem sair do mapa, libere o UauGo em "Acesso a notificações" na próxima tela. O UauGo só vê a música que está tocando; nada sai do celular.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Agora não'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Liberar'))),
        ],
      ),
    );
    if (go != true) return;
    await s.setMediaControls(true);
    if (access) {
      await MediaService.instance.start();
    } else {
      // Ao voltar para o app, _resumeWork liga o acompanhamento.
      await MediaService.instance.openSettings();
    }
  }

  /// iPhone: abre o app de música instalado; com mais de um, pergunta qual
  /// uma vez e lembra (se o escolhido sair do celular, pergunta de novo).
  Future<void> _openIosMusicApp() async {
    const apps = [
      ('Spotify', 'spotify:'),
      ('YouTube Music', 'youtubemusic:'),
      ('Deezer', 'deezer:'),
      ('Apple Music', 'music:'),
    ];
    final installed = <(String, String)>[];
    for (final a in apps) {
      if (await canLaunchUrl(Uri.parse(a.$2))) installed.add(a);
    }
    if (!mounted) return;
    if (installed.isEmpty) {
      _snack(tr('Nenhum app de música encontrado no celular.'));
      return;
    }
    final p = await SharedPreferences.getInstance();
    final saved = p.getString('iosMusicApp');
    var pick = installed.where((a) => a.$2 == saved).firstOrNull;
    if (pick == null && installed.length == 1) pick = installed.first;
    if (pick == null) {
      if (!mounted) return;
      pick = await showModalBottomSheet<(String, String)>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text(tr('Abrir qual app de música?'))),
            for (final a in installed)
              ListTile(
                leading: const Icon(Icons.music_note),
                title: Text(a.$1),
                onTap: () => Navigator.pop(ctx, a),
              ),
          ]),
        ),
      );
      if (pick == null) return;
      await p.setString('iosMusicApp', pick.$2);
    }
    await launchUrl(Uri.parse(pick.$2), mode: LaunchMode.externalApplication);
  }

  /// Posição da pílula de música (fração da área do mapa); o piloto
  /// arrasta e ela fica guardada no celular.
  /// null = ainda não arrastou: abre ao lado do ícone (alto, à direita).
  Offset? _musicPos;

  /// Controles da música abertos (o ícone do app abre e fecha).
  bool _musicOpen = false;
  bool _musicPosLoaded = false;
  static const _musicPillSize = Size(212, 56);

  Future<void> _loadMusicPos() async {
    final p = await SharedPreferences.getInstance();
    final x = p.getDouble('musicPillX'), y = p.getDouble('musicPillY');
    if (x != null && y != null && mounted) setState(() => _musicPos = Offset(x, y));
  }

  /// Pílula compacta da música tocando (aberta pelo ícone do app): capa
  /// (toque = tocar/pausar; segurar mostra a música), anterior, próxima e
  /// fechar. Arrastável para qualquer canto.
  Widget _musicPill(Size area) => ValueListenableBuilder<MediaState?>(
        valueListenable: MediaService.instance.state,
        builder: (_, m, __) {
          if (m == null || m.title.isEmpty || !_musicOpen) return const SizedBox.shrink();
          if (!_musicPosLoaded) {
            _musicPosLoaded = true;
            _loadMusicPos();
          }
          final w = _musicPillSize.width, h = _musicPillSize.height;
          final maxX = (area.width - w).clamp(0.0, double.infinity);
          final maxY = (area.height - h).clamp(0.0, double.infinity);
          final pos = _musicPos;
          final left = pos == null
              ? (area.width - 6 - 48 - 8 - w).clamp(0.0, maxX)
              : (pos.dx * area.width - w / 2).clamp(0.0, maxX);
          final top = pos == null ? 8.0 : (pos.dy * area.height - h / 2).clamp(0.0, maxY);
          final scheme = Theme.of(context).colorScheme;
          Widget btn(IconData i, String c, String tip) => IconButton(
                tooltip: tip,
                iconSize: 26,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                onPressed: () => MediaService.instance.command(c),
                icon: Icon(i),
              );
          return Stack(children: [
            Positioned(
              left: left,
              top: top,
              child: GestureDetector(
                onPanUpdate: (d) => setState(() => _musicPos = Offset(
                    ((left + w / 2 + d.delta.dx) / area.width).clamp(0.0, 1.0),
                    ((top + h / 2 + d.delta.dy) / area.height).clamp(0.0, 1.0))),
                onPanEnd: (_) async {
                  final pos = _musicPos;
                  if (pos == null) return;
                  final p = await SharedPreferences.getInstance();
                  await p.setDouble('musicPillX', pos.dx);
                  await p.setDouble('musicPillY', pos.dy);
                },
                child: Material(
                  elevation: 6,
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(h / 2),
                  child: SizedBox(
                    width: w,
                    height: h,
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      btn(Icons.skip_previous, 'previous', tr('Anterior')),
                      Tooltip(
                        message: m.artist.isEmpty ? m.title : '${m.title} · ${m.artist}',
                        triggerMode: TooltipTriggerMode.longPress,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => MediaService.instance.command('toggle'),
                          child: ClipOval(
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Stack(fit: StackFit.expand, children: [
                                if (m.art != null)
                                  Image.memory(m.art!, fit: BoxFit.cover, gaplessPlayback: true)
                                else
                                  ColoredBox(color: scheme.primaryContainer),
                                Container(color: Colors.black.withValues(alpha: m.art != null ? 0.35 : 0)),
                                Icon(m.playing ? Icons.pause : Icons.play_arrow,
                                    size: 28, color: m.art != null ? Colors.white : scheme.onPrimaryContainer),
                              ]),
                            ),
                          ),
                        ),
                      ),
                      btn(Icons.skip_next, 'next', tr('Próxima')),
                      IconButton(
                        tooltip: tr('Fechar'),
                        iconSize: 22,
                        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                        onPressed: () => setState(() => _musicOpen = false),
                        icon: const Icon(Icons.close),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]);
        },
      );

  /// "Sair" no canto superior (barra do título): pequeno, vermelho, só o
  /// ícone de sair. 23/11: aparece em TODOS os modos (mapa, 3D, em pé,
  /// deitado, simulação, expedição) com o mesmo desenho. Navegando: encerra
  /// a navegação (pergunta antes). Sem navegar: sai do mapa como o "voltar"
  /// (a simulação pergunta antes de perder o andamento).
  Widget _exitNavButton() => Padding(
        padding: const EdgeInsets.only(left: 2, right: 8),
        child: IconButton.filled(
          tooltip: _navigating && _sim == null
              ? (_justDriving ? tr('Sair do Dirigir agora?') : tr('Encerrar navegação'))
              : tr('Sair'),
          style: IconButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
              minimumSize: const Size(40, 40)),
          onPressed: _navigating && _sim == null
              ? _stopNavigation
              : () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.logout, size: 22),
        ),
      );

  /// Desenho da primeira pessoa no 3D para o tipo do veículo.
  static String _cockpitKind(BikeStyle s) => s.isMoto
      ? 'moto'
      : switch (s) {
          BikeStyle.bus => 'bus',
          BikeStyle.truck || BikeStyle.bitrain || BikeStyle.motorhome => 'truck',
          _ => 'car',
        };

  /// Configurações do app (mesmo botão em todos os modos).
  void _openSettings() => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  /// Botão grande de iniciar/encerrar (acima do botão Comboio/Solo).
  Widget? _tripButton() {
    if (_sim != null) {
      if (_simStarted) return null; // "Encerrar" fica na barra da simulação
      return FilledButton.icon(
        style: FilledButton.styleFrom(
            backgroundColor: Colors.green.shade700,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
        onPressed: _startSimulation,
        icon: const Icon(Icons.play_arrow, size: 28),
        label: Text(tr('Iniciar simulação'),
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      );
    }
    // Navegando, o "Encerrar" fica no canto de cima (_exitNavButton).
    if (_navigating) return null;
    if (_isExpedition && _routeRecs.length >= 2) {
      // Compacto: não encosta no perigo/radar móvel do canto esquerdo.
      return FilledButton.icon(
        style: FilledButton.styleFrom(
            backgroundColor: Colors.green.shade700,
            foregroundColor: Colors.white,
            visualDensity: VisualDensity.compact,
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6)),
        onPressed: _startNavigation,
        icon: const Icon(Icons.navigation, size: 18),
        label: Text(tr('Iniciar'),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
      );
    }
    return null;
  }

  /// Bateria de testes (só debug, simulação): uma linha por leitura com a
  /// posição na rota, quanto falta, a manobra, 3D, fora da rota e a câmera.
  void _logTest() {
    final w = _walker, pr = _proj, p = _me;
    final left = w == null || p == null ? null : _leftOn(w, p);
    final cam = _camShown?.target, me = _shownMe;
    final c = cam == null || me == null
        ? null
        : distanceMeters(cam.latitude, cam.longitude, me.latitude, me.longitude);
    final nav = _nav;
    final step = nav == null || nav.finished ? '' : nav.steps[nav.nextIndex].text;
    debugPrint('Teste: a=${pr?.along.round()} o=${pr?.offset.round()} '
        'f=${left?.round()} n=${nav?.nextIndex} 3d=${_show3d ? 1 : 0} '
        'off=${_offRoute ? 1 : 0} c=${c?.round()} '
        'v=${(_speedMs * 3.6).round()} lim=${_roadLimit?.kmh} '
        's=${step.length > 40 ? step.substring(0, 40) : step}');
  }

  /// Quanto falta pela rota. Usa a posição já medida na rota (_proj), que
  /// segue o sentido e a continuidade: em retorno a rota volta pela mesma
  /// avenida e a busca solta escolhia a outra pista ("Faltam" pulando, 06/11).
  double _leftOn(RouteWalker w, Position p) {
    final pr = _proj;
    if (identical(w, _walker) && pr != null && pr.offset < 60) {
      return max(0.0, w.length - pr.along);
    }
    return w.remainingFrom(p.latitude, p.longitude);
  }

  /// "Chegada 10:43 · faltam 85 km" (navegação sozinho e simulação).
  String _etaText() {
    final w = _walker, p = _me, trip = _trip;
    if (w == null || trip == null) return tr('Radares, perigos e velocidade');
    final left = p == null ? w.length : _leftOn(w, p);
    final km = formatDistance(left.round());
    if (widget.simulate) return tr('Faltam {0}', [km]);
    // Com o trânsito conferido, usa a velocidade efetiva de agora.
    final secs = (left / (_etaSpeed ?? trip.averageSpeed)).round();
    final eta = DateTime.now().add(Duration(seconds: secs));
    return tr('Chegada {0} · {1}\nFaltam {2}{3}', [formatTime(eta), formatDuration(secs), km, '']);
  }

  /// Expedição: navegando, chegada e quanto falta pela rota do grupo (mesmo
  /// numa rota própria para voltar a ela), e o código; parado, só o código.
  String _expeditionSubtitle() {
    final w = _expWalker ?? _walker, p = _me;
    var dist = 0, dur = 0;
    for (final s in _stops) {
      dist += s.legDistanceM;
      dur += s.legDurationS;
    }
    final cost = _expCost == null ? '' : ' · ~${formatMoney(_expCost!)}';
    if (w == null || _arrivedAtDestination) return tr('Código: {0}', [_code]);
    if (!_navigating) {
      // Antes de iniciar: o roteiro todo (km, tempo e custo estimado).
      if (dist <= 0) return tr('Código: {0}', [_code]);
      return tr('{0} · {1}{2}\nCódigo {3}', [formatDistance(dist), formatDuration(dur), cost, _code]);
    }
    final left = p == null ? w.length : _leftOn(w, p);
    // Velocidade: a do trânsito conferido ou a média planejada do roteiro.
    final speed = _etaSpeed ?? (dur > 0 ? dist / dur : 16.7);
    final secs = (left / speed).round();
    final eta = DateTime.now().add(Duration(seconds: secs));
    return tr('Chegada {0} · {1}\nFaltam {2}{3} · código {4}', [formatTime(eta), formatDuration(secs), formatDistance(left.round()), '', _code]);
  }

  /// Custo estimado da viagem para o MEU veículo: combustível (se o
  /// consumo e o preço estão em "Meu veículo") + pedágios da rota.
  double? _expCost;
  TollEstimate? _tollEst;

  Future<void> _calcRouteCost(List<(double, double)> line, int distM) async {
    final table = await TollService.instance.table();
    if (!mounted) return;
    final tolls =
        table == null ? null : estimateTolls(table.onRoute(line), _myBike);
    final f = AppSettings.instance.fuel.value;
    final fuel = f.ready && distM > 0
        ? tripEnergy(distM.toDouble(), f).cost
        : null;
    final tollTotal = tolls != null && tolls.plazas > 0 ? tolls.total : 0.0;
    final total = (fuel ?? 0) + tollTotal;
    if (kDebugMode && tolls != null) {
      for (final t in tolls.list) {
        debugPrint('Praça rota: ${t.name} key=${t.key} carro=${t.car} moto=${t.moto} '
            'nota="${tollPlazaNote(t, _myBike, formatMoney)}"');
      }
      debugPrint('Praças rota: ${tolls.plazas}, total ${tolls.total}, isentas ${tolls.free}');
    }
    setState(() {
      _tollEst = tolls;
      _expCost = total > 0 ? total : null;
    });
  }

  /// Linhas das paradas no resumo: nome, distância pela rota e chegada.
  /// Paradas da rota para o resumo (celular e carro): as que faltam, com a
  /// distância daqui e a hora prevista, e as já visitadas.
  List<({String emoji, String name, String sub, bool done, double lat, double lng})> _stopInfos() {
    final w = _isExpedition ? (_expWalker ?? _walker) : _walker;
    final p = _me, pr = _proj;
    final speed = _etaSpeed ??
        (_trip?.averageSpeed ?? 16.7);
    return [
      for (var i = 1; i < _stops.length; i++)
        () {
          final s = _stops[i];
          final done = _stopArrived.contains(s.id);
          String sub = '';
          if (!done && w != null && p != null) {
            final along = w.project(s.lat, s.lng).along;
            final left = along - (pr?.along ?? 0);
            if (left > 0) {
              final eta = DateTime.now().add(Duration(seconds: (left / speed).round()));
              sub = tr('{0} · chegada {1}', [formatDistance(left.round()), formatTime(eta)]);
            }
          }
          return (emoji: s.type.emoji, name: s.name, sub: done ? tr('Visitada') : sub,
              done: done, lat: s.lat, lng: s.lng);
        }(),
    ];
  }

  List<Widget> _stopRows() => [
        for (final s in _stopInfos())
          ListTile(
            dense: true,
            leading: Text(s.emoji, style: const TextStyle(fontSize: 22)),
            title: Text(s.name,
                style: TextStyle(
                    decoration: s.done ? TextDecoration.lineThrough : null)),
            subtitle: Text(s.sub),
            onTap: () => _focus(s.lat, s.lng),
          ),
      ];

  /// Toque no título: resumo da viagem (distância, tempo, chegada, quanto
  /// falta, combustível, pedágios e custo).
  /// Linhas do resumo da viagem (as mesmas no celular e no carro). [sep]:
  /// começa o bloco do que já foi rodado. Null = sem rota.
  ({String title, List<({IconData icon, String label, String value, bool sep})> rows})?
      _tripSummary() {
    final w = _isExpedition ? (_expWalker ?? _walker) : _walker;
    if (w == null) return null;
    final p = _me;
    final legsM = _stops.fold<int>(0, (a, s) => a + s.legDistanceM);
    final totalM = _isExpedition
        ? (legsM > 0 ? legsM : w.length.round())
        : (_trip?.distanceM ?? w.length.round());
    final totalS = _isExpedition
        ? _stops.fold<int>(0, (a, s) => a + s.legDurationS)
        : (_trip?.durationS ?? 0);
    final left = p == null ? w.length : _leftOn(w, p);
    final speed = _etaSpeed ??
        (totalS > 0 ? totalM / totalS : (_trip?.averageSpeed ?? 16.7));
    final secs = (left / speed).round();
    final eta = DateTime.now().add(Duration(seconds: secs));
    final f = AppSettings.instance.fuel.value;
    final tolls = _tollEst;
    // Calculado na hora (vale também se o consumo foi preenchido depois).
    final fuelNow = f.ready && totalM > 0 ? tripEnergy(totalM.toDouble(), f).cost : null;
    final tollNow = tolls != null && tolls.plazas > 0 ? tolls.total : 0.0;
    final costNow = (fuelNow ?? 0) + tollNow;
    // Rodado até agora (gravação da viagem) e quanto isso custou de
    // combustível, comparado ao planejado; mais os gastos registrados.
    final drivenM = _recorder?.distanceM ?? 0;
    final fuelDriven = f.ready && drivenM > 0 ? tripEnergy(drivenM, f).cost : null;
    final spent = HistoryService.instance.trips.value
        .where((t) => t.id == _recordId)
        .map((t) => totalOf(t.expenses))
        .firstOrNull;
    ({IconData icon, String label, String value, bool sep}) r(IconData i, String a, String b,
            [bool sep = false]) =>
        (icon: i, label: a, value: b, sep: sep);
    return (
      title: _isExpedition ? (_exp?.name ?? tr('Expedição')) : (_trip?.title ?? tr('Viagem')),
      rows: [
        r(Icons.straighten, tr('Distância total'), formatDistance(totalM)),
        if (totalS > 0) r(Icons.timer_outlined, tr('Tempo total previsto'), formatDuration(totalS)),
        if (_navigating) ...[
          r(Icons.flag, tr('Falta'), formatDistance(left.round())),
          r(Icons.hourglass_bottom, tr('Tempo restante'), formatDuration(secs)),
          r(Icons.schedule, tr('Chegada prevista'), formatTime(eta)),
        ],
        r(Icons.local_gas_station, tr('Combustível'),
            fuelNow != null ? formatMoney(fuelNow) : (f.ready ? '—' : tr('informe em Meu veículo'))),
        r(Icons.toll, tr('Pedágios'),
            tolls == null ? '—' : (tolls.plazas == 0 ? tr('sem pedágio') : formatMoney(tolls.total))),
        if (costNow > 0) r(Icons.payments, tr('Custo estimado'), formatMoney(costNow)),
        if (drivenM >= 100) ...[
          r(
              Icons.route,
              tr('Você já rodou'),
              totalM > 0
                  ? tr('{0} de {1}', [formatDistance(drivenM.round()), formatDistance(totalM)])
                  : formatDistance(drivenM.round()),
              true),
          if (fuelDriven != null)
            r(Icons.local_gas_station_outlined, tr('Combustível gasto (estimado)'),
                fuelNow != null && fuelNow > 0
                    ? tr('{0} de {1}', [formatMoney(fuelDriven), formatMoney(fuelNow)])
                    : formatMoney(fuelDriven)),
          if (spent != null && spent > 0)
            r(Icons.receipt_long, tr('Gastos registrados'), formatMoney(spent)),
        ],
      ],
    );
  }

  /// 06/12: o resumo da viagem também na tela do carro ("…" > Resumo).
  // -------------------------------------------- compartilhar a viagem (29/12)

  /// O que cada linha da lista aberta no carro faz.
  List<Future<void> Function()> _shareOpts = const [];
  bool _sharing = false;

  LiveInfo _liveInfo() {
    final d = _stops.length > 1 && !_arrivedAtDestination ? _stops.last : null;
    final w = _walker, p = _me;
    final going = d != null && w != null && p != null;
    return (
      dest: d?.name ?? '',
      lat: d?.lat,
      lng: d?.lng,
      eta: !going
          ? null
          : DateTime.now().add(Duration(
              seconds: (_leftOn(w, p) / max(_etaSpeed ?? _trip?.averageSpeed ?? 16.7, 1)).round())),
    );
  }

  void _sayShare(bool car, String text) =>
      car ? CarService.instance.toast(text) : _snack(text);

  /// Lista de opções: na tela do carro ou no celular. [nested]: vem logo
  /// depois de outra lista do carro (espera ela fechar).
  Future<void> _shareList(bool car, String title,
      List<({String name, String info, Future<void> Function() run})> l,
      {bool nested = false}) async {
    if (car) {
      if (nested) await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      _shareOpts = [for (final o in l) o.run];
      CarService.instance.found(title, [for (final o in l) (name: o.name, info: o.info)],
          pick: 'sharepick');
      return;
    }
    final run = await showSafeSheet<Future<void> Function()>(
      context: context,
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(title, style: Theme.of(ctx).textTheme.titleLarge)),
        for (final o in l)
          ListTile(
            title: Text(o.name),
            subtitle: o.info.isEmpty ? null : Text(o.info),
            onTap: () => Navigator.pop(ctx, o.run),
          ),
      ]),
    );
    if (run != null && mounted) await run();
  }

  /// "Compartilhar viagem": acompanhar ao vivo (link) ou viajar junto (código).
  Future<void> _shareTrip({bool car = false}) async {
    if (_sim != null || widget.simulate) {
      _sayShare(car, tr('Na simulação nada é enviado.'));
      return;
    }
    final on = LiveTrip.active.value != null;
    await _shareList(car, tr('Compartilhar viagem'), [
      if (on)
        (
          name: '⏹ ${tr('Parar de compartilhar')}',
          info: tr('O link deixa de mostrar onde você está'),
          run: () async {
            LiveTrip.stop();
            _sayShare(car, tr('Compartilhamento encerrado.'));
          }
        ),
      (
        name: '👀 ${on ? tr('Avisar mais alguém') : tr('Acompanhar ao vivo')}',
        info: tr('Veem você no mapa até chegar'),
        run: () => _shareTo(car, live: true)
      ),
      if (_isExpedition || _trip != null)
        (
          name: '👥 ${tr('Viajar junto')}',
          info: _isExpedition
              ? tr('Código: {0}', [_code])
              : tr('Sua viagem vira um comboio com código'),
          run: () => _shareTo(car, live: false)
        ),
      if (!car)
        (
          name: '⚙️ ${tr('Quem recebe')}',
          info: tr('Cadastrar pessoas e telefones'),
          run: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const ShareTripScreen()));
          }
        ),
    ]);
  }

  /// Para quem: uma pessoa cadastrada só (ou nenhuma) vai direto.
  Future<void> _shareTo(bool car, {required bool live}) async {
    final c = CompanionService.instance;
    // A conta anônima não avisa pelo UauGo; os telefones valem para todos.
    final people = AuthService.isAnonymous ? const <Companion>[] : c.people.value;
    final phones = c.phones.value;
    Future<void> go(List<Companion> a, List<PhoneContact> b) => _shareNow(car, live, a, b);
    if (people.length + phones.length <= 1) return go(people, phones);
    final each = [
      for (final p in people)
        (name: p.name, info: tr('Aviso no UauGo'), run: () => go([p], const [])),
      for (final p in phones)
        (name: p.name, info: tr('Mensagem pronta no celular'), run: () => go(const [], [p])),
    ];
    await _shareList(
        car,
        tr('Para quem?'),
        [
          (
            name: tr('Todos'),
            info: [for (final e in each) e.name].join(', '),
            run: () => go(people, phones)
          ),
          // A tela do carro mostra 6 linhas.
          ...car ? each.take(5) : each,
        ],
        nested: true);
  }

  Future<void> _shareNow(
      bool car, bool live, List<Companion> people, List<PhoneContact> phones) async {
    if (_sharing) return; // toque repetido
    _sharing = true;
    try {
      final name = widget.userName == tr('Você') ? '' : widget.userName;
      final String id, text;
      if (live) {
        final p = _me;
        if (p == null) {
          _sayShare(car, tr('Esperando o GPS. Tente de novo em instantes.'));
          return;
        }
        final info = _liveInfo();
        final t = await LiveTrip.start(widget.uid, name, p, info);
        if (t == null) {
          _sayShare(car, tr('Não consegui compartilhar. Confira a internet e tente de novo.'));
          return;
        }
        id = t;
        text = info.dest.isEmpty
            ? tr('Acompanhe minha viagem ao vivo no UauGo: {0}', [LiveTrip.link(t)])
            : tr('Estou indo para {0}. Acompanhe ao vivo no UauGo: {1}',
                [info.dest, LiveTrip.link(t)]);
      } else {
        if (AuthService.isAnonymous || name.isEmpty) {
          _sayShare(car, tr('Para viajar junto, entre com sua conta e seu nome no celular (parado).'));
          return;
        }
        final c = _isExpedition ? _code : await _createConvoy(name);
        if (c == null) {
          _sayShare(car, tr('Não foi possível criar o código. Confira a internet e tente de novo.'));
          return;
        }
        id = c;
        text = tr('Viaje junto comigo no UauGo. Em "Entrar com código", digite: {0}', [c]);
      }
      final r = await CompanionService.instance.notify(live ? 'live' : 'join', id, people);
      // Ninguém avisado: a mensagem fica pronta no celular, sempre.
      final onPhone = phones.isNotEmpty || r.sent.isEmpty;
      final msg = onPhone ? (text: text, to: phones) : null;
      final opens = !live && !_isExpedition; // este mapa vai fechar
      if (msg != null && !opens) CompanionService.instance.pending.value = msg;
      final say = [
        if (r.sent.isNotEmpty) tr('Avisei: {0}.', [r.sent.join(', ')]),
        if (r.failed.isNotEmpty) tr('Não consegui avisar: {0}.', [r.failed.join(', ')]),
        if (car && onPhone) tr('Mensagem pronta no celular.'),
      ].join(' ');
      if (say.isNotEmpty) _sayShare(car, say);
      if (live) return;
      if (car) {
        // O código na tela do carro, para ditar a quem vai junto.
        await Future<void>.delayed(const Duration(milliseconds: 800));
        CarService.instance.summary(tr('Código da viagem'),
            [(label: tr('Código'), value: id.split('').join(' '))], const []);
      } else {
        _snack(tr('Código da viagem: {0}', [id]));
      }
      if (opens) await _openConvoy(id, msg);
    } finally {
      _sharing = false;
    }
  }

  /// A viagem de agora vira comboio (sem as paradas já visitadas).
  Future<String?> _createConvoy(String name) async {
    final t = _trip;
    if (t == null) return null;
    try {
      return await ExpeditionService.instance
          .createFromTrip(
              trip: withoutVisited(t, _stopArrived), uid: widget.uid, userName: name)
          .timeout(const Duration(seconds: 25));
    } catch (e) {
      debugPrint('Viajar junto: $e');
      return null;
    }
  }

  /// Troca este mapa pelo do comboio, pelo mesmo caminho de quem entra pela
  /// tela do carro (a inicial abre e já começa a navegar).
  /// [msg]: aparece no mapa novo (neste, fecharia junto).
  Future<void> _openConvoy(String code, PendingShare? msg) async {
    await _voice.stop().timeout(const Duration(seconds: 2), onTimeout: () {}).catchError((_) {});
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r == ModalRoute.of(context));
    Navigator.of(context).pop();
    Future.delayed(const Duration(milliseconds: 700), () {
      if (msg != null) CompanionService.instance.pending.value = msg;
      CarService.instance.joinRequest.value = code;
    });
  }

  /// Mensagem pronta: aparece com o celular na mão (na frente e desbloqueado).
  void _showPending() {
    final c = CompanionService.instance;
    final s = c.pending.value;
    if (s == null || !mounted || _inBackground || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    c.pending.value = null;
    showPendingShare(context, s);
  }

  void _sendSummaryToCar() {
    final t = _tripSummary();
    if (t == null) {
      CarService.instance.toast(tr('Sem rota no momento.'));
      return;
    }
    CarService.instance.summary(
      t.title,
      [for (final x in t.rows) (label: x.label, value: x.value)],
      [for (final s in _stopInfos()) (name: '${s.emoji} ${s.name}', info: s.sub)],
    );
  }

  void _showTripSummary() {
    final t = _tripSummary();
    if (t == null) return;
    Widget row(IconData i, String a, String b) => ListTile(
          dense: true,
          leading: Icon(i),
          title: Text(a),
          trailing: Text(b,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        );
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text(t.title, style: Theme.of(ctx).textTheme.titleLarge),
            subtitle: Text(tr('Resumo da viagem')),
          ),
          for (final x in t.rows) ...[
            if (x.sep) const Divider(height: 1),
            row(x.icon, x.label, x.value),
          ],
          if (_sim == null && !widget.simulate)
            ListTile(
              leading: Icon(Icons.share_location,
                  color: LiveTrip.active.value == null ? null : Colors.deepOrange),
              title: Text(LiveTrip.active.value == null
                  ? tr('Compartilhar viagem')
                  : tr('Compartilhando ao vivo')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.pop(ctx);
                _shareTrip();
              },
            ),
          // Turismo, hospedagem e postos no destino (08/11).
          if (_stops.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.travel_explore),
              title: Text(tr('Turismo e hospedagem no destino')),
              subtitle: Text(_stops.last.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.pop(ctx);
                final d = _stops.last;
                _openNaRota(d.lat, d.lng, d.name, 0);
              },
            ),
          // Paradas da rota (as que faltam e as já visitadas), com a distância
          // daqui e a hora prevista de chegada em cada uma.
          if (_stops.length > 1) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(tr('Paradas'), style: Theme.of(ctx).textTheme.titleMedium),
            ),
            ..._stopRows(),
          ],
          // Rota normal: ver a viagem antes (simulação na tela).
          if (!_isExpedition && _trip != null && !widget.simulate)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.play_circle_outline),
                label: Text(tr('Simular esta viagem')),
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MapScreen(
                      uid: widget.uid,
                      userName: widget.userName,
                      trip: _trip,
                      simulate: true,
                    ),
                  ));
                },
              ),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  /// Próxima manobra (seta, distância, rua e, indo para uma parada, o tempo
  /// até ela). Fica no topo, junto com a chegada (pedido de 08/11; antes era
  /// uma faixa verde separada que cobria o mapa). No 3D o painel da página
  /// já mostra a manobra.
  ({IconData icon, String dist, String? stopTime, String text})? _turnInfo() {
    final nav = _nav, p = _me;
    // Mesmo topo no mapa e no 3D (pedido de 08/11): manobra, chegada e km
    // ficam sempre na faixa do topo; antes o 3D tirava a faixa e a chegada
    // sumia (a página do 3D esconde a chegada com o celular em pé).
    final show = nav != null &&
        p != null &&
        !nav.finished &&
        (_sim != null ? _simStarted : _navigating);
    if (!show) return null;
    // Mostra a próxima manobra "de verdade" (pula "Continue para...").
    var i = nav.nextIndex;
    while (i < nav.steps.length - 1 && nav.steps[i].isSilent) {
      i++;
    }
    final s = nav.steps[i];
    // Pela rota, quando houver; senão, em linha reta.
    final ra = _riderAlong;
    final d = (ra != null ? nav.routeDistanceTo(i, ra) : null) ??
        distanceMeters(p.latitude, p.longitude, s.lat, s.lng);
    // Seta conforme a curva (suave, normal, fechada, saída, bifurcação...).
    final icon = switch (s.maneuver) {
      'turn-slight-left' || 'ramp-left' || 'keep-left' => Icons.turn_slight_left,
      'turn-slight-right' || 'ramp-right' || 'keep-right' => Icons.turn_slight_right,
      'turn-sharp-left' => Icons.turn_sharp_left,
      'turn-sharp-right' => Icons.turn_sharp_right,
      'fork-left' => Icons.fork_left,
      'fork-right' => Icons.fork_right,
      'uturn-left' => Icons.u_turn_left,
      'uturn-right' => Icons.u_turn_right,
      'roundabout-left' => Icons.roundabout_left,
      final m when m.startsWith('roundabout') => Icons.roundabout_right,
      'merge' => Icons.merge,
      final m when m.contains('left') => Icons.turn_left,
      final m when m.contains('right') => Icons.turn_right,
      _ => Icons.straight,
    };
    // Próximo ponto é uma parada programada: mostra também o tempo até lá
    // (pedido de 05/11), na velocidade efetiva de agora (com trânsito).
    final trip = _trip;
    // (Sem o ponto de saída: "0 min" logo na primeira curva, 08/11.)
    final toStop = trip != null &&
        [..._stops.skip(1), ...trip.stops.skip(1)].any((st) =>
            distanceMeters(s.lat, s.lng, st.lat, st.lng) < 150);
    final stopTime = toStop
        ? formatDuration((d / (_etaSpeed ?? trip.averageSpeed)).round())
        : null;
    return (icon: icon, dist: formatDistance(d.round()), stopTime: stopTime, text: s.text);
  }

  DateTime _alertsAheadAt = DateTime(2000);

  /// Alertas à frente na rota para a tela do celular com o carro conectado
  /// (01/12, igual à aba do Waze): perigos dos pilotos, radares e pedágios,
  /// pela distância na estrada. No máximo a cada 5 s.
  void _publishAlertsAhead() {
    final now = DateTime.now();
    if (now.difference(_alertsAheadAt) < const Duration(seconds: 5)) return;
    _alertsAheadAt = now;
    final w = _walker, pr = _proj;
    if (w == null || pr == null || !CarService.instance.connected.value) return;
    final out = <(String, String, int, String)>[];
    void add(double lat, double lng, String emoji, String name, String info, {double side = 60}) {
      final q = w.project(lat, lng, after: pr.along);
      if (q.offset > side) return;
      final d = q.along - pr.along;
      if (d < 0) return;
      out.add((emoji, name, d.round(), info));
    }
    // 08/12 (Ricardo): a lista tem que ser exatamente os alertas da rota,
    // com os mesmos filtros dos avisos falados: perigo no mesmo sentido e
    // na pista da rota; radar na via da rota e virado para o nosso sentido;
    // radar marcado por piloto que já está no arquivo de radares, uma vez só.
    final me = _me;
    for (final h in _activeHazards) {
      if (me != null && !_sameSide(me, h)) continue;
      if (h.type == HazardType.fixedRadar &&
          _radarsAround.any((r) => distanceMeters(r.lat, r.lng, h.lat, h.lng) < 60)) {
        continue;
      }
      add(h.lat, h.lng, h.type.emoji, h.type.label, '', side: 30);
    }
    for (final r in _radarsAround) {
      if (r.unverified) continue;
      final d = radarAheadOnRoute(r,
          project: (a, b) => w.project(a, b, after: pr.along),
          riderAlong: pr.along, range: 1e9);
      if (d == null || !_radarOnRouteRoad(r, w)) continue;
      final name = switch (r.kind) {
        RadarKind.redLight => tr('Radar de semáforo'),
        RadarKind.section => tr('Radar de trecho'),
        RadarKind.fixed => tr('Radar de velocidade'),
      };
      out.add(('📷', name, d.round(), r.limit > 0 ? '${r.limit} km/h' : ''));
    }
    for (final t in _tollEst?.list ?? const <TollPlaza>[]) {
      if (t.pts.isEmpty) continue;
      final (a, b) = t.pts.first;
      add(a, b, '🛣️', tr('Pedágio'), t.name, side: max(120.0, t.radius));
    }
    out.sort((x, y) => x.$3.compareTo(y.$3));
    // 01/12: sem repetidos (o mesmo alerta de duas fontes, ou dois pilotos
    // marcando o mesmo ponto): mesmo nome a menos de 150 m = um só.
    final uniq = <(String, String, int, String)>[];
    for (final a in out) {
      if (uniq.any((b) => b.$2 == a.$2 && (b.$3 - a.$3).abs() < 150)) continue;
      uniq.add(a);
    }
    CarService.instance.alertsAhead.value = uniq.take(30).toList();
  }

  /// UauGo2 de testes: lista das próximas manobras para a tela do celular
  /// com o carro conectado; as já passadas saem da lista.
  void _publishUpcoming(Position p) {
    final nav = _nav;
    if (nav == null || nav.finished || !(_sim != null ? _simStarted : _navigating)) {
      CarService.instance.upcoming.value = const [];
      CarService.instance.alertsAhead.value = const [];
      return;
    }
    _publishAlertsAhead();
    final ra = _riderAlong;
    final list = <(String, String, int)>[];
    for (var j = nav.nextIndex; j < nav.steps.length && list.length < 15; j++) {
      final s = nav.steps[j];
      if (s.isSilent && j < nav.steps.length - 1) continue;
      final d = (ra != null ? nav.routeDistanceTo(j, ra) : null) ??
          distanceMeters(p.latitude, p.longitude, s.lat, s.lng);
      list.add((s.maneuver, s.text, d.round()));
    }
    CarService.instance.upcoming.value = list;
  }

  /// Verde da barra da manobra (o mesmo do Android Auto e do CarPlay).
  static const _navGreen = Color(0xFF1E6B3C);

  /// Menu da expedição (roteiro, veículo, código, sair do grupo).
  Widget _expeditionMenu() => PopupMenuButton<String>(
              tooltip: tr('Mais opções'),
              onSelected: (v) {
                switch (v) {
                  case 'plan':
                    _openPlan();
                  case 'bike':
                    _editBike();
                  case 'code':
                    _copyCode();
                  case 'share':
                    _shareTrip();
                  default:
                    _leave();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'plan',
                    child: ListTile(
                        leading: const Icon(Icons.route), title: Text(tr('Roteiro')))),
                PopupMenuItem(
                    value: 'bike',
                    child: ListTile(
                        leading: Icon(_myBike.style.icon), title: Text(tr('Meu veículo')))),
                PopupMenuItem(
                    value: 'code',
                    child: ListTile(
                        leading: const Icon(Icons.share), title: Text(tr('Copiar código')))),
                PopupMenuItem(
                    value: 'share',
                    child: ListTile(
                        leading: const Icon(Icons.share_location),
                        title: Text(tr('Compartilhar viagem')))),
                PopupMenuItem(
                    value: 'leave',
                    child: ListTile(
                        leading: const Icon(Icons.logout),
                        title: Text(tr('Sair da expedição')))),
              ],
            );

  /// Altura do cartão verde (_turnRow): as linhas de _turnTitle (deitado
  /// 1 + 1, em pé 2 + 1) no tamanho de letra do celular, com o respiro.
  double _turnH(BuildContext context, bool landscape) {
    final ts = MediaQuery.textScalerOf(context);
    // Deitado também cabem 2 linhas da manobra (05/12: cortava a rua).
    final lines = landscape ? 2 * 18 * 1.1 + 14 * 1.2 : 2 * 20 * 1.1 + 16 * 1.2;
    return max(52.0, ts.scale(lines) + 20);
  }

  /// Onde começa o espaço livre no topo do mapa: abaixo do cartão verde
  /// navegando (05/12, sem a barra de cima); senão, logo abaixo da barra.
  double _topFree(BuildContext context, bool landscape) => _turnInfo() == null
      ? 8
      : _turnTop(context, landscape) + (_turnRowH ?? _turnH(context, landscape)) + 8;

  /// Topo da linha do cartão verde. Em pé, um pouco mais abaixo (05/12).
  double _turnTop(BuildContext context, bool landscape) =>
      MediaQuery.viewPaddingOf(context).top + (landscape ? 8 : 24);

  /// Altura medida da linha do cartão verde (cresce com textos longos).
  double? _turnRowH;

  /// Altura reservada embaixo para o cartão branco da chegada (com a folga).
  double _arrivalH(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(22 * 1.1 + 15 * 1.2) + 16 + 16 +
      // Deitado: um pouco mais alto (e mais estreito), 05/12.
      (MediaQuery.of(context).orientation == Orientation.landscape ? 14 : 0);

  /// Linha do topo navegando (05/12, desenho do Ricardo): voltar, o cartão
  /// VERDE da manobra flutuando em cima à esquerda e, à direita,
  /// Configurações, menu da expedição e Sair.
  /// Velocímetro (toque: alertas de velocidade; segurar: corrigir o limite).
  Widget _speedoWidget() => ValueListenableBuilder<SpeedAlertSettings>(
        valueListenable: _speedSvc.settings,
        builder: (_, s, __) {
          final kmh = _me == null ? null : _speedMs * 3.6;
          return Speedometer(
            kmh: kmh,
            limit: _roadLimit,
            level: kmh == null
                ? SpeedLevel.normal
                : SpeedAlerter.level(kmh, _roadLimit, s.personalMax),
            onTap: _showSpeedSettings,
            onLongPress: _editRoadSpeed,
            // 23/11: o velocímetro do 3D é o oficial de todos os modos.
            hud: true,
          );
        },
      );

  /// Largura do cartão verde deitado: fixa, para o aviso caber ao lado.
  // 15/12 (desenho do Ricardo): mais estreito, deixa o mapa à vista.
  static const double _kTurnWLand = 300;

  /// Deitado navegando: avisos compactos na linha do cartão verde.
  bool get _topCompact =>
      _turnInfo() != null && MediaQuery.of(context).orientation == Orientation.landscape;

  /// Aviso compacto (deitado navegando): uma linha da altura do cartão
  /// verde: emoji, nome e metros, botões pequenos e o X.
  Widget _compactBanner({
    required Color color,
    required String emoji,
    required String title,
    String? dist,
    List<Widget> actions = const [],
    required VoidCallback onClose,
    Color fg = Colors.black,
    ShapeBorder? shape,
    VoidCallback? onTap,
  }) {
    return Material(
      color: color,
      elevation: 6,
      shape: shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
          child: Row(children: [
            Text(emoji, style: const TextStyle(fontSize: 24)),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.bold, height: 1.1)),
                    if (dist != null)
                      Text(dist,
                          maxLines: 1,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(color: fg, fontSize: 20, fontWeight: FontWeight.w900, height: 1.1)),
                  ]),
            ),
            ...actions,
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 40, height: 44),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.close, color: fg),
              onPressed: onClose,
            ),
          ]),
        ),
      ),
    );
  }

  /// Botão pequeno (👍/👎, Sim/Não) do aviso compacto.
  Widget _compactAction(String label, Color bg, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(label,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _turnRow(bool landscape) {
    final h = _turnH(context, landscape);
    // Mede a linha depois de desenhar: as faixas, o velocímetro (deitado) e
    // o minimapa começam logo abaixo dela.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final got = _kTurnRow.currentContext?.size?.height;
      if (mounted && got != null && (got - (_turnRowH ?? 0)).abs() > 1) {
        setState(() => _turnRowH = got);
      }
    });
    // Botões redondos compactos: sobra largura para a manobra.
    Widget round(IconData icon, String tip, VoidCallback onTap) => Material(
          color: Colors.white,
          shape: const CircleBorder(),
          elevation: 4,
          child: IconButton(
            tooltip: tip,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            padding: EdgeInsets.zero,
            icon: Icon(icon, color: Colors.black87, size: 24),
            onPressed: onTap,
          ),
        );
    final card = Material(
      color: _navGreen,
      elevation: 4,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _showTripSummary,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
          child: _turnTitle(landscape),
        ),
      ),
    );
    final back = round(Icons.arrow_back, tr('Voltar'), () => Navigator.maybePop(context));
    final right = <Widget>[
      round(Icons.settings, tr('Configurações'), _openSettings),
      if (_isExpedition)
        Material(color: Colors.white, shape: const CircleBorder(), elevation: 4,
            child: IconTheme.merge(
                data: const IconThemeData(color: Colors.black87), child: _expeditionMenu())),
      const SizedBox(width: 4),
      _exitNavButton(),
    ];
    // 08/12 (foto do Ricardo): em pé na expedição o menu ⋮ a mais apertava
    // o cartão verde e o texto da manobra ficava cortado ("Vire à esque…").
    // Os botões ficam numa linha e o cartão desce, na largura toda.
    if (!landscape && _isExpedition) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [back, const Spacer(), ...right]),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: h, minWidth: double.infinity),
          child: card,
        ),
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      back,
      const SizedBox(width: 4),
      Expanded(
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: landscape
                ? BoxConstraints.tightFor(width: _kTurnWLand).copyWith(minHeight: h)
                : BoxConstraints(maxWidth: 520, minHeight: h),
            child: card,
          ),
        ),
      ),
      const SizedBox(width: 4),
      ...right,
    ]);
  }

  /// Barra de cima navegando (VERDE, letra branca, 04/12): seta, a rua da
  /// próxima manobra em letra grande e "em 800 m" embaixo. O mesmo desenho
  /// no mapa e no 3D, em pé e deitado.
  Widget _turnTitle(bool landscape) {
    final t = _turnInfo()!;
    final sub = [tr('em {0}', [t.dist]), if (t.stopTime != null) t.stopTime!].join(' · ');
    return IconTheme.merge(
      data: const IconThemeData(color: Colors.white),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Row(children: [
          Icon(t.icon, size: landscape ? 34 : 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: landscape ? 18 : 20,
                          fontWeight: FontWeight.w900,
                          height: 1.1)),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: landscape ? 14 : 16,
                          fontWeight: FontWeight.w700,
                          height: 1.2)),
                ]),
          ),
        ]),
      ),
    );
  }

  /// Tempo, km e hora de chegada separados para o cartão branco (null na
  /// expedição/simulação: lá vai o texto de sempre).
  ({String time, String km, String eta})? _etaParts() {
    final w = _walker, p = _me, trip = _trip;
    if (_isExpedition || widget.simulate || w == null || trip == null) return null;
    final left = p == null ? w.length : _leftOn(w, p);
    final secs = (left / (_etaSpeed ?? trip.averageSpeed)).round();
    return (
      time: formatDuration(secs),
      km: formatDistance(left.round()),
      eta: formatTime(DateTime.now().add(Duration(seconds: secs))),
    );
  }

  /// "Chegada e dados" (04/12, foto de referência): cartão BRANCO com o
  /// tempo em verde e grande e "5,4 km · Chegada 15:41" embaixo (na
  /// expedição, também o código). Um componente só para mapa e 3D, em pé e
  /// deitado, celular e tablet. Toque: resumo da viagem.
  Widget _arrivalCard() {
    final parts = _etaParts();
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final next = landscape ? _nextStopParts() : null;
    // 15/12 (desenho do Ricardo, deitado): "1:37  Faltam 110 km  Chegada
    // 22:10" numa linha e, embaixo, a próxima parada da rota (se houver).
    final Widget? nextLine = next == null
        ? null
        : Text(tr('Próxima parada em {0} ~ {1}', [next.km, next.time]),
            maxLines: 1,
            style: const TextStyle(
                color: Colors.black87, fontSize: 15, fontWeight: FontWeight.w700, height: 1.2));
    if (landscape) {
      // 15/12 (Ricardo: limitar o cartão, mas sem cortar a descrição): na
      // expedição o texto vai em duas linhas ("Chegada · tempo" e "Faltam ·
      // código"), cada uma inteira; só diminui a letra se não couber.
      final Widget first = parts == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final line in (_isExpedition ? _expeditionSubtitle() : _etaText()).split('\n'))
                  Text(line,
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(
                          color: Colors.black, fontSize: 16, fontWeight: FontWeight.w800, height: 1.25)),
              ])
          : Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic, children: [
              Text(parts.time,
                  style: const TextStyle(
                      color: Colors.black, fontSize: 17, fontWeight: FontWeight.w800, height: 1.1)),
              const SizedBox(width: 22),
              Text(tr('Faltam {0}', [parts.km]),
                  style: const TextStyle(
                      color: Colors.black87, fontSize: 16, fontWeight: FontWeight.w700, height: 1.1)),
              const SizedBox(width: 14),
              Text(tr('Chegada {0}', [parts.eta]),
                  style: const TextStyle(
                      color: Colors.black, fontSize: 22, fontWeight: FontWeight.w900, height: 1.1)),
            ]);
      return _arrivalFrame(Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [first, if (nextLine != null) ...[const SizedBox(height: 4), nextLine]]));
    }
    final Widget body = parts == null
        ? Text((_isExpedition ? _expeditionSubtitle() : _etaText()).replaceAll('\n', ' · '),
            maxLines: 1,
            style: const TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.w800))
        : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(parts.time,
                maxLines: 1,
                style: const TextStyle(
                    color: _navGreen, fontSize: 22, fontWeight: FontWeight.w900, height: 1.1)),
            Text(tr('{0} · Chegada {1}', [parts.km, parts.eta]),
                maxLines: 1,
                style: const TextStyle(
                    color: Colors.black87, fontSize: 15, fontWeight: FontWeight.w700, height: 1.2)),
          ]);
    return _arrivalFrame(body);
  }

  /// Próxima parada do meio da rota à frente: distância e tempo até ela.
  ({String km, String time})? _nextStopParts() {
    final w = _walker, pr = _proj;
    if (w == null || pr == null || pr.offset > 250) return null;
    final speed = _etaSpeed ?? _trip?.averageSpeed ?? 16.7;
    for (var i = 1; i < _stops.length - 1; i++) {
      if (_stopArrived.contains(_stops[i].id)) continue;
      final a = _stopAlong(i);
      if (a == null || a <= pr.along) continue;
      final d = a - pr.along;
      return (km: formatDistance(d.round()), time: formatDuration((d / max(speed, 1)).round()));
    }
    return null;
  }

  /// Moldura branca do cartão da chegada (toque: resumo da viagem).
  /// Onde começa (x na tela) a fileira de baixo à direita (Alerta, SOS,
  /// Pedidos), medida depois de desenhar.
  double? _bottomRowLeft;

  /// 15/12 (foto do Ricardo, iPhone deitado na 1.2.90): o cartão da chegada
  /// (42% da tela) cobria o botão amarelo do Alerta. Agora termina antes da
  /// fileira de botões de baixo.
  double _arrivalW(BuildContext context) {
    final left = _sideInset(MediaQuery.viewPaddingOf(context).left) + 8;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final b = _kBottomLeft.currentContext?.findRenderObject();
      double? x;
      if (b is RenderBox && b.attached && b.hasSize) {
        final l = b.localToGlobal(Offset.zero).dx;
        if (l.isFinite) x = l;
      }
      if ((x ?? -1) != (_bottomRowLeft ?? -1) &&
          (x == null || _bottomRowLeft == null || (x - _bottomRowLeft!).abs() > 1)) {
        setState(() => _bottomRowLeft = x);
      }
    });
    var w = min(MediaQuery.sizeOf(context).width * 0.42, 400.0);
    final rowLeft = _bottomRowLeft;
    if (rowLeft != null) w = min(w, rowLeft - 10 - left);
    return max(160.0, w);
  }

  Widget _arrivalFrame(Widget body) {
    return Padding(
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.white,
        elevation: 4,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _showTripSummary,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(children: [
              Expanded(
                child: FittedBox(
                    fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: body),
              ),
              // Alguém está vendo esta viagem: sempre à vista (29/12).
              if (LiveTrip.active.value != null)
                Icon(Icons.share_location,
                    color: Colors.deepOrange, semanticLabel: tr('Compartilhando ao vivo')),
            ]),
          ),
        ),
      ),
    );
  }

  /// Barra da simulação: pausar, 1x/5x/20x, visão, encerrar e linha do tempo.
  Widget _simControls() {
    final sim = _sim!;
    // Celular deitado: uma linha só e meia tela (antes ocupava metade da
    // altura e escondia o mapa e o 3D, bateria de testes em SP, 06/11).
    final compact = MediaQuery.of(context).orientation == Orientation.landscape;
    final Widget play = ValueListenableBuilder<bool>(
              valueListenable: sim.paused,
              builder: (_, paused, __) => IconButton.filled(
                iconSize: 32,
                tooltip: paused ? tr('Continuar') : tr('Pausar'),
                onPressed: () {
                  if (!_simStarted) {
                    _startSimulation();
                  } else if (sim.finished) {
                    sim.restart();
                    _stopArrived.clear();
                    _stopNearAnnounced.clear();
                    _navSynced = false;
                  } else {
                    sim.paused.value = !paused;
                  }
                },
                icon: Icon(sim.finished
                    ? Icons.replay
                    : paused
                        ? Icons.play_arrow
                        : Icons.pause),
              ),
            );
    final Widget speed = ValueListenableBuilder<int>(
                valueListenable: sim.multiplier,
                builder: (_, m, __) => SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1x')),
                    ButtonSegment(value: 5, label: Text('5x')),
                    ButtonSegment(value: 20, label: Text('20x')),
                  ],
                  selected: {m},
                  onSelectionChanged: (s) => sim.multiplier.value = s.first,
                ),);
    // Mesma troca do botão 3D/mapa (antes este ícone ia para a visão "de
    // cima", o botão do cubo sumia e não dava para voltar ao 3D, 11/11).
    final Widget view = IconButton(
              tooltip: _show3d ? tr('Ver o mapa') : tr('Ver em 3D'),
              onPressed: _toggle3dMap,
              icon: _show3d ? const Icon(Icons.map_outlined) : const _Label3d(),
            );
    final Widget timeline = ValueListenableBuilder<double>(
            valueListenable: sim.progress,
            builder: (_, v, __) => Slider(
              value: v.clamp(0.0, 1.0),
              // Arrastando: só move a moto (sem avisos dos pontos do meio do
              // caminho; antes falava radar, parada e "metade" de tudo que
              // passava e ficava perdido, 10/11).
              onChangeStart: (_) {
                _simSeeking = true;
                _voice.stop();
              },
              onChanged: (x) {
                sim.seek(x);
                _afterSimJump();
              },
              onChangeEnd: (_) {
                // Pulou no tempo: recomeça narração e avisos do ponto novo.
                _navSynced = false;
                _stopArrived.clear();
                _stopNearAnnounced.clear();
                _radarSpoken.clear();
                _poiSpoken.clear();
                _halfwaySaid = false;
                _stretchAnnounced.clear();
                _announced.clear();
                _clearAlertBanners();
                _voice.stop();
                _markPassedAfterJump();
                _limitTracker.reset();
                _fixCarry.reset();
                _limitProfile = null;
                _roadLimit = null;
                _simSeeking = false;
              },
            ),
          );
    final Widget close = IconButton(
      tooltip: tr('Encerrar simulação'),
      color: Colors.red,
      onPressed: _endSimulation,
      icon: const Icon(Icons.close),
    );
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(16),
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: compact ? const EdgeInsets.all(2) : const EdgeInsets.fromLTRB(4, 4, 12, 4),
        child: compact
            ? Row(children: [
                play,
                SizedBox(width: 170, child: speed),
                view,
                Expanded(child: timeline),
                if (_simStarted) close,
              ])
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  play,
                  const SizedBox(width: 8),
                  Expanded(child: speed),
                  view,
                ]),
                if (_simStarted)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.red),
                      onPressed: _endSimulation,
                      icon: const Icon(Icons.close),
                      label: Text(tr('Encerrar simulação'),
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                timeline,
              ]),
      ),
    );
  }

  /// Sozinho não há grupo para avisar: telefones de emergência e
  /// compartilhar a localização com quem você quiser.
  /// Mensagem de socorro com o link da posição no Google Maps.
  String _sosText(Position p) => '🆘 Preciso de ajuda. Estou aqui: '
      'https://www.google.com/maps/search/?api=1&query='
      '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';

  /// Liga o compartilhamento em tempo real e monta o pedido de ajuda. Não
  /// espera o GPS: a página do link mostra a posição assim que ela chegar.
  String _sosMessage() {
    final link = LiveSos.start(widget.uid, widget.userName, first: _me);
    final me = _me;
    return '🆘 Preciso de ajuda. Minha localização em tempo real: $link'
        '${me == null ? '' : '\n\n${_sosText(me)}'}';
  }

  /// SOS por SMS (23/11, antes WhatsApp): abre o app de mensagens do
  /// celular com o número do contato de emergência e a mensagem (com a
  /// localização) já escritos; o piloto só toca em Enviar. Não usa a
  /// permissão de enviar SMS sozinho (a Play só libera para apps de SMS) e
  /// nunca diz que foi enviado: quem envia é o app de mensagens.
  Future<bool> _openSosSms(String number) async {
    final msg = _sosMessage();
    var ok = false;
    if (Platform.isAndroid) {
      // Android: o app de SMS padrão, direto (sem "Abrir com").
      try {
        ok = await const MethodChannel('uaugo/device')
                .invokeMethod<bool>('openSms', {'number': '+$number', 'body': msg}) ??
            false;
      } catch (_) {}
    }
    if (!ok) {
      // iPhone (separa o texto com "&") ou se o Android falhar.
      final sep = Platform.isIOS ? '&' : '?';
      try {
        ok = await launchUrl(
            Uri.parse('sms:+$number${sep}body=${Uri.encodeComponent(msg)}'),
            mode: LaunchMode.externalApplication);
      } catch (_) {}
    }
    if (!mounted) return ok;
    if (ok) {
      _snack(tr('SOS pronto no app de mensagens: toque em Enviar.'));
    } else {
      _snack(tr('Não foi possível abrir o app de mensagens (SMS).'));
    }
    return ok;
  }

  /// Contato de emergência em formato internacional, com o DDI do país dele.
  String _sosNumber(String fone) => EmergencyService.instance
      .international(fone, AppSettings.instance.emergencyCountry);

  String? _sosPhone(String? fone) => fone == null ? null : '+${_sosNumber(fone)}';

  /// Segurou o SOS: pede ajuda direto, sem passar pelas opções.
  void _sosHold() {
    HapticFeedback.heavyImpact();
    if (_isExpedition) {
      _sendSos(); // grupo + contato
      return;
    }
    if (!_sosToContact()) {
      _snack(tr('Cadastre um contato de emergência em Configurações para pedir ajuda segurando o SOS.'));
      _showEmergency(openChat: false);
    }
  }

  /// Abre o SMS para o contato de emergência com a mensagem e a localização.
  /// false se não houver contato cadastrado. Se o SMS não abrir, mostra as
  /// opções de emergência (números do país, vindos do servidor).
  bool _sosToContact() {
    final contact = AppSettings.instance.emergencyContact.value;
    if (contact == null) return false;
    _openSosSms(_sosNumber(contact.$2)).then((ok) {
      if (!ok && mounted) _showEmergency(openChat: false);
    });
    return true;
  }

  /// Opções de emergência. [openChat]: também abre o SMS para o contato.
  void _showEmergency({bool openChat = true}) {
    HapticFeedback.heavyImpact();
    if (openChat) _sosToContact();
    final me = _me;
    if (me != null) EmergencyService.instance.update(me.latitude, me.longitude);
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(Icons.emergency, color: Colors.red, size: 36),
            title: Text(tr('Emergência'),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          ),
          // SOS com localização em tempo real ligado: "Estou bem" fica aqui,
          // nas opções do SOS (sem faixa no mapa, pedido do Ricardo 16/11).
          ValueListenableBuilder<String?>(
            valueListenable: LiveSos.active,
            builder: (_, token, __) => token == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        minimumSize: const Size.fromHeight(52),
                        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      icon: const Icon(Icons.check_circle),
                      label: Text(tr('Estou bem: parar a localização em tempo real')),
                      onPressed: () {
                        LiveSos.stop();
                        Navigator.pop(ctx);
                        _snack(tr('Localização em tempo real desligada.'));
                      },
                    ),
                  ),
          ),
          for (final (num, label) in EmergencyService.instance.numbers)
            ListTile(
              leading: const Icon(Icons.call),
              title: Text('$num · $label'),
              onTap: () => launchUrl(Uri.parse('tel:${Uri.encodeComponent(num)}')),
            ),
          // Contato de emergência (Configurações): um toque avisa por SMS.
          if (AppSettings.instance.emergencyContact.value != null)
            Builder(builder: (_) {
              final (nome, fone) = AppSettings.instance.emergencyContact.value!;
              return ListTile(
                leading: const Icon(Icons.contact_emergency, color: Color(0xFF25D366), size: 30),
                title: Text(tr('Avisar {0} por SMS', [nome]),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(tr('Mensagem pronta com a sua localização')),
                onTap: () => _openSosSms(_sosNumber(fone)),
              );
            }),
          // Direto no WhatsApp (a pessoa escolhe o contato); a lista de
          // compartilhar do Android às vezes nem mostra o WhatsApp.
          ListTile(
            leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
            title: Text(tr('Enviar minha localização pelo WhatsApp')),
            onTap: () async {
              final text = _sosMessage();
              final ok = await launchUrl(
                  Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'),
                  mode: LaunchMode.externalApplication);
              if (!ok) SharePlus.instance.share(ShareParams(text: text));
            },
          ),
          ListTile(
            leading: const Icon(Icons.share_location),
            title: Text(tr('Enviar por outro app (SMS, Telegram...)')),
            onTap: () => SharePlus.instance.share(ShareParams(text: _sosMessage())),
          ),
        ]),
      ),
    );
  }
}

/// Comboio: vista de cima. Solo: primeira pessoa, olhando a estrada.
enum _MapView { convoy, solo }

/// v2: como a navegação mostra a estrada 3D.
enum _Mode3d {
  always('3D sempre', 'Estrada em 3D o tempo todo', Icons.view_in_ar),
  map('Mapa', 'Mapa de cima o tempo todo', Icons.map),
  exits('Mapa + 3D nas saídas', 'Mapa normal; vira 3D 400 m antes e até 400 m depois de saídas, bifurcações e rotatórias', Icons.alt_route);

  const _Mode3d(this._label, this._hint, this.icon);
  /// Opções no seletor. "Nas saídas" fica oculto por enquanto (08/11).
  static const shown = [always, map];
  final String _label;
  final String _hint;
  final IconData icon;
  String get label => tr(_label);
  String get hint => tr(_hint);
}

/// Botão 3D (12/11): "3D" em itálico forte com uma estradinha em
/// perspectiva embaixo (o "D" e a estrada em laranja, cores da marca).
/// O mesmo desenho vai no carro (res/drawable/car_3d_text.xml).
class _Label3d extends StatelessWidget {
  const _Label3d();

  @override
  Widget build(BuildContext context) {
    final c = IconTheme.of(context).color ?? Colors.white;
    return SizedBox(
      width: 34,
      height: 30,
      child: CustomPaint(painter: _Road3dPainter(c), child: Align(
        alignment: const Alignment(0, -0.55),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: '3', style: TextStyle(color: c)),
            const TextSpan(text: 'D', style: TextStyle(color: Color(0xFFFF7A1A))),
          ]),
          style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              height: 1,
              letterSpacing: -0.5),
        ),
      )),
    );
  }
}

/// Estrada em perspectiva embaixo do "3D".
class _Road3dPainter extends CustomPainter {
  _Road3dPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final y0 = s.height * 0.70, y1 = s.height;
    final road = Path()
      ..moveTo(s.width * 0.40, y0)
      ..lineTo(s.width * 0.60, y0)
      ..lineTo(s.width * 0.92, y1)
      ..lineTo(s.width * 0.08, y1)
      ..close();
    canvas.drawPath(road, Paint()..color = const Color(0xFFFF7A1A));
    // Faixa central tracejada.
    final dash = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(s.width / 2, y0 + 1.5), Offset(s.width / 2, y0 + 3.5), dash);
    canvas.drawLine(Offset(s.width / 2, y0 + 6), Offset(s.width / 2, y1 - 0.5), dash);
  }

  @override
  bool shouldRepaint(_Road3dPainter old) => old.color != color;
}
