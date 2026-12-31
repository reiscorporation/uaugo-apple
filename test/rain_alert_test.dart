import 'package:comboio/logic/weather.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const n = RainLevel.none, l = RainLevel.light, s = RainLevel.storm;
  (RainLevel, int)? pick(List<RainLevel> v,
          {RainLevel prev = n, bool paused = false, RainLevel last = n, bool here = true}) =>
      pickRainAlert(v, prevHere: prev, paused: paused, lastLevel: last, warnHere: here);

  test('tempestade à frente avisa; na pausa, não repete', () {
    expect(pick([n, n, s]), (s, 2));
    expect(pick([n, n, s], paused: true, last: s), isNull);
    expect(pick([n, n, s], paused: true, last: l), (s, 2));
  });
  test('chuva que começa aqui avisa mesmo com a da frente na pausa', () {
    expect(pick([l, s], paused: true, last: s), (l, 0));
    expect(pick([l, s], prev: l, paused: true, last: s), isNull);
    expect(pick([l, s], paused: true, last: s, here: false), isNull);
  });
  test('Jundiaí 28/12 18h: trovoada de um modelo só já avisa', () {
    expect(rainConsensus(95, const [0.6, 0, 0.1]).index, greaterThan(n.index));
    expect(rainConsensus(55, const [0.3, 0, 0.08]), n);
  });
}
