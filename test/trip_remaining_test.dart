import 'package:comboio/logic/shared_place.dart';
import 'package:comboio/logic/trip_remaining.dart';
import 'package:comboio/models/expedition.dart';
import 'package:comboio/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Stop s(String id, int d) => Stop(id: id, name: id, lat: 0, lng: 0, order: 0,
      createdBy: 'x', legDistanceM: d, legDurationS: d ~/ 10);
  final t = Trip(title: 'T', plan: const TripPlan(),
      stops: [s('saida', 0), s('posto', 1000), s('cafe', 2000), s('destino', 3000)]);

  test('parada visitada sai e o trecho dela soma no seguinte', () {
    final r = withoutVisited(t, {'saida', 'posto'});
    expect([for (final x in r.stops) x.id], ['saida', 'cafe', 'destino']);
    expect([for (final x in r.stops) x.legDistanceM], [0, 3000, 3000]);
    expect([for (final x in r.stops) x.order], [0, 1, 2]);
    expect(r.distanceM, t.distanceM);
    expect(r.durationS, t.durationS);
  });

  test('saída e destino nunca saem', () {
    final r = withoutVisited(t, {'saida', 'posto', 'cafe', 'destino'});
    expect([for (final x in r.stops) x.id], ['saida', 'destino']);
    expect(r.distanceM, 6000);
  });

  test('link do convite para acompanhar', () {
    expect(companionCodeFromLink('uaugo://acompanhar?c=abcd2345'), 'ABCD2345');
    expect(companionCodeFromLink('https://helpaitechcomboio.web.app/acompanhar?c=ABCD-2345'), 'ABCD2345');
    expect(companionCodeFromLink('uaugo://clube?c=ABCD2345'), null);
    expect(companionCodeFromLink('https://site-falso.com/acompanhar?c=ABCD2345'), null);
  });
}
