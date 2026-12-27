import 'dart:convert';
import 'dart:io';

import 'package:comboio/logic/emergency_config.dart';
import 'package:comboio/logic/offline_coverage.dart';
import 'package:comboio/map/offline_map.dart';
import 'package:comboio/map/uau_map_style.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final states = CountryBorders.tryParse(
      jsonDecode(File('assets/data/estados.json').readAsStringSync()))!;
  const ribeirao = (-21.1775, -47.8103), campinas = (-22.9056, -47.0608);
  const uberaba = (-19.7472, -47.9381), igarapava = (-20.0383, -47.7472);
  OfflineCoverage com(Set<String> s) => OfflineCoverage(states, s);

  test('capitais e cidades de divisa caem no estado certo', () {
    const cidades = {
      'SP': [(-23.5505, -46.6333), (-20.0383, -47.7472), (-22.5764, -44.9631)],
      'MG': [(-19.9167, -43.9345), (-19.7472, -47.9381), (-21.7878, -46.5614)],
      'RJ': [(-22.9068, -43.1729), (-22.4689, -44.4469)],
      'DF': [(-15.7939, -47.8828)],
      'GO': [(-16.6869, -49.2648), (-16.2573, -47.9503)],
      'BA': [(-12.9777, -38.5016), (-9.4111, -40.4986)],
      'PE': [(-8.0476, -34.8770), (-9.3891, -40.5030)],
      'SE': [(-10.9472, -37.0731)],
      'AM': [(-3.1190, -60.0217)],
      'RS': [(-30.0346, -51.2177)],
      'SC': [(-27.5949, -48.5482)],
      'PR': [(-25.4284, -49.2733), (-25.5163, -54.5854)],
      'TO': [(-10.1840, -48.3336)],
      'RR': [(2.8235, -60.6758)],
    };
    cidades.forEach((uf, ps) {
      for (final (la, lo) in ps) {
        expect(states.countryAt(la, lo), uf, reason: '$uf $la,$lo');
      }
    });
    expect(states.countryAt(-34.6037, -58.3816), isNull);
  });

  test('os dois no estado baixado -> rota completa', () {
    final r = com({'SP'}).reach(ribeirao, campinas);
    expect(r.kind, OfflineReachKind.full);
    expect(r.target, campinas);
  });

  test('dois estados baixados -> atravessa a divisa', () {
    expect(com({'SP', 'MG'}).reach(ribeirao, uberaba).kind, OfflineReachKind.full);
  });

  test('destino em estado não baixado, rota nova -> diz qual falta', () {
    final r = com({'SP'}).reach(ribeirao, uberaba);
    expect(r.kind, OfflineReachKind.destinationOutside);
    expect(r.missing, 'MG');
    expect(r.canRoute, isFalse);
  });

  test('recálculo com rota traçada -> leva até antes da divisa', () {
    final r = com({'SP'}).reach(ribeirao, uberaba,
        route: [ribeirao, igarapava, uberaba]);
    expect(r.kind, OfflineReachKind.partial);
    expect(r.target, igarapava);
    expect(r.missing, 'MG');
  });

  test('não pula um estado que falta no meio do caminho', () {
    const resende = (-22.4689, -44.4469);
    final r = com({'SP'}).reach(ribeirao, resende,
        route: [ribeirao, campinas, uberaba, campinas, resende]);
    expect(r.target, campinas);
  });

  test('posição fora dos baixados ou nada baixado -> não calcula', () {
    expect(com({'SP'}).reach(uberaba, campinas).kind, OfflineReachKind.originOutside);
    expect(com({'SP'}).reach(uberaba, campinas).missing, 'MG');
    expect(com({}).reach(ribeirao, campinas).canRoute, isFalse);
  });

  test('mapa perto da divisa mostra os dois estados baixados', () {
    List<String> perto(Set<String> s, (double, double) p) =>
        OfflineMap.nearStates(com(s), s, p.$1, p.$2);
    expect(perto({'SP', 'MG'}, igarapava), ['SP', 'MG']);
    expect(perto({'SP', 'MG'}, campinas), ['SP']);
    expect(perto({'SP'}, uberaba), ['SP']);
  });

  test('estilo: camadas de cada estado, sem repetir nome', () {
    final on = jsonDecode(uauMapStyle(dark: false)) as Map;
    final off = jsonDecode(uauMapStyle(
        dark: false,
        offline: const OfflineMapFiles(
            ['pmtiles://file:///a', 'pmtiles://file:///b'], 'file:///l/{range}.pbf'))) as Map;
    expect((on['sources'] as Map).keys, ['omt']);
    expect((off['sources'] as Map).keys, ['omt', 'omt1']);
    expect(off['glyphs'], 'file:///l/{range}.pbf');
    final ids = [for (final l in off['layers'] as List) (l as Map)['id']];
    expect(ids.toSet().length, ids.length);
    expect(ids.length, (on['layers'] as List).length * 2 - 1);
  });
}
