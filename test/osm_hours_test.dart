import 'package:comboio/logic/osm_hours.dart';
import 'package:comboio/services/osm_hours_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sab15 = DateTime(2026, 11, 28, 15, 0); // sábado 15h
  test('seg-sex fechado no sábado, abre segunda', () {
    final s = osmOpenStatus('Mo-Fr 08:00-18:00', now: sab15);
    expect(s.open, false);
    expect(s.next, DateTime(2026, 11, 30, 8, 0));
  });
  test('sábado de manhã: fechou ao meio-dia', () {
    final s = osmOpenStatus('Mo-Fr 08:00-18:00; Sa 08:00-12:00', now: sab15);
    expect(s.open, false);
  });
  test('aberto com almoço', () {
    final s = osmOpenStatus('Mo-Sa 08:00-12:00,14:00-19:00; Su off', now: sab15);
    expect(s.open, true);
    expect(s.next, DateTime(2026, 11, 28, 19, 0));
  });
  test('passa da meia-noite', () {
    final s = osmOpenStatus('Tu-Su 18:00-02:00', now: DateTime(2026, 11, 29, 1, 0));
    expect(s.open, true);
    expect(s.next, DateTime(2026, 11, 29, 2, 0));
  });
  test('24/7 e só horário', () {
    expect(osmOpenStatus('24/7', now: sab15).open, true);
    expect(osmOpenStatus('24/7', now: sab15).next, null);
    expect(osmOpenStatus('10:00-22:00', now: sab15).open, true);
  });
  test('com feriado e o que não entende', () {
    expect(osmOpenStatus('Mo-Fr 08:00-18:00; PH off', now: sab15).open, false);
    expect(osmOpenStatus('Jan-Mar Mo-Fr 08:00-12:00', now: sab15).known, false);
    expect(osmOpenStatus('sunrise-sunset', now: sab15).known, false);
  });
  test('mesmo nome em outra ordem', () {
    expect(sameName(placeWords('Supermercados Martins'), placeWords('Martins Supermercados - Loja 3')), true);
    expect(sameName(placeWords('Drogal'), placeWords('Drogal Farmácia')), true);
    expect(sameName(placeWords('Bar'), placeWords('Bar do Zé')), false);
    expect(sameName(placeWords('Pizzaria Casa Nova'), placeWords('Pizzaria Bella')), false);
  });
  test('nome normalizado', () {
    expect(normalizePlaceName("Pizzaria São João!"), 'pizzaria sao joao');
    expect(normalizePlaceName("McDonald's"), 'mcdonald s');
  });
}
