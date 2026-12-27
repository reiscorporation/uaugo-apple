// ============================================================================
// mini_map_service.dart — Mapa do minimapa do 3D (o mesmo da tela grande)
//
// O que faz: Tira do arquivo do mapa do UauGo (o mesmo .pmtiles que o mapa
//   grande usa) os 9 quadrados em volta do piloto e entrega as ruas, a água e
//   os parques para a página do 3D. Sem internet, lê do estado baixado: não
//   precisa de nada a mais no pacote (27/12; antes eram arquivos de ruas à
//   parte, só de alguns estados). As ruas também viram pista no 3D.
//   Guarda no celular o que já baixou (vale 30 dias).
// Quem usa: MapScreen (_feedStreets3d) -> Sim3DController.streets.
// Onde mexer: o que entra em lib/logic/vector_tiles.dart; cores e larguras em
//   assets/sim3d/index.html (MINI_PAL), iguais às de uau_map_style.dart.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../logic/vector_tiles.dart';
import '../map/map_source.dart';
import '../map/offline_map.dart';

typedef _Tile = Map<String, dynamic>;

class MiniMapService {
  MiniMapService._();
  static final instance = MiniMapService._();

  static const _maxAge = Duration(days: 30);

  /// Falhou há pouco (servidor fora): espera antes de pedir de novo.
  static const _retryAfter = Duration(minutes: 1);

  final _mem = <String, _Tile>{};
  final _loading = <String, Future<_Tile?>>{};
  final _failedAt = <String, DateTime>{};
  final _files = <String, Future<PmTiles>>{};

  static String keyOf(double lat, double lng) {
    final (x, y) = tileAt(lat, lng);
    return '${x}_$y';
  }

  /// {"w": ruas, "a": fundo} dos 9 quadrados em volta; null = nada ainda.
  Future<String?> nearJson(double lat, double lng) async {
    final (x, y) = tileAt(lat, lng);
    final parts = (await Future.wait([
      for (var i = -1; i <= 1; i++)
        for (var j = -1; j <= 1; j++) _get(x + i, y + j),
    ])).whereType<_Tile>().toList();
    if (parts.isEmpty) return null;
    return jsonEncode({
      'w': [for (final p in parts) ...p['w'] as List],
      'a': [for (final p in parts) ...p['a'] as List],
    });
  }

  Future<_Tile?> _get(int x, int y) {
    final k = '${x}_$y';
    final m = _mem[k];
    if (m != null) return Future.value(m);
    final offline = OfflineMap.active.value;
    final f0 = _failedAt[k];
    if (offline == null && f0 != null && DateTime.now().difference(f0) < _retryAfter) {
      return Future.value();
    }
    return _loading[k] ??= () async {
      try {
        final t = await _load(k, x, y, offline);
        if (t == null) return null;
        _failedAt.remove(k);
        if (_mem.length >= 40) _mem.remove(_mem.keys.first);
        return _mem[k] = t;
      } catch (e) {
        debugPrint('Minimapa ($k): $e');
        _failedAt[k] = DateTime.now();
        return null;
      } finally {
        unawaited(_loading.remove(k));
      }
    }();
  }

  Future<_Tile?> _load(String k, int x, int y, OfflineMapFiles? offline) async {
    final file = File('${(await _dir()).path}/$k.json.gz');
    final has = await file.exists();
    if (has &&
        (offline != null ||
            DateTime.now().difference(await file.lastModified()) < _maxAge)) {
      try {
        return jsonDecode(utf8.decode(gzip.decode(await file.readAsBytes()))) as _Tile;
      } catch (_) {} // arquivo cortado: pega de novo
    }
    if (offline != null) {
      for (final u in offline.maps) {
        final path = Uri.parse(u.replaceFirst('pmtiles://', '')).toFilePath();
        final raw = await (await _open(path, (o, n) => _fromDisk(path, o, n)))
            .tile(miniZoom, x, y);
        if (raw != null) return compute(_decode, (raw, x, y));
      }
      return null;
    }
    final url = Uri.parse(MapSource.url);
    final raw = await (await _open('$url', (o, n) => _fromNet(url, o, n)))
        .tile(miniZoom, x, y);
    // Sem o quadrado no arquivo (mar): vazio, para não pedir de novo.
    final t = raw == null
        ? <String, dynamic>{'w': [], 'a': []}
        : await compute(_decode, (raw, x, y));
    await file.writeAsBytes(gzip.encode(utf8.encode(jsonEncode(t))));
    return t;
  }

  static _Tile _decode((Uint8List, int, int) a) => miniTile(a.$1, a.$2, a.$3);

  /// Índice do arquivo, lido uma vez só; se falhar, tenta de novo depois.
  Future<PmTiles> _open(String key, ReadRange read) async {
    try {
      return await (_files[key] ??= PmTiles.open(read));
    } catch (_) {
      unawaited(_files.remove(key)?.then((_) {}, onError: (_) {}));
      rethrow;
    }
  }

  /// Estado baixado de novo ou apagado: o índice guardado não vale mais.
  void packsChanged() => _files.removeWhere((k, _) => !k.startsWith('http'));

  static Future<Uint8List> _fromDisk(String path, int offset, int length) async {
    final f = await File(path).open();
    try {
      await f.setPosition(offset);
      return await f.read(length);
    } finally {
      await f.close();
    }
  }

  static Future<Uint8List> _fromNet(Uri url, int offset, int length) async {
    final r = await http.get(url, headers: {
      'Range': 'bytes=$offset-${offset + length - 1}',
    }).timeout(const Duration(seconds: 12));
    if (r.statusCode != 206) throw HttpException('resposta ${r.statusCode}');
    return r.bodyBytes;
  }

  Directory? _cache;
  Future<Directory> _dir() async {
    final c = _cache;
    if (c != null) return c;
    final base = (await getApplicationSupportDirectory()).path;
    final d = await Directory('$base/minimapa').create(recursive: true);
    // Ruas do minimapa antigo (até a 1.2.96): não servem mais.
    final old = Directory('$base/ruas');
    if (await old.exists()) unawaited(old.delete(recursive: true).then((_) {}, onError: (_) {}));
    return _cache = d;
  }
}
