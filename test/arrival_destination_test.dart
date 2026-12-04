import 'package:comboio/logic/address_street.dart';
import 'package:comboio/logic/navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Chegada no destino final (número e rua)', () {
    test('caso Arkeus: 27 m antes de virar na rua do endereço -> NÃO chegou', () {
      // Última curva em 1000 m; destino 13 m depois dela (1013 m).
      expect(
          hasArrivedDestination(
              straight: 25, riderAlong: 986, riderOffset: 5, stopAlong: 1013,
              lastTurnAlong: 1000),
          isFalse);
    });

    test('já na rua do endereço, a 8 m da porta -> chegou', () {
      expect(
          hasArrivedDestination(
              straight: 8, riderAlong: 1005, riderOffset: 4, stopAlong: 1013,
              lastTurnAlong: 1000),
          isTrue);
    });

    test('na rua certa mas a 40 m -> ainda não', () {
      expect(
          hasArrivedDestination(
              straight: 40, riderAlong: 1060, riderOffset: 4, stopAlong: 1100,
              lastTurnAlong: 1000),
          isFalse);
    });

    test('passou um pouco da porta -> chegou', () {
      expect(
          hasArrivedDestination(
              straight: 35, riderAlong: 1130, riderOffset: 4, stopAlong: 1100,
              lastTurnAlong: 1000),
          isTrue);
    });

    test('fora da rota: só a 25 m', () {
      expect(hasArrivedDestination(straight: 40), isFalse);
      expect(hasArrivedDestination(straight: 20), isTrue);
    });
  });

  group('Rua do endereço', () {
    test('endereço do Google', () {
      expect(streetOf('R. São José, 2141 - Jardim Sumare, Ribeirão Preto - SP, 14025-180'),
          'R. São José');
      expect(streetOf('Av. Itatiaia, 300 - Ribeirão Preto - SP'), 'Av. Itatiaia');
      expect(streetOf('Ribeirão Preto - SP'), isNull);
    });

    test('mesma rua com abreviação e acento', () {
      expect(sameStreet('R. São José', 'Rua São José'), isTrue);
      expect(sameStreet('Av. Prof. João Fiusa', 'Avenida Professor João Fiusa'), isTrue);
      expect(sameStreet('R. São José', 'Avenida Itatiaia'), isFalse);
      expect(sameStreet('R. São José', 'Rua São José do Rio Pardo'), isFalse);
    });

    test('dica de rua pela posição', () {
      AddressHints.remember(-21.190818, -47.8157676, 'R. São José, 2141 - Jardim Sumare');
      expect(AddressHints.streetAt(-21.190818, -47.8157676), 'R. São José');
    });
  });
}
