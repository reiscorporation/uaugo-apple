// ============================================================================
// places_service.dart — Busca de lugares (Places API)
//
// O que faz: Sugestões enquanto digita e os detalhes (posição) do lugar
//   escolhido. Passa pelo SERVIDOR (função "places", functions/maps.js), que
//   guarda a chave do Google: ela não fica dentro do app.
// Quem usa: PlaceSearchPage ("Para onde?" e paradas do roteiro).
// Onde mexer: Custo: cada busca é cobrada pelo Google (usa sessão para
//   baratear). Limite diário por usuário: functions/maps.js (LIMITS).
// ============================================================================

import 'dart:convert';
import 'dart:math';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../logic/address_abbrev.dart';
import '../logic/find_places.dart';
import '../logic/spoken_place.dart' show spokenQueries;
import '../l10n/i18n.dart';
import '../logic/address_street.dart';
import '../logic/offline_coverage.dart' show offlineStateName;
import '../logic/offline_search.dart';
import 'offline_map_store.dart';
import 'offline_route_service.dart';
import 'offline_search_service.dart';

/// Sugestão da busca (ainda sem coordenadas).
class PlaceSuggestion {
  final String placeId;
  final String title; // ex.: "Posto Shell"
  final String subtitle; // ex.: "Urubici - SC"

  /// Distância até a posição do piloto (null = o Google não informou).
  final int? meters;

  /// Tipos do Google ("restaurant", "establishment", "route"...).
  final List<String> types;
  const PlaceSuggestion(this.placeId, this.title, this.subtitle,
      [this.meters, this.types = const []]);

  /// É um estabelecimento (tem horário)? Rua, cidade e endereço não.
  bool get isEstablishment => types.contains('establishment');
}

/// Mais perto primeiro; sem distância, no fim (mantendo a ordem do Google).
List<PlaceSuggestion> sortByDistance(List<PlaceSuggestion> list) {
  final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
  indexed.sort((a, b) {
    final d = (a.$2.meters ?? 1 << 40).compareTo(b.$2.meters ?? 1 << 40);
    return d != 0 ? d : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// Lugar escolhido: nome e posição.
class PlaceDetails {
  final String name;
  final String address;
  final double lat;
  final double lng;
  const PlaceDetails(this.name, this.address, this.lat, this.lng);
}

/// Busca de lugares por nome (Places API "New"), igual ao Google Maps.
///
/// Custo: a cobrança é por "sessão" (digitação + escolha do lugar); por isso
/// o mesmo token de sessão vai em todas as buscas e no detalhe escolhido.
class PlacesService {
  static bool get available => true;

  static final _fn =
      FirebaseFunctions.instanceFor(region: 'southamerica-east1');

  String _session = _newSession();

  /// A última busca falhou por falta de conexão (ou servidor fora).
  bool lastFailed = false;

  /// Motivo da última falha (código do Firebase ou tipo do erro). 26/11:
  /// um testador via "Sem internet" com o Waze buscando normal; a busca nem
  /// chegava ao servidor. Agora a tela mostra o motivo real e o código.
  String? lastErrorCode;

  /// Texto para a tela de busca conforme o motivo da falha.
  String failMessage() {
    final c = lastErrorCode ?? '?';
    return switch (c) {
      'sem-internet' => tr('Sem internet: não achei esse lugar nos estados baixados. Confira o nome ou tente só a cidade.'),
      'unauthenticated' || 'permission-denied' => tr(
          'O servidor não confirmou o app. Atualize o UauGo e o Google Play Services (ou o iPhone) e tente de novo. (código: {0})', [c]),
      'resource-exhausted' => tr('Limite diário de buscas atingido. Tente amanhã.'),
      'deadline-exceeded' || 'TimeoutException' => tr(
          'O servidor demorou para responder. Toque em Tentar de novo. (código: {0})', [c]),
      _ => tr('📵 Não foi possível falar com o servidor da busca.\nOs destinos recentes acima funcionam sem internet. Os avisos de radar e velocidade continuam funcionando. (código: {0})', [c]),
    };
  }

  static DateTime? _offlineAt;

  /// Sem internet e com estado baixado: a busca é feita no celular. Guarda
  /// o "sem internet" por 15 s, para não testar a cada letra.
  static Future<bool> _offline() async {
    final t = _offlineAt;
    if (t != null && DateTime.now().difference(t).inSeconds.abs() < 15) return true;
    try {
      if ((await OfflineMapStore.instance()).states.isEmpty) return false;
      final off = !await OfflineRouteService.online();
      _offlineAt = off ? DateTime.now() : null;
      return off;
    } catch (_) {
      return false;
    }
  }

  static String _kindLabel(String k) => switch (k) {
        'C' => tr('Cidade'),
        'B' => tr('Bairro'),
        _ => '',
      };

  static PlaceSuggestion _fromOffline(OfflineHit h) => PlaceSuggestion(
        'off:${h.lat},${h.lng}',
        h.name,
        [
          _kindLabel(h.kind),
          if (h.kind != 'C') h.city,
          offlineStateName(h.uf),
        ].where((x) => x.isNotEmpty).join(' · '),
        h.meters,
      );

  Future<List<PlaceSuggestion>> _searchOffline(
      String text, double? lat, double? lng) async {
    try {
      final r = await OfflineSearchService.search(expandAddressAbbrev(text),
          lat: lat, lng: lng);
      if (r.isNotEmpty) {
        lastErrorCode = null;
        return [for (final h in r) _fromOffline(h)];
      }
    } catch (e) {
      debugPrint('Busca sem internet falhou: $e');
    }
    lastFailed = true;
    lastErrorCode = 'sem-internet';
    return const [];
  }

  /// "Procurar posto" sem internet: os mais perto, nos estados baixados.
  static Future<List<FoundPlace>> _findOffline(String what, double lat, double lng) async {
    final r = await OfflineSearchService.search(what, lat: lat, lng: lng, nearest: true);
    return [
      for (final h in r)
        FoundPlace(name: h.name, address: h.city, lat: h.lat, lng: h.lng, meters: 0),
    ];
  }

  static String _offlineQuery(FindCategory? c, String? text) => switch (c) {
        null => text ?? '',
        FindCategory.fuel => 'posto',
        FindCategory.food => 'restaurante',
        FindCategory.snack => 'lanchonete',
        FindCategory.cafe => 'cafe',
        FindCategory.bakery => 'padaria',
        FindCategory.lodging => 'hotel',
        FindCategory.mechanic => 'oficina',
        FindCategory.tire => 'borracharia',
        FindCategory.pharmacy => 'farmacia',
        FindCategory.atm => 'banco',
        FindCategory.market => 'mercado',
        FindCategory.parking => 'estacionamento',
        FindCategory.pizza => 'pizzaria',
        FindCategory.bbq => 'churrascaria',
        FindCategory.icecream => 'sorveteria',
        FindCategory.burger => 'burger',
        FindCategory.carwash => 'lava',
        _ => c.name,
      };

  /// Falha passageira (rede, servidor ocupado): vale tentar de novo.
  static bool _transient(Object e) =>
      e is! FirebaseFunctionsException ||
      const {'deadline-exceeded', 'unavailable', 'internal', 'unknown', 'cancelled'}
          .contains(e.code);

  /// Token de sessão: o Google cobra a busca inteira (várias letras +
  /// escolha) como uma consulta só.
  static String _newSession() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  /// Chama a função "places" do servidor e devolve o resultado como Map.
  Future<Map<String, dynamic>> _call(Map<String, dynamic> data) async {
    data = {...data, 'lang': I18n.code};
    Future<Map<String, dynamic>> once() async {
      final res = await _fn
          .httpsCallable('places',
              // 15 -> 20 s: a 1ª chamada também pega o atestado do app
              // (App Check), que pode demorar em celular simples.
              options:
                  HttpsCallableOptions(timeout: const Duration(seconds: 20)))
          .call(data);
      return jsonDecode(jsonEncode(res.data)) as Map<String, dynamic>;
    }
    try {
      return await once();
    } catch (e) {
      // Uma segunda tentativa em falha passageira (26/11).
      if (!_transient(e)) rethrow;
      debugPrint('Busca: falhou ($e), tentando de novo');
      await Future<void>.delayed(const Duration(seconds: 1));
      return once();
    }
  }

  /// Sugestões enquanto o usuário digita (perto de [nearLat]/[nearLng], se
  /// houver). Sem restrição de país: dá para buscar cidades no exterior.
  Future<List<PlaceSuggestion>> search(String text,
      {double? nearLat, double? nearLng}) async {
    if (text.trim().length < 3) return const [];
    lastFailed = false;
    if (await _offline()) return _searchOffline(text, nearLat, nearLng);
    // "av. aparecido savegnago" não achava "Avenida Aparecido Savegnago":
    // com abreviação, busca também por extenso e junta (por extenso primeiro).
    final full = expandAddressAbbrev(text);
    if (full != text.trim()) {
      final both = await Future.wait([
        _search(full, nearLat, nearLng),
        _search(text, nearLat, nearLng),
      ]);
      final seen = <String>{};
      final out = [
        for (final l in both)
          for (final s in l)
            if (seen.add(s.placeId)) s
      ];
      lastFailed = both.every((l) => l.isEmpty) && lastFailed;
      return sortByDistance(out);
    }
    return _search(text, nearLat, nearLng);
  }

  /// Destino falado (Gemini, Assistente, Siri): encurta até achar.
  Future<List<PlaceSuggestion>> searchSpoken(String text,
      {double? nearLat, double? nearLng}) async {
    for (final q in spokenQueries(text)) {
      final r = await search(q, nearLat: nearLat, nearLng: nearLng);
      if (r.isNotEmpty) return r;
    }
    return const [];
  }

  Future<List<PlaceSuggestion>> _search(
      String text, double? nearLat, double? nearLng) async {
    try {
      final data = await _call({
        'action': 'autocomplete',
        'input': text.trim(),
        'sessionToken': _session,
        if (nearLat != null && nearLng != null) ...{
          'lat': nearLat,
          'lng': nearLng,
        },
      });
      final list = (data['suggestions'] as List?) ?? const [];
      final out = list
          .map((s) => s['placePrediction'] as Map<String, dynamic>?)
          .whereType<Map<String, dynamic>>()
          .map((p) => PlaceSuggestion(
                p['placeId'] as String,
                (p['structuredFormat']?['mainText']?['text'] ??
                    p['text']?['text'] ??
                    '') as String,
                (p['structuredFormat']?['secondaryText']?['text'] ?? '')
                    as String,
                (p['distanceMeters'] as num?)?.toInt(),
                [for (final t in (p['types'] as List?) ?? const []) '$t'],
              ))
          .toList();
      lastErrorCode = null;
      return sortByDistance(out);
    } catch (e) {
      lastFailed = true;
      lastErrorCode = e is FirebaseFunctionsException ? e.code : e.runtimeType.toString();
      debugPrint('Busca falhou: $lastErrorCode | $e');
      return const [];
    }
  }

  /// "UauGo, procurar posto": lugares da [category] no caminho ([polyline],
  /// a rota codificada) ou perto de (lat, lng). [limit] = já usou as buscas
  /// do dia (teto contra abuso, functions/maps.js).
  /// Sem [category], busca o [text] falado ("loja de moto").
  Future<({List<FoundPlace> places, bool limit})> find(
    FindCategory? category, {
    String? text,
    bool cheap = false,
    required double lat,
    required double lng,
    String? polyline,
  }) async {
    if (await _offline()) {
      try {
        return (
          places: await _findOffline(_offlineQuery(category, text), lat, lng),
          limit: false
        );
      } catch (_) {
        return (places: const <FoundPlace>[], limit: false);
      }
    }
    try {
      final d = await _call({
        'action': 'find',
        'category': category?.name ?? 'text',
        if (category == null) 'text': text,
        'cheap': cheap,
        'lat': lat,
        'lng': lng,
        if (polyline != null && polyline.isNotEmpty) 'polyline': polyline,
      });
      final list = (d['places'] as List?) ?? const [];
      return (
        places: [
          for (final p in list.whereType<Map>())
            FoundPlace(
              name: (p['name'] ?? '') as String,
              address: (p['address'] ?? '') as String,
              lat: (p['lat'] as num).toDouble(),
              lng: (p['lng'] as num).toDouble(),
              price: p['price'] as String?,
              open: p['open'] as bool?,
              next: p['next'] is String
                  ? DateTime.tryParse(p['next'] as String)?.toLocal()
                  : null,
              meters: 0,
            ),
        ],
        limit: false,
      );
    } on FirebaseFunctionsException catch (e) {
      return (places: const <FoundPlace>[], limit: e.code == 'resource-exhausted');
    } catch (_) {
      return (places: const <FoundPlace>[], limit: false);
    }
  }

  /// IA (Gemini, pelo servidor, functions/ai.js): entende um pedido falado
  /// livre ("restaurante bom e barato", "me leva pra casa"). Null se falhar
  /// (sem internet): o app usa o texto como está.
  Future<({String action, String category, String query, bool cheap, String saved})?>
      interpret(String text) async {
    try {
      final res = await _fn
          .httpsCallable('interpret',
              options: HttpsCallableOptions(timeout: const Duration(seconds: 20)))
          .call({'text': text});
      final d = Map<String, dynamic>.from(res.data as Map);
      return (
        action: (d['action'] ?? 'find') as String,
        category: (d['category'] ?? '') as String,
        query: (d['query'] ?? '') as String,
        cheap: d['cheap'] == true,
        saved: (d['saved'] ?? '') as String,
      );
    } catch (_) {
      return null;
    }
  }

  /// Posição e nome do lugar escolhido (encerra a sessão de busca).
  Future<PlaceDetails?> details(PlaceSuggestion s) async {
    if (s.placeId.startsWith('off:')) {
      final p = s.placeId.substring(4).split(',');
      return PlaceDetails(s.title, s.subtitle, double.parse(p[0]), double.parse(p[1]));
    }
    try {
      final d = await _call({
        'action': 'details',
        'placeId': s.placeId,
        'sessionToken': _session,
      });
      _session = _newSession(); // a sessão termina ao escolher um lugar
      final loc = d['location'] as Map<String, dynamic>?;
      if (loc == null) return null;
      // O nome é o da sugestão (o servidor não pede o nome ao Google:
      // fica mais barato).
      final pd = PlaceDetails(
        s.title,
        (d['formattedAddress'] ?? s.subtitle) as String,
        (loc['latitude'] as num).toDouble(),
        (loc['longitude'] as num).toDouble(),
      );
      // Rua do endereço: o motor encaixa o destino nela.
      AddressHints.remember(pd.lat, pd.lng, pd.address);
      return pd;
    } catch (_) {
      return null;
    }
  }
}
