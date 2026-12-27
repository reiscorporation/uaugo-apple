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

  group('27/12: rodovia paralela ao destino, sem acesso', () {
    bool at(double offset, double kmh, {double straight = 30}) =>
        hasArrivedDestination(
            straight: straight, riderAlong: 1105, riderOffset: offset,
            stopAlong: 1100, lastTurnAlong: 1000, speedKmh: kmh);

    test('passando pela pista ao lado -> NÃO chegou', () {
      expect(at(30, 80), isFalse);
      expect(at(22, 80, straight: 22), isFalse);
      expect(at(15, 80, straight: 15), isFalse);
      expect(at(30, 25), isFalse);
    });

    test('na rua do destino -> chegou', () {
      expect(at(5, 30, straight: 8), isTrue);
      expect(at(15, 20, straight: 16), isTrue);
    });

    test('estacionou no local, ao lado da rua -> chegou', () {
      expect(at(24, 3, straight: 24), isTrue);
    });

    test('sem traçado, passando rápido -> NÃO chegou', () {
      expect(hasArrivedDestination(straight: 20, speedKmh: 80), isFalse);
      expect(hasArrivedDestination(straight: 20, speedKmh: 10), isTrue);
    });
  });

  group('Rua do endereço', () {
    test('27/12: rodovia não encaixa', () {
      expect(streetOf('Rodovia Sp 344 1 - Logo Após a Ponte Entrar À Esq'), isNull);
      expect(streetOf('SP-344, 1 - São João da Boa Vista'), isNull);
      expect(streetOf('Rod. Anhanguera, 300 - Ribeirão Preto'), isNull);
      expect(streetOf('Av. 13 de Maio, 100 - Centro'), 'Av. 13 de Maio');
    });

    test('27/12: número por extenso', () {
      expect(sameStreet('Av. 13 de Maio', 'Avenida Treze de Maio'), isTrue);
      expect(sameStreet('R. 7 de Setembro', 'Rua Sete de Setembro'), isTrue);
      expect(sameStreet('R. 25 de Março', 'Rua Vinte e Cinco de Março'), isTrue);
      expect(sameStreet('R. XV de Novembro', 'Rua Quinze de Novembro'), isTrue);
      expect(sameStreet('R. 1º de Maio', 'Rua Primeiro de Maio'), isTrue);
      expect(sameStreet('R. 20', 'Rua Vinte e Cinco'), isFalse);
      expect(sameStreet('R. 13 de Maio', 'Rua Quinze de Maio'), isFalse);
    });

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
