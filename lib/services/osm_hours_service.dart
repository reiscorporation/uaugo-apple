// ============================================================================
// osm_hours_service.dart — "Aberto agora / Fechado" pelo nosso banco (29/11)
//
// O que faz: Baixa (uma vez por versão) os horários dos estabelecimentos do
//   estado (public/horarios/UF.json.gz, gerados do OpenStreetMap) e acha o
//   horário das sugestões da busca pelo nome e pela distância. Sem custo:
//   substitui a consulta paga ao Google (US$ 0,02 cada) na busca digitada.
// Quem usa: PlaceSearchPage ("Para onde?") e CarService (busca do carro).
// Onde mexer: gerador em C:\UauGo-mapa\horarios\extrair.py (lê o mapa do
//   OpenStreetMap); leitura do horário em lib/logic/osm_hours.dart.
// ============================================================================

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logic/open_status.dart';
import '../logic/osm_hours.dart';
import 'places_service.dart';

/// Um estabelecimento com horário: posição e o texto do OpenStreetMap.
class _Hours {
  final double lat, lng;
  final String text;

  /// Palavras do nome (sem acento, sem "loja", "de", números...).
  final Set<String> words;
  const _Hours(this.lat, this.lng, this.text, this.words);
}

const _stop = {
  'de', 'da', 'do', 'das', 'dos', 'e', 'a', 'o', 'as', 'os', 'loja', 'unidade',
  'filial', 'ltda', 'me', 'eireli', 'sa', 'the', 'centro',
};

/// Palavras que contam no nome ("Martins Supermercados - Loja 3" ->
/// {martins, supermercados}).
Set<String> placeWords(String name) => {
      for (final w in normalizePlaceName(name).split(' '))
        if (w.length >= 2 && !_stop.contains(w) && int.tryParse(w) == null) w,
    };

/// Mesmo lugar pelo nome: as palavras de um estão todas no outro
/// ("Supermercados Martins" = "Martins Supermercados - Loja 3").
bool sameName(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return false;
  final (small, big) = a.length <= b.length ? (a, b) : (b, a);
  // uma palavra só precisa ser comprida ("Drogal" sim, "Bar" não)
  if (small.length == 1 && small.first.length < 5) return false;
  return big.containsAll(small);
}

/// Nome sem acento, sem pontuação e em minúsculas ("Pizzaria São João!" ->
/// "pizzaria sao joao").
String normalizePlaceName(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    final c = i >= 0 ? to[i] : ch;
    b.write(RegExp(r'[a-z0-9]').hasMatch(c) ? c : ' ');
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

double _distM(double la1, double lo1, double la2, double lo2) {
  const r = 6371000.0;
  final p1 = la1 * pi / 180, p2 = la2 * pi / 180;
  final dp = (la2 - la1) * pi / 180, dl = (lo2 - lo1) * pi / 180;
  final a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
  return 2 * r * atan2(sqrt(a), sqrt(1 - a));
}

List<_Hours> _index(Uint8List gz) {
  final j = jsonDecode(utf8.decode(gzip.decode(gz))) as Map<String, dynamic>;
  final out = <_Hours>[];
  for (final l in (j['p'] as List? ?? const [])) {
    final e = l as List;
    final w = placeWords(e[0] as String);
    if (w.isEmpty) continue;
    out.add(_Hours((e[1] as num) / 1e5, (e[2] as num) / 1e5, e[3] as String, w));
  }
  return out;
}

class OsmHoursService {
  OsmHoursService._();
  static final instance = OsmHoursService._();

  Map<String, dynamic>? _ufs; // UF -> [minLat, minLng, maxLat, maxLng]
  String _v = '';
  DateTime? _indexAt;
  final Map<String, List<_Hours>> _byUf = {};
  final Map<String, Future<void>> _loading = {};

  /// Índice dos estados (public/horarios/index.json), uma vez por dia.
  Future<void> _loadIndex() async {
    if (_ufs != null && _indexAt != null &&
        DateTime.now().difference(_indexAt!).inHours < 24) {
      return;
    }
    try {
      final b = await FirebaseStorage.instance
          .ref('public/horarios/index.json')
          .getData(256 * 1024);
      if (b == null) return;
      final j = jsonDecode(utf8.decode(b)) as Map<String, dynamic>;
      _ufs = (j['ufs'] as Map?)?.cast<String, dynamic>() ?? {};
      _v = '${j['v'] ?? ''}';
      _indexAt = DateTime.now();
    } catch (e) {
      debugPrint('Horários: sem índice ($e)');
    }
  }

  /// Arquivo do estado (no celular; baixa de novo só se a versão mudou).
  Future<void> _loadUf(String uf) async {
    if (_byUf.containsKey(uf)) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/horarios_$uf.json.gz');
      final prefs = await SharedPreferences.getInstance();
      final k = 'horarios_v_$uf';
      Uint8List? bytes;
      if (await file.exists() && prefs.getString(k) == _v) {
        bytes = await file.readAsBytes();
      } else {
        bytes = await FirebaseStorage.instance
            .ref('public/horarios/$uf.json.gz')
            .getData(20 * 1024 * 1024);
        if (bytes == null) return;
        await file.writeAsBytes(bytes, flush: true);
        await prefs.setString(k, _v);
      }
      _byUf[uf] = await compute(_index, bytes);
    } catch (e) {
      debugPrint('Horários $uf: $e');
    }
  }

  /// Carrega os estados a até [km] do ponto.
  Future<void> _near(double lat, double lng, double km) async {
    await _loadIndex();
    final dLat = km / 111.0, dLng = km / 100.0;
    final jobs = <Future<void>>[];
    for (final e in (_ufs ?? const {}).entries) {
      final b = e.value;
      if (b is! List || b.length < 4) continue;
      if (lat + dLat < (b[0] as num) || lat - dLat > (b[2] as num) ||
          lng + dLng < (b[1] as num) || lng - dLng > (b[3] as num)) {
        continue;
      }
      jobs.add(_loading[e.key] ??= _loadUf(e.key));
    }
    await Future.wait(jobs);
  }

  /// Horário das sugestões que são estabelecimentos, achado pelo nome e
  /// pela distância até o piloto (a que o Google informa). Sem a posição,
  /// ou sem achar com segurança, não devolve nada para o lugar.
  Future<Map<String, OpenStatus>> statusFor(List<PlaceSuggestion> list,
      {double? lat, double? lng}) async {
    final out = <String, OpenStatus>{};
    if (lat == null || lng == null || !list.any((s) => s.isEstablishment)) {
      return out;
    }
    // estados até a sugestão mais longe (de 40 a 150 km)
    var far = 40.0;
    for (final x in list) {
      if (x.isEstablishment && x.meters != null) far = max(far, x.meters! / 1000 + 5);
    }
    await _near(lat, lng, min(far, 150));
    if (_byUf.isEmpty) return out;
    final now = DateTime.now();
    for (final s in list) {
      if (!s.isEstablishment) continue;
      final h = _match(s, lat, lng);
      if (h == null) continue;
      final st = osmOpenStatus(h.text, now: now);
      if (st.known) out[s.placeId] = st;
    }
    return out;
  }

  _Hours? _match(PlaceSuggestion s, double lat, double lng) {
    final name = placeWords(s.title);
    if (name.isEmpty) return null;
    final m = s.meters;
    final tol = m == null ? 30000.0 : max(400.0, m * 0.08);
    final ok = <(double, _Hours)>[];
    for (final list in _byUf.values) {
      for (final c in list) {
        // distância primeiro (barata): só os lugares na distância certa
        final d = _distM(lat, lng, c.lat, c.lng);
        final err = m == null ? d : (d - m).abs();
        if (err > tol || !sameName(name, c.words)) continue;
        ok.add((err, c));
      }
    }
    if (ok.isEmpty) return null;
    ok.sort((a, b) => a.$1.compareTo(b.$1));
    // Rede com várias lojas perto (mesma distância): se os horários forem
    // diferentes, não dá para saber qual é; não mostra.
    final best = ok.first;
    for (final o in ok.skip(1)) {
      if (o.$2.text != best.$2.text && (m == null || o.$1 < best.$1 + 300)) return null;
    }
    return best.$2;
  }
}
