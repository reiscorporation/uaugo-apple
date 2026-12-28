// ============================================================================
// lane_watch.dart — Pista vizinha (expressa x central x local)
//
// O que faz: Percebe que o veículo anda na pista AO LADO da rota (Marginal
//   Tietê: a rota ia pela central e o piloto na expressa, a ~20 m) e diz de
//   que ponto dessa pista a rota deve recomeçar.
// Quem usa: MapScreen (_narrate e o limite de velocidade).
// Onde mexer: As distâncias e o número de leituras para confirmar.
// ============================================================================

import 'dart:math';

import 'radars.dart' show RoadPart;

/// De onde a rota recomeça: um ponto NA pista em que o veículo está, um
/// pouco à frente, e o rumo dela ali.
typedef LaneStart = ({double lat, double lng, double bearing});

/// 28/12 (Ricardo, Marginal Tietê): "estou na via expressa e ele está
/// entendendo que estamos na via do meio". Só saía da rota a 40 m dela, e as
/// pistas ficam a 15–25 m uma da outra.
class LaneWatch {
  /// Leituras seguidas (~1 por segundo) para refazer a rota.
  static const confirm = 6;

  /// Mais perto que isso da linha da rota: está nela.
  static const minOffset = 9.0;

  /// A pista vizinha precisa estar tantos metros mais perto que a rota.
  static const margin = 6.0;

  int _n = 0;
  DateTime _quietUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Já parece estar na pista vizinha: o limite da rota não vale aqui.
  bool get onNeighbor => _n >= 2;

  void reset() => _n = 0;

  /// Uma leitura do GPS. [roads]: a via mais perto do veículo;
  /// [offRoute]: distância de um ponto até a linha da rota. Devolve de onde
  /// recomeçar a rota quando confirma; na dúvida, null (a rota fica).
  LaneStart? update({
    required double lat,
    required double lng,
    required double heading,
    required double speed,
    required double accuracy,
    required double routeOffset,
    required List<RoadPart> roads,
    required double Function(double lat, double lng) offRoute,
    required DateTime now,
  }) {
    // Devagar, sem rumo ou com GPS ruim não se sabe a pista: não conta nem
    // a favor nem contra (em congestionamento a rota não fica trocando).
    if (speed < 5 || heading < 0 || !heading.isFinite || accuracy > 15) return null;
    final hit = routeOffset < minOffset
        ? null
        : _onWay(lat, lng, heading, speed, routeOffset, roads, offRoute);
    if (hit == null) {
      _n = 0;
      return null;
    }
    _n++;
    if (_n < confirm || now.isBefore(_quietUntil)) return null;
    // Uma troca por vez: a rota nova tem 20 s para chegar e valer.
    _quietUntil = now.add(const Duration(seconds: 20));
    return hit;
  }

  static LaneStart? _onWay(double lat, double lng, double heading, double speed,
      double routeOffset, List<RoadPart> roads, double Function(double, double) offRoute) {
    final k = cos(lat * pi / 180) * 111320;
    LaneStart? found;
    var bestD = double.infinity;
    for (final r in roads) {
      // Só pista de mão única (as da Marginal, rodovia dupla, avenida).
      if (!r.oneway || r.pts.length < 2) continue;
      for (var i = 1; i < r.pts.length; i++) {
        final (aLa, aLo) = r.pts[i - 1];
        final (bLa, bLo) = r.pts[i];
        final ax = (aLo - lng) * k, ay = (aLa - lat) * 110540;
        final dx = (bLo - aLo) * k, dy = (bLa - aLa) * 110540;
        final len2 = dx * dx + dy * dy;
        // A via que dá a volta entra em pedaços: o salto não é estrada.
        if (len2 == 0 || len2 > 90 * 90) continue;
        final t = ((-ax * dx - ay * dy) / len2).clamp(0.0, 1.0);
        final px = ax + t * dx, py = ay + t * dy;
        final d = sqrt(px * px + py * py);
        if (d >= bestD || d + margin > routeOffset) continue;
        final brg = (atan2(dx, dy) * 180 / pi + 360) % 360;
        if (_diff(brg, heading) > 30) continue;
        final la = lat + py / 110540, lo = lng + px / k;
        // É a própria pista da rota (linha um pouco diferente): não é outra.
        if (offRoute(la, lo) < minOffset - 2) continue;
        bestD = d;
        found = _ahead(r.pts, i, la, lo, brg, (speed * 3).clamp(20.0, 80.0), k);
      }
    }
    return found;
  }

  /// Anda [meters] PELA via (na curva, a linha reta caía na pista do lado).
  static LaneStart _ahead(List<(double, double)> pts, int i, double la, double lo,
      double brg, double meters, double k) {
    var left = meters;
    for (var j = i; j < pts.length; j++) {
      final (bLa, bLo) = pts[j];
      final dx = (bLo - lo) * k, dy = (bLa - la) * 110540;
      final len = sqrt(dx * dx + dy * dy);
      if (len > 90) break;
      if (len > 0) brg = (atan2(dx, dy) * 180 / pi + 360) % 360;
      if (len >= left) {
        return (lat: la + (bLa - la) * left / len, lng: lo + (bLo - lo) * left / len, bearing: brg);
      }
      left -= len;
      (la, lo) = (bLa, bLo);
    }
    return (lat: la, lng: lo, bearing: brg);
  }

  static double _diff(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }
}
