import 'dart:io';

import 'package:comboio/widgets/car_badge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A imagem inteira, centrada: nada encostado nas laterais (o defeito de
/// 28/12 trocava as metades) e o meio preenchido.
void _whole(img.Image i, String why) {
  expect((i.width, i.height), (132, 132), reason: why);
  for (var y = 0; y < 132; y++) {
    expect(i.getPixel(0, y).a < 40 && i.getPixel(131, y).a < 40, isTrue,
        reason: '$why: encostado na lateral');
  }
  expect(i.getPixel(66, 90).a, greaterThan(200), reason: '$why: meio vazio');
}

void main() {
  test('veículos do app saem inteiros, sem placa de vídeo', () {
    for (final k in ['adventure', 'custom', 'car', 'pickup', 'motorhome', 'bus', 'truck']) {
      final png = cpuSpriteBadge((
        sprite: File('assets/vehicles/${k}_0.png').readAsBytesSync(),
        mask: File('assets/vehicles/${k}_0_m.png').readAsBytesSync(),
        color: 0xFFE07A10,
      ));
      final dir = Platform.environment['SALVAR'];
      if (dir != null) File('$dir/badge_$k.png').writeAsBytesSync(png);
      _whole(img.decodePng(png)!, k);
    }
  });

  test('foto do veículo sai no círculo', () {
    final photo = img.Image(width: 300, height: 200);
    img.fill(photo, color: img.ColorRgb8(200, 30, 30));
    final out = img.decodePng(cpuPhotoBadge(img.encodeJpg(photo)))!;
    expect(out.getPixel(66, 66).r, greaterThan(180));
    expect(out.getPixel(0, 0).a, 0);
  });
}
