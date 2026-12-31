import 'package:comboio/logic/spoken_place.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pedido do Gemini com nome e endereço (mais de 120 letras)', () {
    final l = spokenQueries('Catedral Metropolitana de Ribeirão Preto São Sebastião, '
        'Rua Florêncio de Abreu, S/N - Centro, Ribeirão Preto - SP, Brasil');
    expect(l.every((q) => q.length <= 120), isTrue);
    expect(l[1], 'Catedral Metropolitana de Ribeirão Preto São Sebastião, Ribeirão Preto - SP');
    expect(l.last, 'Catedral Metropolitana de Ribeirão Preto São Sebastião');
    expect(spokenQueries('Googleplex'), ['Googleplex']);
    expect(spokenQueries('a' * 300).single.length, 120);
    expect(spokenQueries('  '), isEmpty);
  });

  String pick(String q, List<(String, int?)> l) =>
      l[pickSpoken(q, [for (final (t, m) in l) (title: t, meters: m)])].$1;

  test('vale o nome dito, não o mais perto', () {
    const l = [
      ('Shopping Santa Úrsula', 332),
      ('Planeta Imaginário Ribeirão Shopping | Espaço Infantil', 3600),
      ('Centro Médico RibeirãoShopping', 3608),
      ('Ribeirão Shopping', 3663),
    ];
    expect(pick('RibeiraoShopping, Ribeirao Preto', l), 'Ribeirão Shopping');
    expect(pick('ribeirão shopping', l), 'Ribeirão Shopping');
  });

  test('nome exato em outra cidade não ganha do daqui', () {
    expect(
        pick('Hospital das Clínicas', const [
          ('Hospital das Clínicas - Unidade de Emergência', 628),
          ('Hospital das Clínicas', 289252),
        ]),
        'Hospital das Clínicas - Unidade de Emergência');
  });

  test('endereço e nome não achado: o mais perto', () {
    expect(
        pick('Avenida Independencia 1500', const [
          ('Avenida Independência, 1500', 1113),
          ('Avenida Independencia 1500', 1817524),
        ]),
        'Avenida Independência, 1500');
    expect(pick('mercadinho do zé', const [('Mercado Dia', 200), ('Zé Lanches', 900)]), 'Mercado Dia');
    expect(pick('posto', const [('Posto A', null), ('Posto', null)]), 'Posto A');
  });
}
