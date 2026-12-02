import 'package:comboio/services/app_icon_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Páscoa', () {
    expect(easterSunday(2026), DateTime(2026, 4, 5));
    expect(easterSunday(2027), DateTime(2027, 3, 28));
    expect(easterSunday(2028), DateTime(2028, 4, 16));
  });
  test('ícone da época', () {
    expect(seasonalIcon(DateTime(2026, 12, 2)), AppIconChoice.natal);
    expect(seasonalIcon(DateTime(2026, 12, 27)), AppIconChoice.normal);
    expect(seasonalIcon(DateTime(2027, 3, 26)), AppIconChoice.sextaSanta);
    expect(seasonalIcon(DateTime(2027, 3, 21)), AppIconChoice.pascoa);
    expect(seasonalIcon(DateTime(2027, 3, 28)), AppIconChoice.pascoa);
    expect(seasonalIcon(DateTime(2027, 3, 30)), AppIconChoice.normal);
  });
}
