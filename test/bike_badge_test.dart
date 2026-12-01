// O veículo mandado para o Android Auto (e para o GIF da viagem) não pode
// sair cortado embaixo (01/12: a moto descia meia caixa e perdia as rodas).
import 'dart:ui' as ui;

import 'package:comboio/models/bike.dart';
import 'package:comboio/widgets/bike_marker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('moto sem foto cabe inteira na imagem do carro', (t) async {
    await t.runAsync(() async {
      final png = await bikeBadgePng(const BikeProfile());
      final img = await (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
      final px = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final w = img.width, h = img.height;
      var top = h, bottom = -1;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (px.getUint8((y * w + x) * 4 + 3) >= 128) {
            if (y < top) top = y;
            if (y > bottom) bottom = y;
          }
        }
      }
      expect(bottom, greaterThan(top), reason: 'desenhou alguma coisa');
      // moto e anel inteiros (só o esfumado da sombra chega à borda); antes
      // da correção o desenho começava no meio (linha 66 de 132).
      expect(top, lessThan(h * 0.1));
      expect(bottom, lessThan(h - 1));
    });
  });
}
