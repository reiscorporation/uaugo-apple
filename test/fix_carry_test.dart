// Correção do limite da via segue pela estrada (01/12): antes só 300 m.
import 'package:comboio/logic/speed.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // ~111 m por 0,001 grau de latitude.
  double lat(double m) => -21.0 + m / 111320.0;

  test('segue depois dos 300 m enquanto o mapa não muda', () {
    final c = FixCarry();
    expect(c.update(lat(0), -47.0, fixHere: 60, mapHere: 110), 60);
    expect(c.update(lat(250), -47.0, fixHere: 60, mapHere: 110), 60);
    expect(c.update(lat(800), -47.0, mapHere: 110), 60);
    expect(c.update(lat(3000), -47.0, mapHere: 110), 60);
  });

  test('para quando o mapa mostra outro limite', () {
    final c = FixCarry();
    c.update(lat(0), -47.0, fixHere: 60, mapHere: 110);
    expect(c.update(lat(500), -47.0, mapHere: 80), isNull);
    expect(c.update(lat(600), -47.0, mapHere: 110), isNull); // não volta
  });

  test('para depois de 5 km', () {
    final c = FixCarry();
    c.update(lat(0), -47.0, fixHere: 60, mapHere: null);
    for (var m = 500.0; m <= 5000; m += 500) {
      expect(c.update(lat(m), -47.0), 60, reason: '$m m');
    }
    expect(c.update(lat(5600), -47.0), isNull);
  });

  test('sem correção não inventa limite', () {
    expect(FixCarry().update(lat(0), -47.0, mapHere: 80), isNull);
  });
}
