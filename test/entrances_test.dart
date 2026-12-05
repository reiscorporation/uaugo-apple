import 'package:comboio/logic/entrances.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final novo = Venue.fromJson({
    'n': 'Novo Shopping',
    'k': 'mall',
    'b': [-21.2098013, -47.7705088, -21.2027874, -47.760789],
    'e': [
      [-21.20905, -47.7693, 'main', ''],
      [-21.20871, -47.76942, 'parking', ''],
      [-21.20872, -47.76943, 'parking', 'duplicado'],
    ],
  })!;
  final loja = Venue.fromJson({
    'n': 'Supermercado X',
    'k': 'supermarket',
    'b': [-21.2060, -47.7660, -21.2055, -47.7655],
    'e': [
      [-21.2058, -47.7658, 'entrance', ''],
    ],
  })!;

  test('acha o shopping pelo ponto e pelo nome', () {
    expect(findVenue([loja, novo], -21.2058, -47.7657, 'Novo Shopping Ribeirão Preto')?.name,
        'Novo Shopping');
    // Sem nome parecido: o menor lugar que contém o ponto.
    expect(findVenue([loja, novo], -21.2058, -47.7657, 'Loja Y')?.name, 'Supermercado X');
    expect(findVenue([novo], -21.25, -47.80, 'Novo Shopping'), isNull);
  });

  test('opções: portaria primeiro, sem pontos repetidos', () {
    final o = entranceOptions(novo);
    expect(o.map((e) => e.kind).toList(), ['main', 'parking']);
  });

  test('arquivos de 0,1° do ponto (com vizinhos perto da borda)', () {
    expect(tileKeysFor(-21.2058, -47.7657), contains('-213_-478'));
  });
}
