import 'package:comboio/logic/lane_watch.dart';
import 'package:comboio/logic/radars.dart' show RoadPart;
import 'package:comboio/services/route_engine_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 28/12 (Ricardo, Marginal Tietê): na expressa, com a rota pela central.
void main() {
  // Duas pistas para o leste, a ~20 m: expressa ao norte, central ao sul.
  const la = -23.5170, k = 111320 * 0.917;
  double lng(double m) => -46.6600 + m / k;
  double lat(double m) => la + m / 110540;
  RoadPart way(double north, {bool oneway = true, bool back = false}) {
    final pts = [for (var m = -200.0; m <= 200; m += 40) (lat(north), lng(m))];
    return RoadPart(back ? pts.reversed.toList() : pts, oneway: oneway);
  }

  final t0 = DateTime(2026, 12, 28, 19, 19);
  LaneStart? drive(LaneWatch w,
      {double north = 20,
      RoadPart? road,
      double speed = 20,
      double accuracy = 5,
      int from = 0,
      int n = LaneWatch.confirm}) {
    LaneStart? got;
    for (var i = from; i < from + n; i++) {
      got ??= w.update(
        lat: lat(north),
        lng: lng(0),
        heading: 90,
        speed: speed,
        accuracy: accuracy,
        routeOffset: north.abs(),
        roads: [road ?? way(20)],
        offRoute: (a, _) => ((a - la) * 110540).abs(),
        now: t0.add(Duration(seconds: i)),
      );
    }
    return got;
  }

  test('na pista vizinha: recomeça nela, um pouco à frente', () {
    final w = LaneWatch();
    expect(drive(w, n: LaneWatch.confirm - 1), isNull);
    expect(w.onNeighbor, isTrue);
    final s = drive(w, from: LaneWatch.confirm - 1, n: 1)!;
    expect((s.lat - lat(20)).abs() * 110540, lessThan(0.5));
    expect((s.lng - lng(0)) * k, closeTo(60, 1));
    expect(s.bearing, closeTo(90, 1));
  });

  test('uma troca por vez', () {
    final w = LaneWatch();
    expect(drive(w), isNotNull);
    expect(drive(w, from: LaneWatch.confirm, n: 15), isNull);
    expect(drive(w, from: 30, n: 1), isNotNull);
  });

  test('na dúvida a rota fica', () {
    expect(drive(LaneWatch(), north: 6), isNull); // em cima da rota
    expect(drive(LaneWatch(), north: 11), isNull); // entre as duas
    expect(drive(LaneWatch(), accuracy: 30), isNull); // GPS ruim
    expect(drive(LaneWatch(), speed: 2), isNull); // parado no trânsito
    expect(drive(LaneWatch(), road: way(20, back: true)), isNull); // sentido oposto
    expect(drive(LaneWatch(), road: way(20, oneway: false)), isNull); // rua comum
    expect(drive(LaneWatch(), road: way(2)), isNull); // a própria via da rota
  });

  test('saída exata: o motor só usa a via do ponto', () {
    expect(RouteEngineService.startSide(90, exact: true)['radius'], 5);
    expect(RouteEngineService.startSide(90)['radius'], 40);
  });
}
