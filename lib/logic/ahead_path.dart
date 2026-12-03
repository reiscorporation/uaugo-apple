// ============================================================================
// ahead_path.dart — "Rota implícita": a via em que o piloto está, à frente
//
// O que faz: Sem rota traçada, o app pede ao motor o caminho de ~2 km na
//   direção do piloto e guarda só o trecho que segue a MESMA via (corta na
//   1ª manobra de verdade: conversão, alça, bifurcação, rotatória). Os
//   avisos (radar, pedágio, lombada, posto policial) passam a valer só sobre
//   esse traçado, como se houvesse rota (pedido do Ricardo, 03/12: radar da
//   pista contrária e pedágio da alça do Rodoanel anunciados sem rota). No
//   túnel, a estimativa de posição segue esse traçado.
// Quem usa: MapScreen (_refreshAhead, _checkRadars, _checkPois) e
//   RoadSnapper.drPath (túnel sem rota).
// Onde mexer: tipos de manobra que continuam a via em [continuesRoad].
// ============================================================================

import 'dart:math';

import 'simulation.dart';

/// Distância do ponto pedido ao motor, à frente do piloto (m).
const aheadTargetMeters = 2000.0;

/// Manobras do Valhalla que seguem a mesma via (não cortam o traçado):
/// início, "vira" (a via muda de nome), siga, siga em frente e convergência.
bool continuesRoad(int type) =>
    const {1, 2, 3, 7, 8, 22, 25, 37, 38}.contains(type);

/// Ponto a [meters] na direção [heading] (graus) a partir de lat/lng.
(double, double) pointAhead(double lat, double lng, double heading, double meters) {
  final r = heading * pi / 180;
  final dLat = cos(r) * meters / 111320;
  final dLng = sin(r) * meters / (111320 * cos(lat * pi / 180));
  return (lat + dLat, lng + dLng);
}

/// Traçado da rota do motor até a 1ª manobra que sai da via atual.
/// [maneuvers] = (tipo, índice do ponto onde começa) na ordem da rota.
List<(double, double)> cutAtFirstTurn(
    List<(double, double)> shape, List<(int, int)> maneuvers) {
  var end = shape.length - 1;
  for (final (type, begin) in maneuvers) {
    if (begin <= 0) continue;
    if (!continuesRoad(type)) {
      end = min(begin, shape.length - 1);
      break;
    }
  }
  return shape.sublist(0, end + 1);
}

/// Distância PELO TRAÇADO até o ponto, se ele estiver sobre o traçado (até
/// [side] m para o lado), à frente do piloto e até [range] m; senão null.
/// Ponto além do fim do traçado (depois de uma conversão) fica de fora.
double? aheadOnPath(RouteWalker w, double riderAlong, double lat, double lng,
    {required double side, required double range}) {
  final pr = w.project(lat, lng);
  if (!pr.offset.isFinite || pr.offset > side) return null;
  final d = pr.along - riderAlong;
  if (d <= 0 || d > range) return null;
  // Projeção na ponta do traçado = o ponto está depois do fim (não é dele).
  if (pr.along >= w.length - 1) return null;
  return d;
}
