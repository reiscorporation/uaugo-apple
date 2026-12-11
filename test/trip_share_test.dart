// Imagem e GIF da viagem sem foto do mapa (iPhone falhava e saía vazio).
//   flutter test test/trip_share_test.dart
import 'package:comboio/logic/geo.dart';
import 'package:comboio/models/trip_record.dart';
import 'package:comboio/widgets/trip_share.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image/image.dart' as im;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final t = TripRecord(
    id: 'x', expedition: false, title: 'Teste', startedAt: DateTime(2026, 12, 7, 20, 46),
    endedAt: DateTime(2026, 12, 7, 21, 52), distanceM: 5400, movingS: 540, maxKmh: 59,
    trackPolyline: encodePolyline(const [
      LatLng(-21.20, -47.80), LatLng(-21.19, -47.79), LatLng(-21.18, -47.79), LatLng(-21.17, -47.78),
    ]),
  );

  testWidgets('sem mapa: imagem tem o caminho desenhado no fundo próprio', (tester) async {
    final png = await tester.runAsync(() => buildTripImage(t, null));
    final img = im.decodePng(png!)!;
    expect(img.width, 1080);
    expect(img.height, 1350);
    // Algum pixel azul do caminho na área do mapa.
    var azul = 0;
    for (var y = 0; y < 1000; y += 4) {
      for (var x = 0; x < 1080; x += 4) {
        final p = img.getPixel(x, y);
        if (p.b > 180 && p.r < 60) azul++;
      }
    }
    expect(azul, greaterThan(50));
  });

  testWidgets('sem mapa: GIF é gerado', (tester) async {
    final gif = await tester.runAsync(() => buildRouteGif(t, null));
    expect(gif, isNotNull);
    expect(String.fromCharCodes(gif!.sublist(0, 3)), 'GIF');
  });
}
