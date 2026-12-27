import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comboio/logic/offline_search.dart';
import 'package:comboio/services/offline_route_service.dart';
import 'package:comboio/services/offline_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

final _file = Uint8List.fromList(latin1.encode('''
#v1
M\tRibeirão Preto
M\tSão Carlos
M\tFranca
C\tRibeirão Preto\t0\t-2117750\t-4781030
C\tSão Carlos\t1\t-2200870\t-4789090
C\tFranca\t2\t-2053860\t-4740080
B\tRibeirânia\t0\t-2120000\t-4778000
P:posto\tShell Bonfim\t0\t-2118000\t-4782000
P:posto\tPosto Graal\t1\t-2199000\t-4788000
P:hospital\tHospital das Clínicas\t0\t-2116000\t-4785000
R\tRua São Carlos\t2\t-2054000\t-4740100
R\tRua Sete de Setembro\t0\t-2118100\t-4780500
R\tRua Sete de Setembro\t1\t-2201000\t-4789000
'''));

void main() {
  final ix = OfflineSearchIndex('SP', _file);
  List<String> names(String q, {bool near = false}) => [
        for (final h in ix.search(q, lat: -21.17, lng: -47.81, nearest: near))
          '${h.name}|${h.city}'
      ];

  test('cidade: sem acento, pela metade e com o acento certo no resultado', () {
    expect(names('ribeirao preto').first, 'Ribeirão Preto|Ribeirão Preto');
    expect(names('ribeirao pre').first, 'Ribeirão Preto|Ribeirão Preto');
    expect(names('SÃO CARLOS').first, 'São Carlos|São Carlos');
    final h = ix.search('sao carlos').first;
    expect((h.kind, h.lat, h.lng), ('C', -22.0087, -47.8909));
  });
  test('rua com a cidade e com número', () {
    expect(names('rua sete de setembro sao carlos'), ['Rua Sete de Setembro|São Carlos']);
    expect(names('Rua Sete de Setembro, 1520').first, 'Rua Sete de Setembro|Ribeirão Preto');
  });
  test('posto sem "posto" no nome; mais perto primeiro', () {
    expect(names('posto', near: true),
        ['Shell Bonfim|Ribeirão Preto', 'Posto Graal|São Carlos']);
    expect(names('gasolina', near: true).length, 2);
    expect(names('clinicas'), ['Hospital das Clínicas|Ribeirão Preto']);
  });
  test('nada parecido, texto vazio', () {
    expect(names('xyzw'), isEmpty);
    expect(names(' , '), isEmpty);
  });
  test('na tarefa à parte, com estado estragado no meio', () async {
    final d = await Directory.systemTemp.createTemp('busca');
    addTearDown(() => d.delete(recursive: true));
    final ok = File('${d.path}/a')..writeAsBytesSync(gzip.encode(_file));
    final ruim = File('${d.path}/b')..writeAsBytesSync([1, 2, 3]);
    final r = await OfflineSearchService.searchIn({'BA': ruim.path, 'SP': ok.path}, 'franca');
    expect(r.first.name, 'Franca');
    OfflineSearchService.close();
  });
  test('tabela de fusos do iPhone: grava os arquivos que o motor pede', () async {
    final d = await Directory.systemTemp.createTemp('fusos');
    addTearDown(() => d.delete(recursive: true));
    await OfflineRouteService.writeTimeZones(
        '${d.path}/tzdata', File('assets/data/fusos.json.gz').readAsBytesSync());
    for (final n in ['southamerica', 'northamerica', 'europe', 'africa', 'asia',
        'australasia', 'antarctica', 'backward', 'etcetera', 'leapseconds', 'version']) {
      expect(File('${d.path}/tzdata/$n').lengthSync(), greaterThan(0), reason: n);
    }
    expect(File('${d.path}/tzdata/southamerica').readAsStringSync(),
        contains('America/Sao_Paulo'));
  });
}
