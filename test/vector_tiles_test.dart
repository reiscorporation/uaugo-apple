import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comboio/logic/vector_tiles.dart';
import 'package:flutter_test/flutter_test.dart';

/// Arquivo real do mapa (não vai no git): UAUGO_PMTILES=caminho.
final _path = Platform.environment['UAUGO_PMTILES'];

void main() {
  test('número do quadrado segue a curva do formato .pmtiles', () {
    // Valores da especificação (PMTiles v3).
    expect(pmTileId(0, 0, 0), 0);
    expect([pmTileId(1, 0, 0), pmTileId(1, 0, 1), pmTileId(1, 1, 1), pmTileId(1, 1, 0)],
        [1, 2, 3, 4]);
    expect(pmTileId(2, 0, 0), 5);
    expect(pmTileId(12, 3423, 1763), 19078479);
    // Cada quadrado tem um número só.
    final ids = {for (var x = 0; x < 32; x++) for (var y = 0; y < 32; y++) pmTileId(5, x, y)};
    expect(ids.length, 1024);
  });

  test('minimapa usa as mesmas cores do mapa grande', () {
    final page = File('assets/sim3d/index.html').readAsStringSync();
    final style = File('lib/map/uau_map_style.dart').readAsStringSync();
    final pal = page.substring(page.indexOf('const MINI_PAL'), page.indexOf('const MINI_EDGE_W'));
    final cores = RegExp('#[0-9A-F]{6}').allMatches(pal).map((m) => m[0]!).toSet();
    expect(cores.length, greaterThan(12));
    for (final c in cores) {
      expect(style, contains(c));
    }
  });

  test('tira as ruas do arquivo real', () async {
    final f = File(_path!).openSync();
    Future<Uint8List> read(int o, int n) async {
      f.setPositionSync(o);
      return f.readSync(n);
    }

    final pm = await PmTiles.open(read);
    const lat = -10.9472, lng = -37.0731; // Aracaju
    final (x, y) = tileAt(lat, lng);
    final w = <Object>[], a = <Object>[];
    final sw = Stopwatch()..start();
    for (var i = -1; i <= 1; i++) {
      for (var j = -1; j <= 1; j++) {
        final raw = await pm.tile(miniZoom, x + i, y + j);
        final t = miniTile(raw!, x + i, y + j);
        w.addAll(t['w']!);
        a.addAll(t['a']!);
      }
    }
    final js = jsonEncode({'w': w, 'a': a});
    // ignore: avoid_print
    print('ruas ${w.length}, fundo ${a.length}, ${js.length ~/ 1024} KB, ${sw.elapsedMilliseconds} ms');
    expect(w.length, greaterThan(500));
    for (final r in w.cast<List>()) {
      expect((r[1] as int) / 1e5, closeTo(lat, 0.05));
      expect((r[2] as int) / 1e5, closeTo(lng, 0.05));
    }
    expect(await pm.tile(miniZoom, 0, 0), isNull);
    final out = Platform.environment['UAUGO_MINI_OUT'];
    if (out != null) File(out).writeAsStringSync(js);
    f.closeSync();
  }, skip: _path == null ? 'sem arquivo do mapa' : false);
}
