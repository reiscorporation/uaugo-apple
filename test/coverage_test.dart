import 'package:comboio/logic/coverage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('área do motor: América do Sul sim, resto não', () {
    for (final (lat, lng) in [
      (-21.18, -47.81), // Ribeirão Preto
      (-34.60, -58.38), // Buenos Aires
      (-33.45, -70.67), // Santiago
      (4.71, -74.07), // Bogotá
      (10.49, -66.88), // Caracas
      (-54.80, -68.30), // Ushuaia
    ]) {
      expect(inRouteCoverage(lat, lng), isTrue, reason: '$lat,$lng');
    }
    for (final (lat, lng) in [
      (37.42, -122.08), // Mountain View
      (40.71, -74.01), // Nova York
      (8.98, -79.52), // Cidade do Panamá
      (19.43, -99.13), // Cidade do México
      (38.72, -9.14), // Lisboa
      (18.47, -69.90), // Santo Domingo
    ]) {
      expect(inRouteCoverage(lat, lng), isFalse, reason: '$lat,$lng');
    }
  });

  test('Brasil: capitais e divisas dentro, vizinhos fora', () {
    for (final (lat, lng) in [
      (-21.18, -47.81), (-23.55, -46.63), (-30.03, -51.23), (-3.12, -60.02),
      (-9.97, -67.81), (2.82, -60.67), (0.03, -51.07), (-3.73, -38.52),
      (-15.79, -47.88), (-25.52, -54.58), (-22.54, -55.72), (-19.01, -57.65),
      (-7.63, -72.67), (-4.25, -69.94), (-33.69, -53.46), (-8.05, -34.88),
      (-29.75, -57.08), (-10.78, -65.34),
    ]) {
      expect(inBrazil(lat, lng), isTrue, reason: '$lat,$lng');
    }
    for (final (lat, lng) in [
      (-34.60, -58.38), (-34.90, -56.16), (-25.26, -57.58), (-17.78, -63.18),
      (-12.05, -77.04), (4.71, -74.07), (10.49, -66.88), (6.80, -58.16),
      (5.85, -55.20), (4.94, -52.33), (-33.45, -70.67), (-27.37, -55.90),
    ]) {
      expect(inBrazil(lat, lng), isFalse, reason: '$lat,$lng');
    }
  });
}
