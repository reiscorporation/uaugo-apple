import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comboio/widgets/vehicle_sprite.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pontos embaralhados e imagem vazia são recusados', () {
    final r = Random(1);
    final noise = Uint8List(100 * 100 * 4);
    for (var i = 3; i < noise.length; i += 4) {
      noise[i] = r.nextBool() ? 255 : 0;
    }
    expect(brokenBadge(noise, 100, 100), isTrue);
    expect(brokenBadge(Uint8List(100 * 100 * 4), 100, 100), isTrue);
  });

  testWidgets('todos os veículos do app passam na conferência', (t) async {
    await t.runAsync(() async {
      final files = Directory('assets/vehicles')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.png') && !f.path.endsWith('_m.png'));
      expect(files, isNotEmpty);
      for (final f in files) {
        final c = await ui.instantiateImageCodec(await f.readAsBytes());
        final img = (await c.getNextFrame()).image;
        final d = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        expect(brokenBadge(d!.buffer.asUint8List(), img.width, img.height),
            isFalse, reason: f.path);
      }
    });
  });
}
