import 'package:comboio/logic/radars.dart' show RoadPart;
import 'package:comboio/logic/tolls.dart';
import 'package:comboio/models/bike.dart';
import 'package:flutter_test/flutter_test.dart';

String money(double v) => 'R\$ ${v.toStringAsFixed(2).replaceAll('.', ',')}';

void main() {
  // Rota reta para o norte, de -26,0 a -25,0 (~111 km).
  final line = [for (var i = 0; i <= 100; i++) (-26.0 + i * 0.01, -49.0)];

  const a = TollPlaza([(-25.8, -49.0)], 10, 0.5, 40); // federal, moto metade
  const b = TollPlaza([(-25.5, -49.0001)], 6, 0, 40); // federal, moto isenta
  const c = TollPlaza([(-25.2, -49.0)], null, null, 40); // estadual, sem preço
  const far = TollPlaza([(-25.5, -49.05)], 8, 0.5, 40); // estrada paralela (~5 km)

  test('acha só as praças por onde a rota passa, na ordem', () {
    final on = const TollTable([c, far, a, b], '12/2025').onRoute(line);
    expect(on, [a, b, c]);
  });

  // 28/12 (Ricardo): Anhanguera em Valinhos, uma praça para cada sentido, a
  // ~40 m da outra pista. Pistas reais, tiradas do motor de rotas.
  group('praça do outro lado da pista', () {
    const south = TollPlaza([(-23.02033, -47.01871)], 14.3, 0.5, 40);
    const north = TollPlaza([(-23.01292, -47.02308)], 14.3, 0.5, 40);
    const toSaoPaulo = [
      (-23.008524, -47.020865),
      (-23.008623, -47.021070),
      (-23.008868, -47.021507),
      (-23.009220, -47.022101),
      (-23.009315, -47.022305),
      (-23.009404, -47.022558),
      (-23.009436, -47.022714),
      (-23.009460, -47.022944),
      (-23.009447, -47.023202),
      (-23.009394, -47.023448),
      (-23.009401, -47.023698),
      (-23.009432, -47.023808),
      (-23.009459, -47.023871),
      (-23.009491, -47.023919),
      (-23.009536, -47.023959),
      (-23.009613, -47.023999),
      (-23.009691, -47.024013),
      (-23.009763, -47.024009),
      (-23.009887, -47.023961),
      (-23.010041, -47.023868),
      (-23.010148, -47.023857),
      (-23.010213, -47.023857),
      (-23.010246, -47.023863),
      (-23.010288, -47.023877),
      (-23.010315, -47.023895),
      (-23.010350, -47.023923),
      (-23.010510, -47.024118),
      (-23.010548, -47.024191),
      (-23.010750, -47.024560),
      (-23.010958, -47.024952),
      (-23.011162, -47.025343),
      (-23.011404, -47.025835),
      (-23.011466, -47.026030),
      (-23.011476, -47.026104),
      (-23.011476, -47.026160),
      (-23.011474, -47.026262),
      (-23.011466, -47.026323),
      (-23.011478, -47.026363),
      (-23.011512, -47.026408),
      (-23.011565, -47.026432),
      (-23.011656, -47.026435),
      (-23.011694, -47.026408),
      (-23.011739, -47.026374),
      (-23.011788, -47.026317),
      (-23.011925, -47.026190),
      (-23.012017, -47.026086),
      (-23.012103, -47.025978),
      (-23.012174, -47.025857),
      (-23.012256, -47.025643),
      (-23.012305, -47.025476),
      (-23.012343, -47.025253),
      (-23.012372, -47.024971),
      (-23.012428, -47.024620),
      (-23.012455, -47.024377),
      (-23.012478, -47.024190),
      (-23.012495, -47.024115),
      (-23.012517, -47.024046),
      (-23.012551, -47.023971),
      (-23.012586, -47.023898),
      (-23.012638, -47.023818),
      (-23.012685, -47.023758),
      (-23.012724, -47.023713),
      (-23.012808, -47.023633),
      (-23.013050, -47.023410),
      (-23.013344, -47.023244),
      (-23.013618, -47.023056),
      (-23.013876, -47.022859),
      (-23.014218, -47.022606),
      (-23.014619, -47.022313),
      (-23.014908, -47.022111),
      (-23.016409, -47.021114),
      (-23.018290, -47.019914),
      (-23.018949, -47.019525),
      (-23.019681, -47.019093),
      (-23.020243, -47.018763),
      (-23.020334, -47.018708),
      (-23.020428, -47.018646),
      (-23.020794, -47.018397),
      (-23.020995, -47.018272),
      (-23.021644, -47.017818),
      (-23.022235, -47.017417),
      (-23.023004, -47.016895),
      (-23.023591, -47.016512),
      (-23.024133, -47.016158),
    ];
    const toCampinas = [
      (-23.024987, -47.015475),
      (-23.020285, -47.018396),
      (-23.019147, -47.019132),
      (-23.017883, -47.019923),
      (-23.015902, -47.021163),
      (-23.015087, -47.021694),
      (-23.014256, -47.022225),
      (-23.013599, -47.022644),
      (-23.012993, -47.023031),
      (-23.012980, -47.023039),
      (-23.012917, -47.023080),
      (-23.012863, -47.023113),
      (-23.012679, -47.023231),
      (-23.012494, -47.023095),
      (-23.012416, -47.023031),
      (-23.012350, -47.022992),
      (-23.012289, -47.022974),
      (-23.012255, -47.022969),
      (-23.011898, -47.022980),
      (-23.011717, -47.022953),
      (-23.011410, -47.022882),
      (-23.010668, -47.022719),
      (-23.010596, -47.022704),
      (-23.010522, -47.022769),
      (-23.010455, -47.022860),
      (-23.010380, -47.022983),
      (-23.010348, -47.022934),
      (-23.010320, -47.022895),
      (-23.010225, -47.022792),
      (-23.010182, -47.022752),
      (-23.009753, -47.022552),
      (-23.009673, -47.022495),
      (-23.009532, -47.022380),
      (-23.009448, -47.022282),
      (-23.009380, -47.022190),
      (-23.009269, -47.022020),
      (-23.009019, -47.021556),
      (-23.008843, -47.021188),
      (-23.008794, -47.021086),
      (-23.008729, -47.020969),
      (-23.008459, -47.020357),
      (-23.008364, -47.020140),
      (-23.008272, -47.019844),
      (-23.008228, -47.019700),
      (-23.008141, -47.019744),
      (-23.008117, -47.019772),
      (-23.008100, -47.019807),
      (-23.008066, -47.019911),
      (-23.008161, -47.020165),
      (-23.008292, -47.020443),
      (-23.008488, -47.020801),
      (-23.008524, -47.020865),
      (-23.008623, -47.021070),
      (-23.008868, -47.021507),
      (-23.008671, -47.021605),
      (-23.009124, -47.022497),
      (-23.009235, -47.022736),
      (-23.009265, -47.022808),
      (-23.009282, -47.022893),
      (-23.009287, -47.022988),
      (-23.009201, -47.023428),
      (-23.009104, -47.023772),
      (-23.008736, -47.023728),
      (-23.008526, -47.023709),
      (-23.008516, -47.023708),
    ];

    test('a rota só conta a praça da própria pista', () {
      const table = TollTable([north, south], '');
      expect(table.onRoute(toSaoPaulo), [south]);
      expect(table.onRoute(toCampinas), [north]);
    });

    test('velocímetro: só ignora a praça com certeza do sentido oposto', () {
      const road = RoadPart(toCampinas, oneway: true);
      const both = RoadPart(toCampinas);
      expect(tollOppositeSide([road], -23.01292, -47.02308, 150), isTrue);
      expect(tollOppositeSide([road], -23.01292, -47.02308, 330), isFalse);
      expect(tollOppositeSide([both], -23.01292, -47.02308, 150), isFalse);
      expect(tollOppositeSide(const [], -23.01292, -47.02308, 150), isFalse);
    });
  });

  test('carro: soma completa quando todas têm preço', () {
    final e = estimateTolls([a, b], const BikeProfile(style: BikeStyle.car));
    expect(e.complete, isTrue);
    expect(e.total, 16);
    expect(describeTolls(e, const BikeProfile(style: BikeStyle.car), money).single,
        contains('R\$ 16,00 em 2 praças'));
  });

  test('moto: metade onde paga, zero onde é isenta', () {
    const moto = BikeProfile(style: BikeStyle.naked);
    final e = estimateTolls([a, b], moto);
    expect(e.total, 5);
    expect(e.free, 1);
    expect(describeTolls(e, moto, money).single, contains('1 isenta para moto'));
  });

  test('caminhão de 6 eixos paga 6 vezes o carro; reboque de 1 eixo, 1,5', () {
    expect(estimateTolls([a], const BikeProfile(style: BikeStyle.truck, axles: 6)).total, 60);
    expect(estimateTolls([a], const BikeProfile(style: BikeStyle.car, trailerAxles: 1)).total, 15);
    expect(estimateTolls([a], const BikeProfile(style: BikeStyle.bitrain)).total, 70);
  });

  test('praça sem preço: avisa que o órgão não forneceu e se o veículo paga', () {
    const truck = BikeProfile(style: BikeStyle.truck, axles: 3);
    final e = estimateTolls([a, c], truck);
    expect(e.complete, isFalse);
    final lines = describeTolls(e, truck, money);
    expect(lines[0], contains('não foram fornecidos pelos órgãos'));
    expect(lines[0], contains('R\$ 30,00'));
    expect(lines[1], 'Seu caminhão paga pedágio nessas praças (3× o valor do carro).');
  });

  test('moto em praça sem preço: normalmente paga metade', () {
    const moto = BikeProfile(style: BikeStyle.trail);
    final lines = describeTolls(estimateTolls([c], moto), moto, money);
    expect(lines[1], contains('metade'));
  });

  test('moto só em praças isentas: não paga', () {
    const moto = BikeProfile(style: BikeStyle.custom);
    expect(describeTolls(estimateTolls([b], moto), moto, money).single,
        contains('moto não paga'));
  });

  test('moto onde a concessionária não informa a regra: metade do carro, avisando', () {
    const moto = BikeProfile(style: BikeStyle.touring);
    const d = TollPlaza([(-25.3, -49.0)], 5.7, null, 40);
    final e = estimateTolls([d, a], moto);
    expect(e.complete, isTrue);
    expect(e.total, 7.9); // 2,9 + 5
    final lines = describeTolls(e, moto, money);
    expect(lines[1], contains('não informa a regra da moto'));
  });

  test('linha da tabela do servidor', () {
    final p = TollPlaza.fromRow([-25.1, -49.1, 5.7, 0.5, 40, -25.101, -49.101])!;
    expect(p.pts.length, 2);
    expect(p.car, 5.7);
  });

  test('aviso falado da praça: valor para o veículo; moto sem informação = "não informado"', () {
    const moto = BikeProfile(style: BikeStyle.naked);
    const car = BikeProfile(style: BikeStyle.car);
    expect(tollPlazaNote(a, moto, money), 'Moto paga R\$ 5,00'); // carro 10, moto 0,5
    expect(tollPlazaNote(b, moto, money), 'Moto isenta');
    expect(tollPlazaNote(c, moto, money), 'Valor para moto não informado');
    expect(tollPlazaNote(null, moto, money, osmMotoFree: true), 'Moto isenta');
    expect(tollPlazaNote(a, car, money), 'Seu carro paga R\$ 10,00');
    expect(tollPlazaNote(c, car, money), '');
    final t = const TollTable([a, b, c], '12/2025');
    expect(nearestPlaza(t, -25.8001, -49.0), a);
    expect(nearestPlaza(t, -10, -40), isNull);
  });
}
