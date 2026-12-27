import 'dart:convert';
import 'dart:io';

import 'package:comboio/l10n/i18n.dart';
import 'package:comboio/logic/emergency_config.dart';
import 'package:comboio/services/emergency_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Object? _json(String n) => jsonDecode(File('assets/data/$n').readAsStringSync());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final cfg = EmergencyConfig.tryParse(_json('emergencia.json'))!;
  final borders = CountryBorders.tryParse(_json('fronteiras.json'))!;

  test('todo país com fronteira tem números, e vice-versa', () {
    expect((_json('fronteiras.json') as Map).keys.toSet(), cfg.countries.keys.toSet());
    for (final c in cfg.countries.values) {
      expect(c.ddi, isNotEmpty);
      for (final n in c.numbers) {
        for (final l in ['pt', 'en', 'es']) {
          expect(n.labels[l], isNotEmpty);
        }
      }
    }
  });

  test('país certo nas capitais e nas cidades de fronteira', () {
    const places = [
      ('BR', -21.1775, -47.8103), ('BR', -25.5163, -54.5854), // Foz do Iguaçu
      ('AR', -25.5991, -54.5735), // Puerto Iguazú
      ('PY', -25.5097, -54.6111), // Ciudad del Este
      ('BR', -30.8908, -55.5328), ('UY', -30.9053, -55.5508), // Livramento / Rivera
      ('AR', -34.6037, -58.3816), ('UY', -34.9011, -56.1645),
      ('BO', -16.4897, -68.1193), ('CL', -33.4489, -70.6693),
      ('PE', -12.0464, -77.0428), ('EC', -0.1807, -78.4678),
      ('CO', 4.711, -74.0721), ('VE', 10.4806, -66.9036),
      ('GY', 6.8013, -58.1551), ('SR', 5.852, -55.2038), ('GF', 4.9224, -52.3135),
      ('AR', -54.8019, -68.3030), // Ushuaia
    ];
    for (final (c, lat, lng) in places) {
      expect(borders.countryAt(lat, lng), c, reason: '$lat,$lng');
    }
    expect(borders.countryAt(38.7223, -9.1393), null); // Lisboa
  });

  test('números seguem o país; fora dos conhecidos, o padrão', () {
    final s = EmergencyService.instance..use(cfg, borders);
    I18n.lang.value = 'pt';
    s.update(-21.1775, -47.8103);
    expect(s.numbers.map((n) => n.$1), ['192', '193', '191', '190']);
    s.update(-34.6037, -58.3816);
    expect(s.numbers.map((n) => n.$1), ['911', '107', '100']);
    I18n.lang.value = 'es';
    expect(s.numbers.last.$2, 'Bomberos');
    I18n.lang.value = 'pt';
    s.update(38.7223, -9.1393);
    expect(s.numbers.map((n) => n.$1), ['112']);
  });

  test('país novo no servidor vale sem mudar o app', () {
    final c = EmergencyConfig.tryParse({
      'padrao': {'numeros': [{'n': '112', 'pt': 'E'}]},
      'paises': {'MX': {'ddi': '52', 'digitos': 10, 'numeros': [{'n': '911', 'pt': 'E'}, {'n': 'xx'}]}},
    })!;
    final b = CountryBorders.tryParse({'MX': [[-100, 19, -98, 19, -98, 20, -100, 20]]})!;
    expect(c.numbersFor(b.countryAt(19.4, -99.1)).single.number, '911');
    expect(EmergencyConfig.tryParse({'paises': {}}), null);
    expect(EmergencyConfig.tryParse('lixo'), null);
  });

  test('contato: DDI do país dele, sem repetir', () {
    expect(cfg.international('(16) 99999-9999', 'BR'), '5516999999999');
    expect(cfg.international('5516999999999', 'BR'), '5516999999999');
    expect(cfg.international('55999999999', 'BR'), '5555999999999'); // DDD 55
    expect(cfg.international('099 123 456', 'UY'), '59899123456');
    expect(cfg.international('+54 9 11 1234-5678', 'BR'), '5491112345678');
    // Contato antigo (sem país) continua brasileiro, mesmo viajando.
    final s = EmergencyService.instance..use(cfg, borders);
    s.update(-34.6037, -58.3816);
    expect(s.international('16999999999', null), '5516999999999');
    expect(s.validPhone('999999999', 'BR'), false);
    expect(s.validPhone('99123456', 'UY'), true);
  });
}
