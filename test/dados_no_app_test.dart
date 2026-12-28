import 'dart:convert';
import 'dart:io';

import 'package:comboio/logic/radars.dart';
import 'package:comboio/logic/tolls.dart';
import 'package:comboio/services/keep_trying.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _ler(String f) =>
    jsonDecode(utf8.decode(gzip.decode(File('assets/data/$f').readAsBytesSync())))
        as Map<String, dynamic>;

/// 28/12 (Ricardo: "tem que funcionar sempre"): radares e pedágios vêm no app.
void main() {
  test('radares do app: Brasil inteiro e Anhanguera', () {
    final idx = RadarIndex.fromJson(_ler('radares.json.gz'));
    expect(idx.radarCount, greaterThan(15000));
    expect(idx.stretchCount, greaterThan(2000));
    expect(idx.radarsAround(-22.25, -47.39), isNotEmpty);
  });

  test('pedágios do app: Limeira na Anhanguera a R\$ 9,70', () {
    final t = TollTable.fromJson(_ler('pedagios.json.gz'));
    expect(t.plazas.length, greaterThan(400));
    final p = t.plazas.firstWhere(
        (p) => distanceMeters(p.pts.first.$1, p.pts.first.$2, -22.51008, -47.39767) < 50);
    expect(p.car, 9.7);
  });

  test('tenta de novo até conseguir, uma por nome', () async {
    var n = 0;
    Future<bool> t() async {
      n++;
      if (n == 1) throw StateError('sem internet');
      return n >= 3;
    }
    const ms = Duration(milliseconds: 5);
    final a = keepTrying('teste', t, first: ms, max: ms);
    await keepTrying('teste', t, first: ms, max: ms);
    await a;
    expect(n, 3);
  });
}
