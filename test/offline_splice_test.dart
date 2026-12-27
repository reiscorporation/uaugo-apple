import 'package:comboio/logic/geo.dart';
import 'package:comboio/logic/navigation.dart';
import 'package:comboio/logic/simulation.dart';
import 'package:comboio/models/expedition.dart';
import 'package:comboio/models/trip.dart';
import 'package:comboio/services/trip_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

Stop stop(String n, double la, double lo, int o,
        {int d = 0, int t = 0, List<NavStep> steps = const []}) =>
    Stop(id: 'p$o', name: n, lat: la, lng: lo, order: o, createdBy: '',
        legDistanceM: d, legDurationS: t, steps: steps);

void main() {
  test('emenda na divisa: segue até o destino de verdade, sem "chegou" no meio', () {
    // Rota antiga para o norte: 0,00 -> 0,30 grau (~33,4 km), parada em 0,20.
    final line = [for (var i = 0; i <= 30; i++) LatLng(-20 + i / 100, -47)];
    final w = RouteWalker([for (final p in line) (p.latitude, p.longitude)]);
    const dentro = NavStep(-19.95, -47, 'antes da divisa', 'turn-left');
    const fora = NavStep(-19.85, -47, 'depois da divisa', 'turn-right');
    final old = Trip(
        title: 'Uberaba',
        plan: TripPlan(polyline: encodePolyline(line)),
        stops: [
          stop('Saída', -20, -47, 0),
          stop('Posto', -19.8, -47, 1, d: 22240, t: 1000, steps: const [dentro, fora]),
          stop('Uberaba', -19.7, -47, 2, d: 11120, t: 500),
        ]);
    // Saiu da rota 1 km a leste; volta a ela em 0,10.
    final part = Trip(
        title: '',
        plan: TripPlan(polyline: encodePolyline(const [
          LatLng(-19.98, -46.99), LatLng(-19.9, -46.99), LatLng(-19.9, -47)])),
        stops: [
          stop('Sua posição', -19.98, -46.99, 0),
          stop('', -19.9, -47, 1, d: 10000, t: 600, steps: const [
            NavStep(-19.9, -46.99, 'volte à rota', 'turn-left'),
            NavStep(-19.9, -47, 'Você chegou', ''),
          ]),
        ]);
    final join = w.project(-19.9, -47).along;
    final t = TripService.splice(old, w, part, old.stops.sublist(1), join);

    expect(t.stops.map((s) => s.name), ['Sua posição', 'Posto', 'Uberaba']);
    expect(t.stops[1].steps.map((s) => s.text), ['volte à rota', 'depois da divisa']);
    expect(t.stops[1].legDistanceM, closeTo(21120, 80));
    expect(t.stops[1].legDurationS, closeTo(1100, 5));
    expect(t.stops[2].legDistanceM, 11120);
    final pts = decodePolyline(t.plan.polyline);
    expect(pts.first.longitude, closeTo(-46.99, 1e-5));
    expect(pts.last.latitude, closeTo(-19.7, 1e-5));
  });
}
