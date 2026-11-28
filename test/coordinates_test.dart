import 'package:comboio/logic/coordinates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void near(String s, double lat, double lng) {
    final c = parseCoordinates(s);
    expect(c, isNotNull, reason: s);
    expect(c!.lat, closeTo(lat, 1e-4), reason: s);
    expect(c.lng, closeTo(lng, 1e-4), reason: s);
  }

  test('formatos aceitos', () {
    near('-21.1775, -47.8103', -21.1775, -47.8103);
    near('-21.1775,-47.8103', -21.1775, -47.8103);
    near('-21.1775 -47.8103', -21.1775, -47.8103);
    near('(-21.1775, -47.8103)', -21.1775, -47.8103);
    near('-21,1775 -47,8103', -21.1775, -47.8103);
    near('-21,1775; -47,8103', -21.1775, -47.8103);
    near('21.1775 S 47.8103 W', -21.1775, -47.8103);
    near('21.1775S, 47.8103O', -21.1775, -47.8103);
    near('S 21.1775 W 47.8103', -21.1775, -47.8103);
    near('21°10\'39"S 47°48\'37"W', -21.1775, -47.81028);
    near('21º10’39”S 47º48’37”W', -21.1775, -47.81028);
    near('S 21° 10.65\' W 47° 48.618\'', -21.1775, -47.8103);
    near('W 47° 48.618\' S 21° 10.65\'', -21.1775, -47.8103);
    near('40.7128° N, 74.0060° W', 40.7128, -74.006);
  });

  test('não é coordenada', () {
    for (final s in [
      'Rua 12 e 13',
      'Av. 7 de Setembro, 15',
      'posto',
      '123',
      '0, 0',
      '95.0, 10.0',
      'Rodovia SP 330 km 5',
      'Rua São Paulo 150',
    ]) {
      expect(parseCoordinates(s), isNull, reason: s);
    }
  });
}
