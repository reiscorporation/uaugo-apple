// "Onde você quer chegar?" em lugares grandes (funções puras, para os testes).
//
// 04/12: no Novo Shopping a rota terminava na avenida, fora do shopping (o
// Google levava para dentro). Agora, ao escolher um shopping, hospital,
// aeroporto, faculdade, estádio..., o app mostra as entradas do mapa aberto
// (OSM, base gerada na VPS: vps-helpaitech/pois/gerar_entradas.py) e a
// pessoa escolhe; ou toca no mapa.

import 'dart:math';

import '../l10n/i18n.dart';
import 'radars.dart' show distanceMeters;

/// Uma entrada do lugar.
class Entrance {
  final double lat;
  final double lng;

  /// main | entrance | parking_entrance | gate | parking
  final String kind;
  final String name;
  const Entrance(this.lat, this.lng, this.kind, this.name);

  /// Texto do botão ("Portaria principal", "Estacionamento G2"...).
  String get label {
    final base = switch (kind) {
      'main' => tr('Portaria principal'),
      'parking_entrance' => tr('Entrada do estacionamento'),
      'gate' => tr('Entrada de veículos (cancela)'),
      'parking' => tr('Estacionamento'),
      _ => tr('Entrada'),
    };
    return name.isEmpty ? base : '$base · $name';
  }
}

/// Lugar grande com as entradas achadas no mapa aberto.
class Venue {
  final String name;
  final String kind; // mall, hospital, terminal...
  final double minLat, minLng, maxLat, maxLng;
  final List<Entrance> entrances;
  const Venue(this.name, this.kind, this.minLat, this.minLng, this.maxLat,
      this.maxLng, this.entrances);

  double get centerLat => (minLat + maxLat) / 2;
  double get centerLng => (minLng + maxLng) / 2;

  /// Lê um item do arquivo da VPS; null se vier quebrado.
  static Venue? fromJson(dynamic j) {
    try {
      final b = (j['b'] as List).cast<num>();
      return Venue(
        (j['n'] ?? '') as String,
        (j['k'] ?? '') as String,
        b[0].toDouble(), b[1].toDouble(), b[2].toDouble(), b[3].toDouble(),
        [
          for (final e in (j['e'] as List))
            Entrance((e[0] as num).toDouble(), (e[1] as num).toDouble(),
                e[2] as String, (e.length > 3 ? e[3] : '') as String)
        ],
      );
    } catch (_) {
      return null;
    }
  }

  /// O ponto está no lugar (com [marginM] metros de folga)?
  bool contains(double lat, double lng, {double marginM = 60}) {
    final dLat = marginM / 111320.0;
    final dLng = marginM / (111320.0 * cos(lat * pi / 180));
    return lat >= minLat - dLat &&
        lat <= maxLat + dLat &&
        lng >= minLng - dLng &&
        lng <= maxLng + dLng;
  }

  double get _areaDeg => (maxLat - minLat) * (maxLng - minLng);
}

/// Arquivos da VPS que podem ter o lugar do ponto (quadrados de 0,1°: o do
/// ponto e os vizinhos, se o ponto estiver a menos de ~1 km da borda).
List<String> tileKeysFor(double lat, double lng) {
  final keys = <String>{};
  for (final dLat in const [-0.01, 0.0, 0.01]) {
    for (final dLng in const [-0.01, 0.0, 0.01]) {
      keys.add('${((lat + dLat) * 10).floor()}_${((lng + dLng) * 10).floor()}');
    }
  }
  return keys.toList();
}

Set<String> _tokens(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const to = 'aaaaaeeeeiiiiooooouuuuc';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b
      .toString()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.length >= 3)
      .toSet();
}

/// O lugar escolhido (ponto + nome do Google) entre os da base: o que contém
/// o ponto, preferindo o de nome parecido e, empatado, o menor (a loja de
/// dentro do shopping é o shopping; o shopping dentro de um terreno maior,
/// o shopping). Null = nenhum.
Venue? findVenue(List<Venue> venues, double lat, double lng, String name) {
  final want = _tokens(name);
  Venue? best;
  var bestScore = -1.0;
  for (final v in venues) {
    if (v.entrances.isEmpty || !v.contains(lat, lng)) continue;
    final common = want.intersection(_tokens(v.name)).length.toDouble();
    // Nome em comum vale mais; depois, o menor lugar.
    final score = common * 1000 - v._areaDeg * 1e6;
    if (score > bestScore) {
      bestScore = score;
      best = v;
    }
  }
  return best;
}

/// Entradas em ordem para os botões: portaria, estacionamento..., sem duas
/// quase no mesmo ponto (até 15 m).
List<Entrance> entranceOptions(Venue v) {
  const order = {'main': 0, 'parking_entrance': 1, 'gate': 2, 'parking': 3, 'entrance': 4};
  final sorted = [...v.entrances]
    ..sort((a, b) => (order[a.kind] ?? 9).compareTo(order[b.kind] ?? 9));
  final out = <Entrance>[];
  for (final e in sorted) {
    if (out.any((o) => distanceMeters(o.lat, o.lng, e.lat, e.lng) < 15)) continue;
    out.add(e);
    if (out.length >= 6) break;
  }
  return out;
}
