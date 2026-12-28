// ============================================================================
// route_engine_service.dart — Motor de rotas próprio (Valhalla), na VPS
//
// O que faz: Calcula a rota no motor do UauGo (Valhalla + mapa aberto do
//   OpenStreetMap) em vez do Google: traçado, trechos, manobras faladas em
//   português, pedágio e rotas alternativas. Moto usa o perfil de moto
//   (evita vias proibidas para moto, quando o mapa marca).
// Quem usa: DirectionsService (só quando o app é gerado com
//   ROUTE_ENGINE e ROUTE_ENGINE_KEY em config/dart_defines.json; senão, Google).
// Onde mexer: plano em docs/PLANO-MOTOR-ROTAS.md. Se o motor falhar, o
//   DirectionsService volta para o Google.
// ============================================================================

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../l10n/i18n.dart';
import '../logic/address_street.dart';
import '../logic/ahead_path.dart';
import '../logic/geo.dart';
import '../logic/navigation.dart';
import '../logic/radars.dart' show distanceMeters;
import '../logic/risk_areas.dart';
import 'directions_service.dart';
import 'offline_route_service.dart';
import 'profile_service.dart';
import 'recent_places_service.dart';
import 'saved_places_service.dart';

class RouteEngineService {
  RouteEngineService._();

  /// Endereço do motor nesta versão (vazio = usa o Google).
  static const url = String.fromEnvironment('ROUTE_ENGINE');
  static bool get enabled => url.isNotEmpty;

  /// Chave que o Caddy da VPS exige (sem ela, o motor responde 403).
  static const _key = String.fromEnvironment('ROUTE_ENGINE_KEY');
  static const _auth = {'X-Motor-Key': _key};

  /// Peso da distância na escolha: sem ele, o motor dava voltas para ficar em
  /// vias mais rápidas (9 de 37 viagens com desvio; com 0,25, 2 e sem mais
  /// terra). Comparação: E:/UauGo-motor/calibrar.py.
  static const _useDistance = 0.25;

  /// Ajuste do tempo do motor. 30/11: com o mapa da América do Sul o tempo
  /// do próprio motor já fica perto do real (régua de 141 viagens:
  /// estrada -5%); o antigo 0,82 e a soma "via por via pelo limite" davam
  /// 17% a menos na estrada e 20 a 50% a menos nas cidades.
  static const _timeScale = 1.0;

  /// Lado (graus) dos quadrados de [riskAreas].
  static double areaSide = 250 / 111320;

  static (DateTime, List<(double, double)>)? _areas;

  /// Quadrados com muitos roubos, do mais crítico ao menos (dados públicos,
  /// scripts/areas-risco.py). Guarda por 6 h; vazio se não conseguir baixar.
  static Future<List<(double, double)>> riskAreas() async {
    final c = _areas;
    if (c != null && DateTime.now().difference(c.$1).inHours < 6) return c.$2;
    if (!enabled) return const [];
    try {
      final r = await http
          .get(Uri.parse('$url/areas'), headers: _auth)
          .timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return c?.$2 ?? const [];
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      areaSide = (j['lado'] as num).toDouble();
      final list = <(double, double)>[
        for (final a in (j['c'] as List).cast<List>())
          ((a[0] as num).toDouble(), (a[1] as num).toDouble())
      ];
      _areas = (DateTime.now(), list);
      return list;
    } catch (_) {
      return c?.$2 ?? const [];
    }
  }

  /// A última rota veio do motor próprio (true) ou caiu no Google (false).
  static bool lastUsed = false;

  /// Rota pelos [points] (saída, paradas, destino). null = falhou.
  static Future<RouteResult?> route(
    List<LatLng> points, {
    required bool avoidTolls,
    required bool avoidHighways,
    bool avoidFerries = false,
    bool shortest = false,
    bool alternatives = false,
    List<(double, double)> avoid = const [],
    double? heading,
  }) async {
    // 02/12: sem o teste de 2 s antes da rota. Ele valia quando o Google era
    // a reserva; com o motor como única fonte, uma rede lenta deixava o app
    // 2 min sem rota (nem recálculo). O pedido abaixo espera até 20 s e
    // tenta de novo uma vez se a rede falhar.
    try {
      final moto = (await ProfileService.load()).style.isMoto;
      final costing = moto ? 'motorcycle' : 'auto';
      // 27/12: sem internet e com o estado baixado, calcula no celular.
      final offline = await OfflineRouteService.shouldUse();
      // Destino encaixado na rua do endereço (não na rua mais próxima do
      // ponto do Google, que na esquina pode ser a outra).
      if (points.length >= 2 && !offline) {
        final end = points.last;
        if (!AddressHints.isKnown(end.latitude, end.longitude)) {
          await _hintFromSaved(end.latitude, end.longitude);
        }
        final street = AddressHints.streetAt(end.latitude, end.longitude);
        if (street != null) {
          final snap = await snapToStreet(end.latitude, end.longitude, street, costing);
          if (snap != null) points = [...points.take(points.length - 1), snap];
        }
      }
      final body = {
        'locations': [
          for (var i = 0; i < points.length; i++)
            {
              'lat': points[i].latitude,
              'lon': points[i].longitude,
              // Parada no meio: divide a rota em trechos, um por parada (o
              // app conta com isso; "through" juntava tudo num trecho só e a
              // rota com parada falhava), sem fazer retorno no ponto.
              'type': i == 0 || i == points.length - 1 ? 'break' : 'break_through',
              if (i == 0)
                ...startSide(heading,
                    exact: exactStart == (points[0].latitude, points[0].longitude)),
            }
        ],
        'costing': costing,
        'costing_options': {
          costing: {
            if (shortest) 'shortest': true else 'use_distance': _useDistance,
            if (avoidTolls) 'use_tolls': 0.0,
            if (avoidHighways) 'use_highways': 0.0,
            if (avoidFerries) 'use_ferry': 0.0,
          }
        },
        'language': I18n.isEn ? 'en-US' : (I18n.isEs ? 'es-ES' : 'pt-BR'),
        'directions_options': {'units': 'kilometers'},
        if (avoid.isNotEmpty) 'exclude_polygons': avoidPolygons(avoid, areaSide),
        if (alternatives && points.length == 2) 'alternates': 2,
      };
      // 08/12: /rota = escolha por pontuação no servidor (até 1,5 min a
      // mais por avenida melhor, menos semáforos e risco; risco vira custo,
      // não proibição; faixas por manobra). Se falhar, o /route de antes.
      if (offline) {
        final j = await OfflineRouteService.route(body);
        return j == null ? null : _result(j, alternatives);
      }
      Future<http.Response> send([String path = 'rota']) => http
          .post(Uri.parse('$url/$path'),
              headers: {'Content-Type': 'application/json', ..._auth},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 20));
      http.Response res;
      try {
        res = await send();
        if (res.statusCode != 200 && res.statusCode != 400) {
          debugPrint('Motor: /rota ${res.statusCode}, usando /route');
          res = await send('route');
        }
      } catch (e) {
        debugPrint('Motor: /rota falhou ($e), usando /route');
        res = await send('route');
      }
      if (res.statusCode != 200) {
        debugPrint('Motor: rota ${res.statusCode}');
        return null;
      }
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return _result(j, alternatives);
    } catch (e) {
      debugPrint('Motor: rota falhou: $e');
      return null;
    }
  }

  /// 28/12 (trevo de Jundiaí): sentido em que o veículo anda, para a rota
  /// começar na pista dele. Sem isso o motor pegava a via mais próxima, que
  /// em pista dupla podia ser a do sentido oposto, e mandava voltar. O rumo
  /// só vale com o raio: sozinho o motor continua na via mais próxima.
  static Map<String, dynamic> startSide(double? heading, {bool exact = false}) =>
      heading == null || !heading.isFinite || heading < 0
          ? const {}
          : {'heading': heading.round() % 360, 'heading_tolerance': 60, 'radius': exact ? 5 : 40};

  /// Saída que já está em cima da via certa (pista expressa/central, 28/12):
  /// o motor só pode usar essa via, não as que passam a até 40 m.
  static (double, double)? exactStart;

  /// Resposta do motor (servidor ou celular) no formato do app.
  static RouteResult? _result(Map<String, dynamic> j, bool alternatives) {
    final trips = [
      j['trip'] as Map<String, dynamic>,
      for (final a in (j['alternates'] as List? ?? const []))
        (a as Map)['trip'] as Map<String, dynamic>,
    ];
    final best = _parse(trips[0]);
    if (best == null) return null;
    lastUsed = true;
    final alts = <RouteResult>[
      for (var i = 1; i < trips.length; i++)
        if (_parse(trips[i]) case final r?) r
    ]..sort((a, b) => a.durationS.compareTo(b.durationS));
    return RouteResult(best.polyline, best.legs, best.legSteps, 0,
        best.hasToll, best.summary, alternatives ? alts : const []);
  }

  static final _snaps = <String, LatLng?>{};

  /// 05/12: destino escolhido no carro (Casa, salvos, recentes), por link ou
  /// depois de reabrir o app chega só com a coordenada, sem a rua do
  /// endereço; a rota terminava na via mais próxima do ponto (outra rua,
  /// antes da porta). Procura o endereço nos lugares guardados do celular.
  static Future<void> _hintFromSaved(double lat, double lng) async {
    try {
      await SavedPlacesService.instance.load();
      final all = [
        for (final p in SavedPlacesService.instance.places.value) (p.lat, p.lng, p.address),
        for (final p in await RecentPlacesService.instance.load()) (p.lat, p.lng, p.address),
      ];
      for (final (la, lo, address) in all) {
        if (address.isNotEmpty && distanceMeters(la, lo, lat, lng) <= 3) {
          AddressHints.remember(lat, lng, address);
          return;
        }
      }
    } catch (e) {
      debugPrint('Motor: endereço do destino guardado falhou: $e');
    }
  }

  /// Ponto da via chamada [street] mais perto de (lat, lng), até 80 m.
  /// Null = nenhuma via com esse nome por perto (fica o ponto original).
  static Future<LatLng?> snapToStreet(
      double lat, double lng, String street, String costing) async {
    final key = '$lat,$lng,$street,$costing';
    if (_snaps.containsKey(key)) return _snaps[key];
    try {
      final res = await http
          .post(Uri.parse('$url/locate'),
              headers: {'Content-Type': 'application/json', ..._auth},
              body: jsonEncode({
                'locations': [
                  {'lat': lat, 'lon': lng, 'radius': 80}
                ],
                'costing': costing,
                'verbose': true,
              }))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as List;
      final edges = ((j.first as Map)['edges'] as List? ?? const []).cast<Map>();
      LatLng? best;
      var bestD = double.infinity;
      for (final e in edges) {
        final names = ((e['edge_info'] as Map?)?['names'] as List? ?? const [])
            .map((n) => n is Map ? '${n['value']}' : '$n');
        if (!names.any((n) => sameStreet(street, n))) continue;
        final d = (e['distance'] as num?)?.toDouble() ?? 0;
        if (d < bestD) {
          bestD = d;
          best = LatLng((e['correlated_lat'] as num).toDouble(),
              (e['correlated_lon'] as num).toDouble());
        }
      }
      _snaps[key] = best;
      if (_snaps.length > 100) _snaps.remove(_snaps.keys.first);
      return best;
    } catch (e) {
      debugPrint('Motor: encaixe na rua falhou: $e');
      return null;
    }
  }

  /// "Rota implícita" (sem rota traçada): a via em que o piloto está, até a
  /// 1ª manobra que sai dela (ahead_path.dart). Null = sem rede ou o motor
  /// não achou caminho (o app volta às regras de direção).
  static Future<List<(double, double)>?> aheadPath(
      double lat, double lng, double heading) async {
    if (!enabled) return null;
    try {
      final moto = (await ProfileService.load()).style.isMoto;
      final costing = moto ? 'motorcycle' : 'auto';
      final (tLat, tLng) = pointAhead(lat, lng, heading, aheadTargetMeters);
      final body = {
        'locations': [
          {'lat': lat, 'lon': lng, 'type': 'break', 'heading': heading.round() % 360,
            'heading_tolerance': 45},
          // Destino no mesmo sentido: cai na pista do piloto, não na contrária.
          {'lat': tLat, 'lon': tLng, 'type': 'break', 'heading': heading.round() % 360,
            'heading_tolerance': 45},
        ],
        'costing': costing,
        'directions_options': {'units': 'kilometers'},
      };
      final res = await http
          .post(Uri.parse('$url/route'),
              headers: {'Content-Type': 'application/json', ..._auth},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final trip = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['trip'] as Map;
      final leg = (trip['legs'] as List).first as Map;
      final shape = [
        for (final q in decodePolyline6(leg['shape'] as String)) (q.latitude, q.longitude)
      ];
      final mans = [
        for (final m in (leg['maneuvers'] as List).cast<Map>())
          ((m['type'] as num).toInt(), (m['begin_shape_index'] as num).toInt())
      ];
      final cut = cutAtFirstTurn(shape, mans);
      return cut.length >= 2 ? cut : null;
    } catch (e) {
      debugPrint('Motor: via à frente falhou: $e');
      return null;
    }
  }

  /// Converte a viagem do Valhalla para o formato do app.
  static RouteResult? _parse(Map<String, dynamic> trip) {
    final legsJ = (trip['legs'] as List).cast<Map<String, dynamic>>();
    final legs = <RouteLeg>[];
    final steps = <List<NavStep>>[];
    final path = <LatLng>[];
    final names = <String, double>{};
    for (final (li, l) in legsJ.indexed) {
      final shape = decodePolyline6(l['shape'] as String);
      final s = l['summary'] as Map<String, dynamic>;
      legs.add(RouteLeg(((s['length'] as num) * 1000).round(),
          ((s['time'] as num) * _timeScale).round()));
      final ls = <NavStep>[];
      for (final m in (l['maneuvers'] as List).cast<Map<String, dynamic>>()) {
        final idx = (m['begin_shape_index'] as num).toInt().clamp(0, shape.length - 1);
        final at = shape[idx];
        final type = (m['type'] as num).toInt();
        // Rua mais longa da rota = "via ..." na escolha de rota.
        for (final n in (m['street_names'] as List? ?? const [])) {
          names[n as String] = (names[n] ?? 0) + ((m['length'] as num?)?.toDouble() ?? 0);
        }
        // Parada no meio: sem "o seu destino fica à esquerda" ao chegar nela
        // nem "dirija para oeste" ao sair (a rota continua).
        if (li < legsJ.length - 1 && type >= 4 && type <= 6) continue;
        if (li > 0 && type >= 1 && type <= 3) continue;
        final text = roundaboutText((m['instruction'] as String? ?? '').trim());
        if (text.isEmpty) continue;
        ls.add(NavStep(at.latitude, at.longitude, text, _maneuver(type),
            lane: laneOf(m['lanes'] as List?)));
      }
      steps.add(ls);
      path.addAll(path.isEmpty ? shape : shape.skip(1));
    }
    if (path.length < 2) return null;
    final summary = (names.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => e.key)
        .take(1)
        .join();
    final hasToll = (trip['summary'] as Map?)?['has_toll'] == true;
    return RouteResult(encodePolyline(simplifyPolyline(path, routeToleranceM)), legs, steps, 0,
        hasToll, summary);
  }

  /// Faixas da manobra (vindas do /rota) -> 'esquerda', 'direita:2', 'meio'
  /// ou '' (todas servem / sem dado).
  static String laneOf(List? lanes) {
    if (lanes == null || lanes.length < 2) return '';
    final ok = [
      for (final (i, l) in lanes.indexed)
        if (l is Map && l['valida'] == true) i
    ];
    if (ok.isEmpty || ok.length == lanes.length) return '';
    final n = ok.length;
    final count = n > 1 ? ':$n' : '';
    if (ok.first == 0) return 'esquerda$count';
    if (ok.last == lanes.length - 1) return 'direita$count';
    return 'meio';
  }

  /// O motor manda a entrada de rotatória em inglês mesmo no pedido em português.
  static String roundaboutText(String t) {
    if (I18n.isEn || I18n.isEs) return t;
    // Retorno: o motor manda meio em inglês ("Make a à esquerda U-turn
    // toward Aguai/São João.", teste de 06/11).
    final u = RegExp(r'^Make a (à esquerda|à direita|left|right) U-turn'
            r'(?: (?:onto|on) (.+?))?(?: toward (.+?))?\.?$')
        .firstMatch(t);
    if (u != null) {
      final side = u[1]!.contains('esq') || u[1] == 'left' ? 'à esquerda' : 'à direita';
      final on = u[2] == null ? '' : ' em ${u[2]}';
      final to = u[3] == null ? '' : ' em direção a ${u[3]}';
      return 'Faça o retorno $side$on$to.';
    }
    final m = RegExp(r'^Enter (.+?) and take the (\d+)\S* exit(?: onto (.+?))?\.?$').firstMatch(t);
    if (m == null) return mixedEnglishText(t);
    final to = m[3] == null ? '' : ' para ${m[3]}';
    // Rotatória sem nome no mapa: o motor manda "Enter the roundabout".
    final name = m[1]!.toLowerCase() == 'the roundabout' ? '' : ' ${m[1]}';
    return 'Na rotatória$name, pegue a ${m[2]}ª saída$to.';
  }

  /// Frase do motor que veio metade em inglês ("Turn à direita toward X",
  /// 13/11): troca as palavras em inglês que sobram. Frase toda em
  /// português passa sem mudança.
  static String mixedEnglishText(String t) {
    if (I18n.isEn || I18n.isEs) return t;
    if (!RegExp(r'\b(Turn|Bear|Keep|Make|Head|Take|toward|onto|slight|sharp|left|right|exit)\b')
        .hasMatch(t)) {
      return t;
    }
    var o = t;
    const side = {
      'slight right': 'levemente à direita', 'slight left': 'levemente à esquerda',
      'sharp right': 'acentuadamente à direita', 'sharp left': 'acentuadamente à esquerda',
      'right': 'à direita', 'left': 'à esquerda',
    };
    side.forEach((en, pt) => o = o.replaceAll(RegExp(r'\b' + en + r'\b'), pt));
    o = o
        .replaceAll(RegExp(r'^Make a (sharp|slight)\s+'), '')
        .replaceAll(RegExp(r'^Turn\b'), 'Vire')
        .replaceAll(RegExp(r'^(Bear|Keep)\b'), 'Mantenha-se')
        .replaceAll(RegExp(r'^Head\b'), 'Siga')
        .replaceAll(RegExp(r'^Take the exit\b'), 'Pegue a saída')
        .replaceAll(RegExp(r'^Take\b'), 'Pegue')
        .replaceAll(RegExp(r'\s+toward\s+'), ' em direção a ')
        .replaceAll(RegExp(r'\s+onto\s+'), ' para ')
        .replaceAll(RegExp(r'\bthe exit\b'), 'a saída')
        .replaceAll(RegExp(r'\bexit\b'), 'saída');
    return o;
  }

  /// Tipo de manobra do Valhalla -> o mesmo nome usado pelo Google no app.
  static String _maneuver(int t) => switch (t) {
        9 => 'turn-slight-right',
        10 => 'turn-right',
        11 => 'turn-sharp-right',
        12 => 'uturn-right',
        13 => 'uturn-left',
        14 => 'turn-sharp-left',
        15 => 'turn-left',
        16 => 'turn-slight-left',
        18 || 20 => 'ramp-right',
        19 || 21 => 'ramp-left',
        23 => 'keep-right',
        24 => 'keep-left',
        25 || 37 || 38 => 'merge',
        26 || 27 => 'roundabout-right',
        28 || 29 => 'ferry',
        _ => '',
      };

  /// Traçado do Valhalla (precisão de 6 casas).
  static List<LatLng> decodePolyline6(String s) {
    final out = <LatLng>[];
    var i = 0, lat = 0, lng = 0;
    while (i < s.length) {
      var shift = 0, result = 0, b = 0;
      do {
        b = s.codeUnitAt(i++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      lat += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      shift = 0;
      result = 0;
      do {
        b = s.codeUnitAt(i++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      lng += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      out.add(LatLng(lat / 1e6, lng / 1e6));
    }
    return out;
  }
}
