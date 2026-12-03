// Via à frente sem rota (lib/logic/ahead_path.dart) e túnel (RoadSnapper).
import 'package:flutter_test/flutter_test.dart';
import 'package:comboio/logic/ahead_path.dart';
import 'package:comboio/logic/road_snapper.dart';
import 'package:comboio/logic/simulation.dart';

/// Reta para o sul a partir de -23.40, -46.76 (1 ponto a cada ~111 m).
List<(double, double)> south(int n) =>
    [for (var i = 0; i < n; i++) (-23.40 - i * 0.001, -46.76)];

void main() {
  test('corta na 1ª manobra que sai da via (alça, conversão)', () {
    final shape = south(20);
    // início, "vira" (nome muda), siga, saída pela alça no ponto 12
    final cut = cutAtFirstTurn(shape, [(1, 0), (7, 4), (8, 8), (20, 12), (5, 19)]);
    expect(cut.length, 13);
    expect(cutAtFirstTurn(shape, [(1, 0), (4, 19)]).length, 20);
  });

  test('ponto do lado (alça a 40 m) não é da via; na via e à frente é', () {
    final w = RouteWalker(south(20));
    // pedágio na pista, ~555 m à frente
    expect(aheadOnPath(w, 0, -23.405, -46.76, side: 15, range: 1000), closeTo(555, 10));
    // cabine na alça, ~40 m para o lado
    expect(aheadOnPath(w, 0, -23.405, -46.7596, side: 15, range: 1000), isNull);
    // já passou
    expect(aheadOnPath(w, 700, -23.405, -46.76, side: 15, range: 1000), isNull);
    // depois do fim do traçado (além da conversão)
    expect(aheadOnPath(w, 1500, -23.43, -46.76, side: 15, range: 2000), isNull);
  });

  test('túnel sem rota: segue a via à frente pela velocidade média, além de 60 s', () {
    final s = RoadSnapper()..drPath = RouteWalker(south(60));
    final t0 = DateTime(2026, 12, 3, 10);
    // 30 s andando para o sul a ~20 m/s com leituras boas
    for (var i = 0; i <= 30; i++) {
      s.update(GpsFix(
          lat: -23.40 - i * 20 / 111320, lng: -46.76, time: t0.add(Duration(seconds: i)),
          accuracy: 5, speed: 20, heading: 180, headingAccuracy: 5));
    }
    expect(s.drSpeed, closeTo(20, 0.5));
    // GPS some (túnel): 90 s de estimativa, 1 tick por segundo
    DisplayPosition? d;
    for (var k = 1; k <= 90; k++) {
      d = s.tick(t0.add(Duration(seconds: 30 + k))) ?? d;
    }
    expect(d, isNotNull);
    expect(d!.source, PositionSource.deadReckoning);
    // andou ~ (90 - 2,5) s × 20 m/s pela via (na linha, lng igual)
    final walked = (-23.40 - 30 * 20 / 111320 - d.lat) * 111320;
    expect(walked, greaterThan(1500));
    expect(d.lng, closeTo(-46.76, 0.0001));
  });
}
