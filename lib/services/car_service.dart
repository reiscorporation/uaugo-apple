// ============================================================================
// car_service.dart — Modo carro (Android Auto)
//
// O que faz: Manda para a tela do carro (android/.../CarBridge.kt, canal
//   "uaugo/car") a próxima manobra, a chegada, a rota e a posição; recebe os
//   botões do carro (Radar, Perigo, Encerrar). Com o carro conectado e
//   navegando, o mapa mantém GPS, voz e avisos mesmo com o celular bloqueado.
//   Destinos (casa, salvos, recentes) vão para a lista do carro; com o carro
//   conectado e o celular apagado, as telas continuam sendo montadas
//   (quadros forçados): escolher destino no carro abre a rota sem desbloquear.
// Quem usa: MapScreen.
// ============================================================================

import '../logic/coordinates.dart';
import '../map/offline_map.dart';
import '../map/uau_map_style.dart' show uauMapStyle;
import '../map/map_source.dart';
import 'emergency_service.dart';
import '../logic/open_status.dart';
import 'dart:typed_data';
import 'dart:async';

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import '../widgets/bike_marker.dart';
import '../logic/route_window.dart';
import 'keep_trying.dart';
import '../models/bike.dart';
import 'profile_service.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../models/hazard.dart';
import 'auth_service.dart';
import 'hazard_service.dart';
import '../l10n/i18n.dart';
import 'app_settings.dart';
import 'car_settings.dart';
import 'places_service.dart';
import 'entrances_service.dart';
import '../logic/address_street.dart';
import '../logic/entrances.dart';
import 'osm_hours_service.dart';
import 'recent_places_service.dart';
import 'saved_places_service.dart';
import 'shared_place_service.dart';
import '../screens/terms_screen.dart';
import 'user_service.dart';
import 'location_service.dart';
import 'minimized_trip.dart';
import 'voice_command_service.dart';
import '../logic/alert_intent.dart' show alertFromSpeech;
import '../logic/find_places.dart' show cleanFindQuery;

class CarService {
  CarService._();
  static final instance = CarService._();

  static const _ch = MethodChannel('uaugo/car');

  /// A tela do carro está aberta.
  final connected = ValueNotifier<bool>(false);

  /// Próximas manobras (tipo, texto, metros até ela), da mais perto à mais
  /// longe; as já passadas saem. Usada só na tela do celular do UauGo2 de
  /// testes com o carro conectado (na Play o celular fica só com o aviso:
  /// regra "Visual info on phone" do Android Auto, 13/11).
  final upcoming = ValueNotifier<List<(String, String, int)>>(const []);

  /// Alertas à frente na rota (01/12, como a aba do Waze no celular com o
  /// carro conectado): (emoji, nome, metros pela estrada, detalhe).
  final alertsAhead = ValueNotifier<List<(String, String, int, String)>>(const []);

  /// Botões do carro: "radar", "hazard", "stop".
  final _actions = StreamController<String>.broadcast();
  Stream<String> get actions => _actions.stream;

  /// 09/12: leituras do GPS da cena do CarPlay (seguem com o iPhone
  /// bloqueado). O mapa usa quando o GPS do app para.
  final _carGps = StreamController<Position>.broadcast();
  Stream<Position> get carGps => _carGps.stream;

  /// 09/12 (Ricardo): entrar num comboio pela tela do carro (Android Auto e
  /// CarPlay). A tela inicial ouve e entra, como o botão do celular.
  final joinRequest = ValueNotifier<String?>(null);

  /// O mapa está aberto (é ele quem ouve os botões do carro).
  bool get mapOpen => _actions.hasListener;

  /// Código de expedição digitado na busca do carro ("ABCD2345"): mesmas
  /// letras e números que o app usa (sem I, O, 0 e 1), 6 ou 8 caracteres.
  static String? expeditionCode(String text) {
    final t = text.trim().toUpperCase().replaceAll(' ', '');
    return RegExp(r'^([A-HJ-NP-Z2-9]{6}|[A-HJ-NP-Z2-9]{8})$').hasMatch(t) ? t : null;
  }

  /// 08/12: o UauGo está aparecendo na tela do carro (Android Auto). A
  /// trava do celular vale só assim; conectado com outro app na tela, solta.
  final onCarScreen = ValueNotifier<bool>(false);

  bool _started = false;
  String _routeSig = '';
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  /// A próxima [update] sai na hora (ex.: trocou Solo/Comboio no carro).
  void updateNow() => _last = DateTime.fromMillisecondsSinceEpoch(0);

  void init() {
    if (_started) return;
    _started = true;
    _ch.setMethodCallHandler((c) async {
      if (c.method != 'gps') keepScreensMoving();
      if (c.method == 'action') {
        final a = c.arguments as String;
        // Busca de destino feita no carro: o app procura e responde (com o
        // mapa aberto ou não).
        if (a.startsWith('search:')) {
          _searchFromCar(a.substring(7));
          return;
        }
        // Lugares enquanto digita no CarPlay (07/12).
        if (a.startsWith('livesearch:')) {
          _searchFromCar(a.substring(11), live: true);
          return;
        }
        if (a.startsWith('place:')) {
          _placeFromCar(a.substring(6));
          return;
        }
        if (a.startsWith('arrivepick:')) {
          _arrivePick(int.tryParse(a.substring(11)) ?? -1);
          return;
        }
        debugPrint('Carro: $a (mapa aberto: ${_actions.hasListener}, '
            'app: ${WidgetsBinding.instance.lifecycleState})');
        // Mapa aberto no celular: ele cuida. Senão, os botões ainda valem.
        if (_actions.hasListener) {
          _actions.add(a);
        } else {
          _handleWithoutMap(a);
        }
      }
      if (c.method == 'gps') {
        final v = (c.arguments as List).cast<num>();
        if (v.length >= 10) {
          final p = Position(
            latitude: v[0].toDouble(),
            longitude: v[1].toDouble(),
            accuracy: v[2].toDouble(),
            altitude: v[3].toDouble(),
            altitudeAccuracy: v[4] < 0 ? 0 : v[4].toDouble(),
            heading: v[5].toDouble(),
            headingAccuracy: v[6] < 0 ? 0 : v[6].toDouble(),
            speed: v[7] < 0 ? 0 : v[7].toDouble(),
            speedAccuracy: v[8] < 0 ? 0 : v[8].toDouble(),
            timestamp: DateTime.fromMillisecondsSinceEpoch(v[9].toInt()),
          );
          LocationService.last = p;
          _carGps.add(p);
        }
        return;
      }
      // 08/12: o UauGo aparecendo na tela do carro (a trava do celular).
      if (c.method == 'visible') onCarScreen.value = c.arguments == true;
      if (c.method == 'connected') {
        // Carro (re)conectado: manda a rota e os pins de novo (a tela do
        // carro pode ter sido recriada e ficava sem o trajeto).
        if (c.arguments == true) {
          _routeSig = '';
          _poisSig = '';
          _hazardsSig = '';
          _membersSig = '';
          _groupSig = '';
        }
        connected.value = c.arguments == true;
        if (c.arguments == true) {
          _sendVehicle();
          sendLayout();
        }
      }
    });
    _ch.invokeMethod<bool>('connected').then((v) {
      connected.value = v == true;
      if (v == true) {
        _sendVehicle();
        sendLayout();
      }
    },
        onError: (_) {});
    connected.addListener(_onConnected);
    // Internet caiu ou voltou: o mapa do carro troca junto.
    OfflineMap.active.addListener(() {
      if (connected.value) _sendMapStyle();
    });
    _ch.invokeMethod<bool>('visible').then((v) => onCarScreen.value = v == true,
        onError: (_) {});
    // Segurança (23/11): com a trava na tela, confere a cada 5 s se o carro
    // ainda está conectado (se o aviso de desconexão se perder, a tela do
    // celular volta sozinha).
    Timer.periodic(const Duration(seconds: 5), (_) {
      if (!connected.value) return;
      _ch.invokeMethod<bool>('connected').then((v) {
        if (v != true && connected.value) connected.value = false;
      }, onError: (_) {});
      _ch.invokeMethod<bool>('visible').then((v) => onCarScreen.value = v == true,
          onError: (_) {});
    });
    SavedPlacesService.instance.places.addListener(sendDestinations);
  }

  Timer? _frames;

  /// Celular apagado ou bloqueado: o Android (e o iPhone) para de montar as telas, e a rota
  /// pedida no carro só começava ao desbloquear. Com o carro conectado,
  /// força um quadro a cada 0,5 s enquanto o app não está na frente.
  void _onConnected() {
    _frames?.cancel();
    _frames = null;
    if (!connected.value) return;
    sendDestinations();
    _sendStoredExpeditions();
    _sendMapStyle();
    // 15/12: no iPhone quem desenha com o celular bloqueado é o UauBinding
    // (background_frames.dart), sem depender do aviso de "saiu da tela" (com
    // o CarPlay ativo ele pode não chegar). Dois relógios ao mesmo tempo
    // atrapalhavam um ao outro.
    if (defaultTargetPlatform == TargetPlatform.iOS) return;
    keepScreensMoving();
    _frames = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) return;
      final now = DateTime.now();
      if (now.isAfter(_busyUntil) &&
          now.difference(_lastFrame) < const Duration(seconds: 5)) {
        return;
      }
      _lastFrame = now;
      SchedulerBinding.instance.scheduleForcedFrame();
    });
  }

  DateTime _busyUntil = DateTime(2000);
  DateTime _lastFrame = DateTime(2000);

  /// Pedido no carro (toque ou voz): as telas do celular apagado andam
  /// rápido por 20 s, para a rota abrir logo. 28/12 (Ricardo: celular quente
  /// com a tela apagada): fora disso, um quadro a cada 5 s basta (antes a
  /// tela inteira era refeita 2 vezes por segundo, sem ninguém ver).
  void keepScreensMoving() =>
      _busyUntil = DateTime.now().add(const Duration(seconds: 20));

  /// O 2D do CarPlay (07/12) e do Android Auto (08/12) usa o mapa próprio,
  /// com o mesmo estilo do celular (dia e noite). O carro guarda para abrir
  /// mesmo sem o app.
  void _sendMapStyle() {
    // Com o mapa baixado o Android Auto não cobre o fundo (27/12).
    _ch.invokeMethod('offlineMap', OfflineMap.active.value != null).catchError((_) => null);
    _ch.invokeMethod('mapStyle', {
      'day': uauMapStyle(dark: false, buildings: false, offline: OfflineMap.active.value),
      'night': uauMapStyle(dark: true, buildings: false, offline: OfflineMap.active.value),
    }).catchError((_) => null);
  }

  /// Casa, trabalho, locais salvos e os recentes, para escolher no carro.
  Future<void> sendDestinations() async {
    if (!connected.value) return;
    await SavedPlacesService.instance.load();
    final recent = await RecentPlacesService.instance.load();
    final seen = <String>{};
    final list = <Map<String, Object>>[];
    void add(String name, double lat, double lng) {
      final key = '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';
      if (name.isEmpty || !seen.add(key) || list.length >= 12) return;
      list.add({'n': name, 'la': lat, 'lo': lng});
    }
    // 09/12 (Ricardo: "não aparecem casa nem trabalho" no carro): iam com o
    // nome do endereço, misturados. Agora vêm primeiro, como 🏠 Casa e
    // 💼 Trabalho.
    final saved = SavedPlacesService.instance.places.value;
    for (final k in [savedHome, savedWork]) {
      for (final p in saved.where((p) => p.key == k)) {
        add(k == savedHome ? '🏠 ${tr('Casa')}' : '💼 ${tr('Trabalho')}', p.lat, p.lng);
      }
    }
    for (final p in saved.where((p) => p.key != savedHome && p.key != savedWork)) {
      add(p.name, p.lat, p.lng);
    }
    for (final p in recent) {
      add(p.name, p.lat, p.lng);
    }
    _ch.invokeMethod('destinations', list).catchError((_) => null);
  }

  /// Comboios da pessoa (código e nome) para entrar pela tela do carro.
  /// A tela inicial manda a lista conferida no servidor; ao conectar, vai a
  /// que o celular já conhece.
  void expeditions(List<(String, String)> list) {
    if (!connected.value) return;
    _ch.invokeMethod('expeditions', [
      for (final (c, n) in list.take(6)) {'c': c, 'n': n},
    ]).catchError((_) => null);
  }

  Future<void> _sendStoredExpeditions() async {
    final codes = (await UserService.loadExpeditionHistory()).take(6);
    final names = await UserService.loadExpeditionNames();
    expeditions([for (final c in codes) (c, names[c] ?? c)]);
  }

  /// Aviso curto na tela do carro.
  String _poisSig = '';
  String _hazardsSig = '';
  String _groupSig = '';

  /// Manda a imagem do veículo assim que o carro conecta (sem depender do
  /// mapa aberto no celular).
  /// 15/12: câmera e margens do carro vindas do servidor (MapSource).
  void sendLayout() {
    _ch.invokeMethod('carLayout', MapSource.carLayout).catchError((_) {});
  }

  Future<void> _sendVehicle() async => sendVehicle(await ProfileService.load());

  BikeProfile? _vehicle;

  /// Desenho do veículo para o carro, tentando até sair certo.
  void sendVehicle(BikeProfile bike) {
    _vehicle = bike;
    unawaited(keepTrying('Veículo no carro', () async {
      final b = _vehicle;
      if (b == null || !connected.value) return true;
      final png = await carBadgePng(b);
      if (png == null) return false;
      if (!identical(b, _vehicle)) return false; // trocou no meio: refaz
      vehicleImage(png);
      return true;
    }, first: const Duration(seconds: 2)));
  }

  /// Visão escolhida no celular vale no carro: 0 mapa, 1 nas saídas, 2 sempre.
  String _emergencySig = '';

  /// Contato de emergência para o SOS da tela do carro (ligar pelo carro).
  void emergency(String? name, String? phone, {bool force = false}) {
    // Números do SOS do país atual (servidor), já no idioma do app.
    final numbers = [
      for (final (n, label) in EmergencyService.instance.numbers) [n, label],
    ];
    final sig = '$name|$phone|$numbers';
    if (sig == _emergencySig && !force) return;
    _emergencySig = sig;
    _ch.invokeMethod('emergency', {'name': name, 'phone': phone, 'numbers': numbers})
        .catchError((_) => null);
  }

  bool? _offlineSent;

  /// Celular sem internet: o carro troca o mapa pela estrada da rota e avisa.
  void offline(bool v, {bool force = false}) {
    if (v == _offlineSent && !force) return;
    _offlineSent = v;
    _ch.invokeMethod('offline', v).catchError((_) => null);
  }

  /// O Android diz que a rede do celular tem internet (null = não sabe,
  /// iPhone ou Android antigo).
  Future<bool?> androidOnline() async {
    try {
      return await _ch.invokeMethod<bool>('netValidated');
    } catch (_) {
      return null;
    }
  }

  void mode3d(int mode) {
    _ch.invokeMethod('mode3d', mode).catchError((_) => null);
  }

  /// Imagem do veículo (a mesma do mapa do celular) para a tela do carro.
  void vehicleImage(Uint8List png) {
    if (!connected.value) return;
    _ch.invokeMethod('vehicleImage', png).catchError((_) => null);
  }

  /// Comando da cena 3D (a mesma do celular) para a tela do carro.
  void sim3d(String js) {
    if (!connected.value) return;
    _ch.invokeMethod('sim3d', js).catchError((_) => null);
  }

  /// Pins de radares/postos policiais perto: (lat, lng, tipo).
  void pois(List<(double, double, int)> list) {
    final sig = list.map((e) => '${e.$1},${e.$2}').join(';');
    if (sig == _poisSig) return;
    _poisSig = sig;
    _ch.invokeMethod('pois', [
      for (final (la, lo, k) in list) ...[la, lo, k.toDouble()]
    ]).catchError((_) => null);
  }

  /// Expedição: botões do grupo e a faixa de SOS/pedidos. [action] volta
  /// para o app quando o motorista toca na faixa.
  void group({required bool on, String? text, String? action, bool urgent = false}) {
    final sig = '$on|$text|$action|$urgent';
    if (sig == _groupSig) return;
    _groupSig = sig;
    _ch.invokeMethod('group', {
      'on': on, 'text': text, 'action': action, 'urgent': urgent,
    }).catchError((_) => null);
  }

  /// Alertas da comunidade perto: (id, lat, lng, emoji, nome, é meu).
  String _membersSig = '';

  /// Colegas do comboio na tela do carro: (nome, lat, lng, cor RGB, sem
  /// sinal). Cor e sinal: minimapa da expedição (08/12).
  void members(List<(String, double, double, int, bool)> list) {
    final sig = list.map((m) => '${m.$1}${m.$2.toStringAsFixed(4)}${m.$3.toStringAsFixed(4)}${m.$4}${m.$5}').join(';');
    if (sig == _membersSig) return;
    _membersSig = sig;
    _ch.invokeMethod('members', [
      for (final m in list) ...[m.$1, m.$2, m.$3, m.$4 & 0xFFFFFF, m.$5]
    ]).catchError((_) => null);
  }

  /// Ícones dos colegas (nome -> PNG), o mesmo desenho do mapa do celular.
  void memberIcons(Map<String, Uint8List> icons) =>
      _ch.invokeMethod('memberIcons', icons).catchError((_) => null);

  void hazards(List<(String, double, double, String, String, bool)> list) {
    final sig = list.map((e) => '${e.$1},${e.$6}').join(';');
    if (sig == _hazardsSig) return;
    _hazardsSig = sig;
    _ch.invokeMethod('hazards', [
      for (final h in list) ...[h.$1, h.$2, h.$3, h.$4, h.$5, h.$6]
    ]).catchError((_) => null);
  }

  /// Some a navegação da tela do carro (rota, manobra, chegada) na hora.
  void clearNavigation() {
    _routeSig = '';
    alertsAhead.value = const [];
    // 01/12: encerrou: a lista de próximos passos (celular e painel do carro)
    // ficava com a última rota, porque o GPS para e ninguém mais a limpava.
    upcoming.value = const [];
    _ch.invokeMethod('clearNav').catchError((_) => null);
  }

  final _found = <String, PlaceSuggestion>{};
  final _places = PlacesService();

  /// Procura [text] perto da posição atual e manda até 6 lugares ao carro.
  Future<void> _searchFromCar(String text, {bool live = false}) async {
    // Busca enquanto digita: responde com o texto, para o carro descartar
    // respostas de um texto que já mudou.
    Future<void> reply(List<Map<String, String>> items) => (live
            ? _ch.invokeMethod('liveResults', {'q': text, 'items': items})
            : _ch.invokeMethod('searchResults', items))
        .catchError((_) => null);
    // Coordenada (latitude, longitude): um item só, que vai direto ao ponto.
    final c = parseCoordinates(text);
    if (c != null) {
      final coords = formatCoordinates(c.lat, c.lng);
      await reply([
        {'id': 'coord:${c.lat},${c.lng}', 'n': '📍 $coords', 's': tr('Ir para a coordenada')},
      ]);
      return;
    }
    // 09/12: código de comboio digitado na busca: a 1ª linha entra nele.
    final code = expeditionCode(text);
    final join = [
      if (code != null)
        {'id': 'joinexp:$code', 'n': '👥 ${tr('Entrar no comboio {0}', [code])}', 's': tr('Código da expedição')},
    ];
    Position? me;
    try {
      me = await Geolocator.getLastKnownPosition();
    } catch (_) {}
    // Erro na busca: responde a lista vazia mesmo assim (senão a tela do
    // carro ficava em "Buscando…" para sempre).
    var res = <PlaceSuggestion>[];
    try {
      res = await _places
          .search(text, nearLat: me?.latitude, nearLng: me?.longitude)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      _places.lastFailed = true;
    }
    // Não limpa a cada busca: a lista do carro pode ser de uma busca anterior.
    if (_found.length > 300) _found.clear();
    _found.addEntries(res.map((s) => MapEntry(s.placeId, s)));
    // Aberto agora / Fechado dos estabelecimentos (28/11), igual ao celular.
    final (top, open) = await _openFirst(res, me, live ? 3 : 8);
    await reply([
      ...join,
      for (final s in top)
        {
          'id': s.placeId,
          'n': s.title,
          's': [
            if (open[s.placeId]?.known ?? false) openLabel(open[s.placeId]!),
            if (s.subtitle.isNotEmpty) s.subtitle,
          ].join(' · '),
        },
    ]);
    if (res.isEmpty && _places.lastFailed && !live) {
      toast(tr('Não foi possível buscar agora (código: {0})', [_places.lastErrorCode ?? '?']));
    }
  }

  /// 15/12 (Ricardo): os 6 primeiros com os abertos na frente, depois os sem
  /// horário e os fechados por último (cada grupo na ordem da busca).
  Future<(List<PlaceSuggestion>, Map<String, OpenStatus>)> _openFirst(
      List<PlaceSuggestion> res, Position? me, int seconds) async {
    final pool = res.take(10).toList();
    var open = <String, OpenStatus>{};
    try {
      open = await OsmHoursService.instance
          .statusFor(pool, lat: me?.latitude, lng: me?.longitude)
          .timeout(Duration(seconds: seconds));
    } catch (_) {}
    int rank(PlaceSuggestion s) {
      final o = open[s.placeId]?.open;
      return o == true ? 0 : (o == false ? 2 : 1);
    }
    final idx = {for (var i = 0; i < pool.length; i++) pool[i].placeId: i};
    pool.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : idx[a.placeId]!.compareTo(idx[b.placeId]!);
    });
    return (pool.take(6).toList(), open);
  }

  /// Lugar escolhido na busca do carro: pega a posição e abre a rota, igual
  /// aos destinos salvos ("navigate:geo:...").
  Future<void> _placeFromCar(String arg) async {
    final i = arg.indexOf('|');
    final id = i < 0 ? arg : arg.substring(0, i);
    if (id.startsWith('joinexp:')) {
      _actions.hasListener ? _actions.add(id) : _handleWithoutMap(id);
      return;
    }
    if (id.startsWith('coord:')) {
      final c = parseCoordinates(id.substring(6));
      if (c == null) return;
      _navigateTo(c.lat, c.lng, '${c.lat},${c.lng}');
      return;
    }
    final s = _found[id];
    if (s == null) return _pickFailed();
    final d = await _places.details(s);
    if (d == null) {
      toast(tr('Não foi possível abrir este lugar. Tente de novo.'));
      return;
    }
    await goToPlace(s.title, d.lat, d.lng);
  }

  /// Lugar tocado numa lista do carro. Shopping, hospital, aeroporto...:
  /// pergunta a entrada, igual ao celular; senão, já abre a rota.
  Future<void> goToPlace(String title, double lat, double lng) async {
    final name = title.replaceAll('(', ' ').replaceAll(')', ' ');
    if (await _askArrival(name, lat, lng)) return;
    _navigateTo(lat, lng, name);
  }

  /// 28/12: toque que não achou mais o lugar nunca fica mudo.
  void _pickFailed() => toast(tr('Não foi possível abrir este lugar. Tente de novo.'));

  /// Opção tocada na lista da busca por voz feita sem o mapa aberto.
  Future<void> pickVoiceFound(int i) async {
    if (i < 0 || i >= _voiceFound.length) return _pickFailed();
    final s = _voiceFound[i];
    _found[s.placeId] = s;
    return _placeFromCar('${s.placeId}|${s.title}');
  }

  void _navigateTo(double lat, double lng, String name) {
    final a = 'navigate:geo:$lat,$lng?q=${Uri.encodeComponent(name)}';
    if (_actions.hasListener) {
      // 27/12 (Ricardo): com rota aberta a busca trocava o destino; agora o
      // mapa pergunta se é parada no caminho ou destino novo.
      _actions.add('searchgo:$lat,$lng|$name');
    } else {
      _handleWithoutMap(a);
    }
  }

  /// "Onde você quer chegar?" no carro, à espera do toque ("arrivepick:N").
  /// Sem "Escolher no mapa": tocar no mapa dirigindo não dá (fica no celular).
  ({String name, List<({double lat, double lng, String? label})> opts})? _arrival;

  /// Se o lugar for grande e tiver entradas no mapa, mostra a lista no carro
  /// e devolve true (a rota sai do toque). False = segue para o endereço.
  Future<bool> _askArrival(String name, double lat, double lng) async {
    Venue? v;
    try {
      v = await EntrancesService.venueAt(lat, lng, name)
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (v == null) return false;
    final opts = entranceOptions(v);
    if (opts.isEmpty) return false;
    _arrival = (
      name: name,
      opts: [
        for (final e in opts) (lat: e.lat, lng: e.lng, label: e.label),
        (lat: lat, lng: lng, label: null),
      ],
    );
    found(
      tr('Onde você quer chegar?'),
      [
        for (final e in opts) (name: e.label, info: name),
        (name: tr('Endereço do lugar'), info: name),
      ],
      pick: 'arrivepick',
    );
    return true;
  }

  void _arrivePick(int i) {
    final a = _arrival;
    _arrival = null;
    if (a == null || i < 0 || i >= a.opts.length) return _pickFailed();
    final o = a.opts[i];
    if (o.label == null) return _navigateTo(o.lat, o.lng, a.name);
    // Entrada escolhida: a chegada é nela, sem puxar para a rua do endereço.
    AddressHints.keepPoint(o.lat, o.lng);
    _navigateTo(o.lat, o.lng, '${a.name} · ${o.label}');
  }

  /// Lista para a tela do carro (busca de parada): id, nome e linha de baixo.
  Future<void> results(List<({String id, String name, String info})> list) =>
      _ch.invokeMethod('searchResults', [
        for (final r in list.take(6)) {'id': r.id, 'n': r.name, 's': r.info},
      ]).catchError((_) => null);

  /// Pergunta Sim/Não na tela do carro; a resposta volta como ação
  /// "resume:yes" / "resume:no".
  /// Pergunta sim/não na tela do carro. A resposta volta como [yes] ou [no]
  /// (padrão: "Continuar a rota?" -> resume:yes / resume:no).
  void ask(String title, String text,
          {String yes = 'resume:yes',
          String no = 'resume:no',
          String? yesLabel,
          String? noLabel}) =>
      _ch.invokeMethod('ask', {
        'title': title,
        'text': text,
        'yes': yes,
        'no': no,
        if (yesLabel != null) 'yesLabel': yesLabel,
        if (noLabel != null) 'noLabel': noLabel,
      }).catchError((_) => null);

  /// Opções achadas pela busca por voz na tela do carro (01/12). O toque
  /// volta como "foundpick:N" (N = posição na lista).
  /// [pick]: prefixo da resposta ("arrivepick" = entrada do shopping...).
  void found(String title, List<({String name, String info})> list,
          {String pick = 'foundpick'}) =>
      _ch.invokeMethod('found', {
        'title': title,
        'pick': pick,
        'items': [for (final r in list.take(6)) {'n': r.name, 's': r.info}],
      }).catchError((_) => null);

  /// Resumo da viagem na tela do carro (06/12): linhas "rótulo: valor" e as
  /// paradas que faltam.
  void summary(String title, List<({String label, String value})> rows,
          List<({String name, String info})> stops) =>
      _ch.invokeMethod('summary', {
        'title': title,
        'rows': [for (final r in rows) {'l': r.label, 'v': r.value}],
        'stops': [for (final s in stops.take(10)) {'n': s.name, 's': s.info}],
      }).catchError((_) => null);

  /// Fecha a pergunta/opções abertas na tela do carro (passou o tempo).
  void closeAsk() => _ch.invokeMethod('closeAsk').catchError((_) => null);

  /// Fecha a lista de alertas do carro (o alerta falado já foi marcado).
  /// Destino falado: a busca do carro procura e mostra os lugares.
  void voiceSearch(String text) => _ch.invokeMethod('voiceSearch', text).catchError((_) => null);

  void closeAlerts() => _ch.invokeMethod('closeAlerts').catchError((_) => null);

  /// Opções de velocidade na tela do carro (confirmar, radar não existe,
  /// corrigir). A escolha volta como "speedpick:N" (0 = radar não existe).
  /// Corrigir o pedágio na tela do carro (valor atual em centavos).
  void tollEdit(String title, int cents) => _ch
      .invokeMethod('tollEdit', {'title': title, 'cents': cents}).catchError((_) => null);

  void speedEdit(String title, int? current, bool radar) => _ch.invokeMethod(
      'speedEdit', {'title': title, 'current': current, 'radar': radar}).catchError((_) => null);

  void toast(String text) =>
      _ch.invokeMethod('toast', text).catchError((_) => null);

  /// Aviso que FICA na tela do carro até tocar em OK. O [toast] some em
  /// segundos: a Play reprovou ("Navigate to X" sem resposta, 31/12).
  void notice(String text) {
    if (!Platform.isAndroid) return toast(text); // CarPlay: aviso curto
    ask('UauGo', text, yes: 'notice:ok', no: '', yesLabel: 'OK');
  }

  /// Destino pedido ao Assistente que não dá para iniciar sozinho: mostra os
  /// lugares achados no carro; o toque tenta a rota.
  void showPlaces(String query, List<PlaceSuggestion> list) {
    _voiceFound = list.take(6).toList();
    found(tr('Encontrei: {0}', [query]),
        [for (final s in _voiceFound) (name: s.title, info: s.subtitle)]);
  }

  /// Não ouviu: sem permissão do microfone, diz o que fazer; senão, lembra
  /// do botão Falar (31/12).
  void notHeard() => VoiceCommandService.instance.lastDenied
      ? notice(VoiceCommandService.deniedMessage)
      : toast(tr('Não ouvi. Toque em Falar para tentar de novo.'));

  bool _voiceBusy = false;
  bool _voiceCancelled = false;
  List<PlaceSuggestion> _voiceFound = const [];

  /// Lupa do carro sem o mapa aberto (sem rota): ouve o que procurar e
  /// mostra as opções no carro; o toque traça a rota (como a busca digitada).
  Future<void> _findByVoiceNoMap({bool tapped = false}) async {
    final v = VoiceCommandService.instance;
    if (_voiceBusy || !v.carTapListens) return;
    _voiceBusy = true;
    _voiceCancelled = false;
    try {
      toast(tr('Ouvindo… o que você procura?'));
      final said = await v.listenFree(tr('O que você procura? Fale agora'), carMic: tapped);
      if (_voiceCancelled) return;
      if (said == null || said.trim().isEmpty) {
        notHeard();
        return;
      }
      final text = cleanFindQuery(said);
      Position? me;
      try {
        me = await Geolocator.getLastKnownPosition();
      } catch (_) {}
      var res = <PlaceSuggestion>[];
      try {
        res = await _places
            .search(text, nearLat: me?.latitude, nearLng: me?.longitude)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
      if (_voiceCancelled) return;
      if (res.isEmpty) {
        toast(tr('Não encontrei {0}.', [text]));
        return;
      }
      final (top, open) = await _openFirst(res, me, 6);
      if (_voiceCancelled) return;
      _voiceFound = top;
      found(tr('Encontrei: {0}', [text]), [
        for (final s in _voiceFound)
          (
            name: s.title,
            info: [
              if (open[s.placeId]?.known ?? false) openLabel(open[s.placeId]!),
              if (s.subtitle.isNotEmpty) s.subtitle,
            ].join(' · '),
          ),
      ]);
    } finally {
      _voiceBusy = false;
    }
  }

  /// Busca de destino do carro sem o mapa aberto: ouve o lugar e a busca do
  /// carro procura (como com o mapa aberto).
  Future<void> _destByVoiceNoMap() async {
    final v = VoiceCommandService.instance;
    if (!VoiceCommandService.canListen || !v.carTapListens) return;
    // A lupa pode estar terminando de ouvir: espera ela soltar o microfone.
    for (var i = 0; i < 15 && _voiceBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (_voiceBusy) return;
    _voiceBusy = true;
    _voiceCancelled = false;
    try {
      toast(tr('Ouvindo… para onde?'));
      final said = await v.listenFree(tr('Para onde? Fale o destino'), carMic: true);
      if (_voiceCancelled) return;
      if (said == null || said.trim().isEmpty) {
        notHeard();
        return;
      }
      voiceSearch(said.trim());
    } finally {
      _voiceBusy = false;
    }
  }

  /// Lista de alertas do carro sem o mapa aberto: ouve e marca o alerta na
  /// posição atual (como o toque num alerta da lista).
  Future<void> _alertByVoiceNoMap({bool tapped = false}) async {
    final v = VoiceCommandService.instance;
    if (!VoiceCommandService.canListen || _voiceBusy) return;
    // 08/12 (Play): sem conta não pede para mexer no celular dirigindo.
    if (AuthService.isAnonymous) return;
    _voiceBusy = true;
    _voiceCancelled = false;
    try {
      toast(tr('Ouvindo… fale o alerta'));
      final said = await v.listenAlert(tr('Fale o alerta: óleo, polícia, buraco...'), carMic: tapped);
      if (_voiceCancelled) return;
      final t = alertFromSpeech(said);
      if (t == null) {
        toast(said == null || said.trim().isEmpty
            ? tr('Não ouvi. Toque no alerta ou no microfone para falar de novo.')
            : tr('Não entendi "{0}". Toque no alerta ou no microfone.', [said]));
        return;
      }
      closeAlerts();
      await _handleWithoutMap('hazard:${t.name}');
    } finally {
      _voiceBusy = false;
    }
  }

  /// Botão do carro com o UauGo fora do mapa (tela inicial, outra tela):
  /// Radar/Perigo marcam o alerta na posição atual; Encerrar não tem o que
  /// encerrar.
  Future<void> _handleWithoutMap(String a) async {
    if (a == 'notice:ok') return;
    // 09/12: configurações do carro (⚙) também sem o mapa aberto.
    if (a.startsWith('cfg:')) {
      final parts = a.split(':');
      if (parts.length >= 3) await CarSettings.apply(parts[1], parts[2] == '1');
      return;
    }
    // 09/12: entrar num comboio pela tela do carro (lista ou código).
    if (a.startsWith('joinexp:')) {
      joinRequest.value = a.substring(8);
      toast(tr('Entrando no comboio…'));
      return;
    }
    if (a == 'share') return toast(tr('Comece a dirigir ou trace uma rota para compartilhar.'));
    // Destino pedido ao Assistente/Gemini no carro: a tela inicial traça a
    // rota e inicia sozinha.
    if (a.startsWith('navigate:')) {
      final geo = a.substring(9);
      SharedPlaceService.instance.fromVoice = true;
      SharedPlaceService.instance.pending.value = geo;
      toast(tr('Buscando o destino…'));
      // 28/11 (Play): primeira vez no celular (termos/autorizações ainda não
      // aceitos) a tela inicial não abre e o pedido ficava sem resposta.
      Future<void>.delayed(const Duration(seconds: 8), () async {
        if (SharedPlaceService.instance.pending.value != geo) return;
        final ready = await TermsService.accepted() &&
            ((await UserService.loadConsents())?.isValid ?? false);
        if (SharedPlaceService.instance.pending.value != geo) return;
        notice(ready
            ? tr('Não foi possível iniciar a rota agora. Tente de novo em instantes.')
            : tr('Falta concluir a configuração inicial do UauGo (termos e autorizações). Faça isso com o carro parado.'));
      });
      return;
    }
    // 01/12: sem rota (mapa fechado) a lupa e a lista de alertas também
    // ouvem, como com o mapa (antes não abriam o microfone/comunicador).
    if (a == 'findvoice:auto' && AuthService.isAnonymous) return;
    if (a == 'findvoice' || a == 'findvoice:auto') {
      return _findByVoiceNoMap(tapped: a == 'findvoice');
    }
    if (a == 'hazard:voice:auto' || a == 'hazard:voice') {
      return _alertByVoiceNoMap(tapped: a == 'hazard:voice');
    }
    // 14/12 (Ricardo: a busca de endereço por voz no CarPlay não fazia nada
    // sem rota): sem o mapa aberto o destino falado também é ouvido.
    if (a == 'destvoice' || a == 'destvoice:auto') return _destByVoiceNoMap();
    if (a == 'hazard:voicecancel') {
      if (_voiceBusy) {
        _voiceCancelled = true;
        await VoiceCommandService.instance.cancelDestination();
      }
      return;
    }
    if (a.startsWith('foundpick:')) {
      return pickVoiceFound(int.tryParse(a.substring(10)) ?? -1);
    }
    // 08/12 (Play: "End Navigation does not stop"): sem o mapa aberto o
    // Encerrar também apaga a viagem e limpa o carro.
    if (a == 'stop') {
      ActiveTrip.clear();
      MinimizedTrip.trip.value = null;
      clearNavigation();
      // 15/12: sem o mapa aberto a linha da rota também sai do carro.
      clear();
      toast(tr('Navegação encerrada'));
      return;
    }
    // 08/12 (Play): remove pelo carro mesmo sem o mapa (antes pedia para
    // abrir o mapa no celular).
    if (a.startsWith('unhazard:')) {
      if (AuthService.isAnonymous) return;
      await HazardService.instance.removeMine(a.substring(9));
      toast(tr('Alerta removido'));
      return;
    }
    final type = switch (a) {
      'radar' => HazardType.radar,
      'hazard' => HazardType.danger,
      // Lista de alertas do carro: "hazard:police", "hazard:pothole"...
      final x when x.startsWith('hazard:') => HazardType.fromName(x.substring(7)),
      _ => null,
    };
    if (type == null) {
      toast(tr('Nenhuma navegação em andamento'));
      return;
    }
    // 08/12 (Play): sem conta não pede para mexer no celular dirigindo.
    if (AuthService.isAnonymous) return;
    try {
      final p = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition();
      final uid = AuthService.user?.uid;
      if (uid == null) return;
      await HazardService.instance.report(type, p.latitude, p.longitude, uid,
          heading: p.speed > 2 && p.heading >= 0 ? p.heading : null);
      toast(tr('Alerta enviado: {0}', [type.label]));
    } catch (_) {
      toast(tr('Não foi possível marcar o alerta'));
    }
  }

  /// Estado da navegação (no máximo 1 vez por segundo). [text] null = sem
  /// navegação (o carro mostra "Abra a navegação no UauGo").
  void update({
    required double lat,
    required double lng,
    required double bearing,
    required int speedKmh,
    int limitKmh = 0,
    bool speedOver = false,
    bool radarOver = false,
    bool dark = false,
    String? text,
    String maneuver = '',
    double meters = 0,
    double remainingM = 0,
    DateTime? eta,
    String? alert,
    String? banner,
    String vehicle = '🏍️',
    bool convoy = false,
    bool onRoute = false,
    bool watchGroup = false,
    bool miniMap = false,
    ({String km, String time})? nextStop,
  }) {
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 900)) return;
    _last = now;
    _ch.invokeMethod('update', {
      'lat': lat,
      'lng': lng,
      'bearing': bearing,
      'speedKmh': speedKmh,
      'limitKmh': limitKmh,
      'speedOver': speedOver,
      'radarOver': radarOver,
      // Noite pela regra do celular (pôr do sol / opção do app): muitos carros
      // não informam o modo noturno (25/11).
      'dark': dark,
      'lang': I18n.lang.value, // textos da tela do carro
      'placeNames': AppSettings.instance.carPlaceNames.value,
      'convoy': convoy,
      // O celular está seguindo a rota: o carro põe o veículo na linha azul.
      'onRoute': onRoute,
      // Configurações mostradas na tela do carro (⚙).
      'cfg': CarSettings.toCar(),
      // Elétrico/plug-in: "Eletroposto" nas paradas do carro.
      'ev': AppSettings.instance.fuel.value.energy.plugs,
      // 08/12 (Play): sem conta o carro esconde alerta e radar (nada de
      // "entre na conta no celular" dirigindo).
      'account': !AuthService.isAnonymous,
      // Capitão, ferrolho ou líder: "Pilotos do grupo" no carro (08/12).
      'watch': watchGroup,
      'mini': miniMap,
      // Valem com ou sem rota (Só dirigir): contagem do radar, faixa amarela
      // de aviso e o ícone do veículo.
      if (alert != null) 'alert': alert,
      if (banner != null) 'banner': banner,
      'vehicle': vehicle,
      // Próximos passos (painel da direita no carro, como no celular deitado).
      'steps': [
        for (final s in upcoming.value.take(8)) [s.$1, s.$2, s.$3],
      ],
      if (text != null) ...{
        'text': text,
        'maneuver': maneuver,
        'meters': meters,
        'remainingM': remainingM,
        'eta': eta?.millisecondsSinceEpoch ?? 0,
        // 28/12 (Ricardo): próxima parada no cartão da chegada do carro, como
        // no celular. A curta é para a tela em que a frase não cabe.
        if (nextStop != null) ...{
          'nextStop': tr('Próxima parada em {0} ~ {1}', [nextStop.km, nextStop.time]),
          'nextStopShort': '📍 ${nextStop.km} ~ ${nextStop.time}',
        },
      },
    }).catchError((_) => null);
  }

  /// Rota (enviada só quando muda). Simplificada sem cortar esquinas
  /// (Douglas-Peucker): pegar 1 ponto a cada N deixava a linha do carro
  /// atravessando quarteirões, fora das ruas (11/11).
  /// [force]: manda de novo mesmo igual (o carro reconectou e o lado
  /// nativo pode ter perdido a rota: no teste do painel, 16/11, o carro
  /// ficou sem a linha azul depois de reconectar).
  ///
  /// Perto do veículo a linha vai com 1 m (como no celular); o resto da rota
  /// vai mais leve. Com a rota inteira simplificada em 4-16 m (rotas longas,
  /// limite de 4000 pontos), a linha do carro cortava as curvas e saía de
  /// cima da rua (16/11). O trecho detalhado anda junto com o veículo
  /// ([routeAt]).
  void route(List<(double, double)> pts, {bool force = false}) {
    final sig = pts.isEmpty ? '' : '${pts.length}:${pts.first}:${pts.last}';
    if (sig == _routeSig && !force) return;
    _routeSig = sig;
    _window = pts.length >= 2 ? RouteWindow(pts) : null;
    _sendRoute(_lastAlong);
  }

  RouteWindow? _window;
  double _lastAlong = 0;

  /// Veículo em [along] metros da rota: refaz o trecho detalhado quando ele
  /// chega perto do fim (a cada ~3 km).
  void routeAt(double along) {
    _lastAlong = along;
    final w = _window;
    if (w == null || !w.needsMove(along)) return;
    _sendRoute(along);
  }

  void _sendRoute(double along) {
    final w = _window;
    final s = w == null ? const <(double, double)>[] : w.build(along);
    final flat = <double>[for (final p in s) ...[p.$1, p.$2]];
    _ch.invokeMethod('route', flat).catchError((_) => null);
  }

  /// Trechos da rota com trânsito: [nível, nº de pontos, lat, lng, ...].
  void traffic(List<(int, List<(double, double)>)> runs) {
    final flat = <double>[
      for (final (level, pts) in runs) ...[
        level.toDouble(),
        pts.length.toDouble(),
        for (final p in pts) ...[p.$1, p.$2],
      ],
    ];
    _ch.invokeMethod('traffic', flat).catchError((_) => null);
  }

  void clear() {
    _routeSig = '';
    upcoming.value = const [];
    _ch.invokeMethod('clear').catchError((_) => null);
  }
}
