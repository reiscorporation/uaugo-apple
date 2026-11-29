import 'package:comboio/logic/open_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 28, 15, 0); // sábado
  test('aberto com hora para fechar hoje', () {
    expect(openLabel(OpenStatus(true, DateTime(2026, 11, 28, 22, 0)), now: now),
        'Aberto agora · fecha às 22:00');
  });
  test('fechado, abre amanhã', () {
    expect(openLabel(OpenStatus(false, DateTime(2026, 11, 29, 8, 30)), now: now),
        'Fechado · abre amanhã às 08:30');
  });
  test('fechado, abre segunda', () {
    expect(openLabel(OpenStatus(false, DateTime(2026, 11, 30, 9, 0)), now: now),
        'Fechado · abre segunda às 09:00');
  });
  test('24 horas e sem informação', () {
    expect(openLabel(const OpenStatus(true), now: now), 'Aberto 24 horas');
    expect(openLabel(OpenStatus.unknown, now: now), '');
  });
  test('falado', () {
    expect(openSpoken(OpenStatus(false, DateTime(2026, 11, 28, 18, 0)), now: now),
        'fechado agora, abre às 18:00');
    expect(OpenStatus.fromJson({'open': true, 'next': '2026-11-28T22:00:00Z'}).open, true);
  });
}
