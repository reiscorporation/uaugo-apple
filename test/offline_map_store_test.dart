import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comboio/services/offline_map_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// .tar mínimo com os [files].
Uint8List tar(Map<String, String> files) {
  final b = BytesBuilder();
  files.forEach((name, text) {
    final h = Uint8List(512), data = utf8.encode(text);
    h.setAll(0, ascii.encode(name));
    h.setAll(124, ascii.encode(data.length.toRadixString(8).padLeft(11, '0')));
    b
      ..add(h)
      ..add(data)
      ..add(Uint8List((512 - data.length % 512) % 512));
  });
  b.add(Uint8List(1024));
  return b.toBytes();
}

void main() {
  late Directory dir;
  late OfflineMapStore store;
  File pack(String n, Map<String, String> f) =>
      File('${dir.path}/$n.tar')..writeAsBytesSync(tar(f));
  bool has(String v, String t) => File('${store.tilesDir(v)}/$t').existsSync();
  const divisa = '1/042/123.gph.gz', sp = '2/000/111/222.gph.gz', mg = '2/000/333/444.gph.gz';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('offline');
    store = OfflineMapStore('${dir.path}/offline');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('apagar um estado mantém os quadros da divisa do outro', () async {
    await store.install('SP', 'a', pack('sp', {divisa: 'd', sp: 's'}));
    await store.install('MG', 'a', pack('mg', {divisa: 'd', mg: 'm'}));
    expect(store.routable, {'SP', 'MG'});
    await store.remove('SP');
    expect(has('a', divisa), isTrue);
    expect(has('a', sp), isFalse);
    expect(has('a', mg), isTrue);
    await store.remove('MG');
    expect(has('a', divisa), isFalse);
  });

  test('continua instalado ao reabrir o app', () async {
    await store.install('SP', 'a', pack('sp', {sp: 's'}));
    final again = await OfflineMapStore('${dir.path}/offline').load();
    expect(again.states['SP']!.tiles, [sp]);
  });

  test('versões diferentes não se misturam na rota', () async {
    await store.install('SP', '2026-12', pack('sp', {sp: 's'}));
    await store.install('MG', '2027-01', pack('mg', {mg: 'm'}));
    expect(store.routable, {'MG'});
    await store.install('SP', '2027-01', pack('sp2', {sp: 's2'}));
    expect(store.routable, {'SP', 'MG'});
    expect(has('2026-12', sp), isFalse);
  });

  test('pacote estragado ou com caminho estranho não instala', () async {
    await expectLater(store.install('SP', 'a', pack('x', {'../fora.gph.gz': 'x'})),
        throwsFormatException);
    await expectLater(store.install('SP', 'a', pack('v', {})), throwsFormatException);
    expect(store.states, isEmpty);
  });
}
