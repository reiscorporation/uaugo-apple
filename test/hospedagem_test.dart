// Hospedagens da comunidade + preços do Google, e restaurantes (30/11).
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

  test('mesmo hotel no mapa e no Google: nome sem "Hotel" e perto', () {
    final mapa = _l('Hotel Sao Paulo', -21.70697, -47.48578);
    expect(mesmoHotel(mapa, Hotel('São Paulo Hotel', -21.7071, -47.4859)), isTrue);
    // longe (2 km): outro hotel
    expect(mesmoHotel(mapa, Hotel('São Paulo Hotel', -21.725, -47.4859)), isFalse);
    // só a palavra genérica não basta
    expect(mesmoHotel(_l('Hotel', 0, 0), Hotel('Hotel', 0, 0)), isFalse);
    expect(mesmoHotel(mapa, Hotel('Luz da Serra', -21.7071, -47.4859)), isFalse);
  });

  test('junta: o do mapa ganha preço e o que só o Google tem entra', () {
    final mapa = [_l('Hotel Sao Paulo', -21.70697, -47.48578, d: 22000), _l('Pousada Caminho da Roça', -21.82, -47.27, tipo: 'guest_house', d: 13000)];
    final google = [
      Hotel('São Paulo Hotel', -21.7071, -47.4859, preco: 180, nota: 4.2, avaliacoes: 90)..distM = 22000,
      Hotel('Hotel Novo', -21.71, -47.48, preco: 150)..distM = 21000,
    ];
    final l = juntaHospedagens(mapa, google);
    expect(l.length, 3);
    expect(l[0].preco, 180);
    expect(l[0].nota, 4.2);
    expect(l[1].preco, isNull);
    expect(l[2].nome, 'Hotel Novo');
    expect(l[2].preco, 150);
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
