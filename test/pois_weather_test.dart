import 'package:comboio/logic/pois.dart';
import 'package:comboio/logic/weather.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('lombadas e postos policiais', () {
    // Lombada em (-28.00000, -49.00000) e posto 2 km ao sul.
    final idx = PoiIndex.fromCompact([
      -2800000, -4900000, 1,
      -200, 0, 2, // 0,002° ao sul (~220 m)
      -1600, 0, 2, // mais 0,016° (~1,8 km)
    ]);

    test('lê o formato compacto', () {
      expect(idx.length, 3);
    });

    test('busca só o que está perto', () {
      final near = idx.near(-28.0005, -49.0, 300);
      expect(near.map((p) => p.kind), containsAll([PoiKind.bump, PoiKind.policePost]));
      expect(near.length, 2);
      expect(idx.near(-28.0185, -49.0, 100).single.kind, PoiKind.policePost);
    });
  });

  group('chuva', () {
    test('classifica pelo código do tempo e pela quantidade', () {
      expect(rainLevel(3, 0), RainLevel.none); // nublado
      expect(rainLevel(51, 0.1), RainLevel.light); // garoa
      expect(rainLevel(63, 1.0), RainLevel.moderate);
      expect(rainLevel(65, 3.0), RainLevel.heavy);
      expect(rainLevel(95, 0), RainLevel.storm);
    });

    test('frase falada', () {
      expect(rainSpeech(RainLevel.heavy, 4000),
          'Chuva forte a aproximadamente 4 quilômetros à frente');
    });
  });

  test('chuva: fraca/moderada com 2 modelos; forte basta 1 (20/12)', () {
    // Só um modelo prevê chuva forte: agora avisa (pancada de verão).
    expect(rainConsensus(0, [3.0, 0.0, 0.0]), RainLevel.heavy);
    // Com a regra desligada no servidor, volta ao consenso.
    expect(rainConsensus(0, [3.0, 0.0, 0.0], strongOneModel: false), RainLevel.none);
    // Só um modelo com chuva moderada: não avisa.
    expect(rainConsensus(0, [0.6, 0.0, 0.0]), RainLevel.none);
    // Dois concordam (forte e moderada): forte (basta um).
    expect(rainConsensus(0, [3.0, 0.6, 0.0]), RainLevel.heavy);
    expect(rainConsensus(0, [3.0, 0.6, 0.0], strongOneModel: false), RainLevel.moderate);
    // Os três com chuva fraca.
    expect(rainConsensus(0, [0.2, 0.15, 0.3]), RainLevel.light);
    // Trovoada (código 95): tempestade.
    expect(rainConsensus(95, [0.0, 0.1, 0.0]), RainLevel.storm);
    // O código do tempo atual também conta (65 = chuva forte).
    expect(rainConsensus(65, [0.0, 0.0, 0.0]), RainLevel.heavy);
  });

  test('chuva: o que avisar (na região e mais forte à frente)', () {
    const n = RainLevel.none, l = RainLevel.light, h = RainLevel.heavy;
    expect(rainToAlert([n, n, n]), null);
    expect(rainToAlert([n, n, l, h]), (l, 2));
    // Já chovendo fraco aqui: avisa a forte à frente.
    expect(rainToAlert([l, l, h]), (h, 2));
    // Chovendo forte aqui e nada pior à frente: avisa a da região.
    expect(rainToAlert([h, l, n]), (h, 0));
  });

  test('chuva: regras do servidor com limites', () {
    final c = RainConfig.fromJson({'passo_km': 5, 'ate_km': 30, 'lado_km': 3});
    expect(c.distances, [0, 5000, 10000, 15000, 20000, 25000, 30000]);
    // Fora dos limites: padrão.
    final bad = RainConfig.fromJson({'passo_km': 0, 'intervalo_min': 'x', 'modelos': ['a;b']});
    expect(bad.stepKm, 5);
    expect(bad.everyMin, 5);
    expect(bad.models, rainModels);
    expect(RainConfig.fromJson(null).pauseMin, 20);
    // Nunca passa de 40 pontos numa consulta.
    final many = RainConfig.fromJson({'passo_km': 2, 'ate_km': 60, 'lado_km': 3});
    expect(many.distances.length * 3 <= RainConfig.maxPoints, true);
  });
}
