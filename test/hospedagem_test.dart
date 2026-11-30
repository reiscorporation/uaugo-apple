// Hospedagens e restaurantes da comunidade (30/11; preços do Google tirados 01/12).
import 'package:comboio/logic/na_rota.dart';
import 'package:flutter_test/flutter_test.dart';

LugarPerto _l(String nome, double lat, double lng, {String tipo = 'hotel', double d = 0}) =>
    LugarPerto('n$nome', tipo, nome, lat, lng)..distM = d;

void main() {
  test('lê o item da API da comunidade', () {
    final l = LugarPerto.fromJson({
      'id': 'n1', 'lat': -21.7, 'lng': -47.2, 'categoria': 'restaurante', 'tipo': 'restaurant',
      'nome': ' Pizzaria Vó Ditta ', 'descricao': 'Cozinha: pizza', 'estrelas': '3',
    })!;
    expect(l.nome, 'Pizzaria Vó Ditta');
    expect(l.descricao, 'pizza');
    expect(l.hospedagem, isFalse);
    expect(l.estrelas, '★★★');
    expect(LugarPerto.fromJson({'lat': 1, 'lng': 2, 'nome': ''}), isNull);
    expect(LugarPerto.fromJson({'nome': 'X'}), isNull);
  });

  test('tipo de hospedagem vira nome e emoji', () {
    expect(_l('A', 0, 0, tipo: 'guest_house').tipoNome, 'Pousada');
    expect(_l('A', 0, 0, tipo: 'camp_site').emoji, '⛺');
    expect(_l('A', 0, 0, tipo: 'algo').tipoNome, 'Hospedagem');
  });

  test('ordena por distância ou pelo mais barato (sem preço por último)', () {
    final a = _l('A', 0, 0, d: 5000)..preco = 300;
    final b = _l('B', 0, 0, d: 1000);
    final c = _l('C', 0, 0, d: 9000)..preco = 120;
    expect(ordenaHospedagens([a, b, c], barato: false).map((x) => x.nome), ['B', 'A', 'C']);
    expect(ordenaHospedagens([a, b, c], barato: true).map((x) => x.nome), ['C', 'A', 'B']);
  });

  test('link do Airbnb com a cidade e a noite', () {
    final u = airbnbUri('Tambaú, SP', DateTime(2026, 12, 5));
    expect(u.host, 'www.airbnb.com.br');
    expect(u.path, contains('/homes'));
    expect(u.queryParameters['checkin'], '2026-12-05');
    expect(u.queryParameters['checkout'], '2026-12-06');
  });
}
