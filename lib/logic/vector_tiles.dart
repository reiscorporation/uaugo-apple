// ============================================================================
// vector_tiles.dart — Lê o arquivo do mapa do UauGo (.pmtiles) sem o MapLibre
//
// O que faz: Acha um quadrado dentro do .pmtiles (v3) e tira dele as ruas, a
//   água e os parques, para o minimapa do 3D ser o MESMO mapa da tela grande,
//   só pequeno (27/12). Só lógica: quem busca os bytes é o MiniMapService.
// Quem usa: mini_map_service.dart. Testes: test/vector_tiles_test.dart.
// Onde mexer: o que entra no minimapa em [miniTile] (as mesmas camadas de
//   uau_map_style.dart).
// ============================================================================

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Zoom dos quadrados com todas as ruas (o maior do arquivo).
const miniZoom = 14;

(int, int) tileAt(double lat, double lng, [int z = miniZoom]) {
  final n = 1 << z, s = sin(lat * pi / 180);
  final y = (0.5 - log((1 + s) / (1 - s)) / (4 * pi)) * n;
  return (((lng + 180) / 360 * n).floor(), y.floor());
}

/// Número do quadrado no arquivo (curva de Hilbert, como manda o formato).
int pmTileId(int z, int x, int y) {
  var id = ((1 << (2 * z)) - 1) ~/ 3;
  for (var s = (1 << z) >> 1; s > 0; s >>= 1) {
    final rx = (x & s) > 0 ? 1 : 0, ry = (y & s) > 0 ? 1 : 0;
    id += s * s * ((3 * rx) ^ ry);
    if (ry == 0) {
      if (rx == 1) {
        x = s - 1 - (x & (s - 1));
        y = s - 1 - (y & (s - 1));
      }
      final t = x;
      x = y;
      y = t;
    }
    x &= s - 1;
    y &= s - 1;
  }
  return id;
}

/// Lê um pedaço do arquivo: do celular ou da internet (Range).
typedef ReadRange = Future<Uint8List> Function(int offset, int length);

class PmTiles {
  PmTiles._(this._read, this._root, this._leafAt, this._dataAt);
  final ReadRange _read;
  final PmDirectory _root;
  final int _leafAt, _dataAt;
  final _leaves = <int, PmDirectory>{};

  static Future<PmTiles> open(ReadRange read) async {
    // O formato garante o cabeçalho e o índice principal nos primeiros 16 KB.
    final b = await read(0, 16384);
    if (b.length < 127 || ascii.decode(b.sublist(0, 7), allowInvalid: true) != 'PMTiles' || b[7] != 3) {
      throw const FormatException('não é .pmtiles v3');
    }
    final d = ByteData.sublistView(b);
    int u(int i) => d.getUint64(8 + i * 8, Endian.little);
    return PmTiles._(read, PmDirectory.parse(b.sublist(u(0), u(0) + u(1))), u(4), u(6));
  }

  /// Quadrado já descompactado; null = não existe no arquivo.
  Future<Uint8List?> tile(int z, int x, int y) async {
    final id = pmTileId(z, x, y);
    var dir = _root;
    for (var depth = 0; depth < 4; depth++) {
      final e = dir.find(id);
      if (e == null) return null;
      if (!e.leaf) return _unzip(await _read(_dataAt + e.offset, e.length));
      if (_leaves.length > 12) _leaves.remove(_leaves.keys.first);
      dir = _leaves[e.offset] ??=
          PmDirectory.parse(await _read(_leafAt + e.offset, e.length));
    }
    return null;
  }
}

Uint8List _unzip(Uint8List b) => b.length > 2 && b[0] == 0x1f && b[1] == 0x8b
    ? Uint8List.fromList(gzip.decode(b))
    : b;

class PmDirectory {
  PmDirectory._(this._ids, this._runs, this._lens, this._offs);
  final List<int> _ids, _runs, _lens, _offs;

  factory PmDirectory.parse(Uint8List raw) {
    final r = _Pbf(_unzip(raw));
    final n = r.varint();
    var id = 0;
    final ids = [for (var i = 0; i < n; i++) id += r.varint()];
    final runs = [for (var i = 0; i < n; i++) r.varint()];
    final lens = [for (var i = 0; i < n; i++) r.varint()];
    final offs = List<int>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final v = r.varint();
      offs[i] = v == 0 && i > 0 ? offs[i - 1] + lens[i - 1] : v - 1;
    }
    return PmDirectory._(ids, runs, lens, offs);
  }

  ({int offset, int length, bool leaf})? find(int id) {
    var a = 0, b = _ids.length - 1;
    while (a <= b) {
      final m = (a + b) >> 1;
      _ids[m] <= id ? a = m + 1 : b = m - 1;
    }
    if (b < 0) return null;
    final leaf = _runs[b] == 0;
    if (!leaf && id - _ids[b] >= _runs[b]) return null;
    return (offset: _offs[b], length: _lens[b], leaf: leaf);
  }
}

class _Pbf {
  _Pbf(this.b, [this.p = 0, int? end]) : end = end ?? b.length;
  final Uint8List b;
  int p;
  final int end;

  bool get more => p < end;

  int varint() {
    var v = 0, s = 0;
    while (true) {
      final c = b[p++];
      v |= (c & 0x7f) << s;
      if (c < 0x80) return v;
      s += 7;
    }
  }

  _Pbf sub() {
    final n = varint();
    p += n;
    return _Pbf(b, p - n, p);
  }

  String text() {
    final s = sub();
    return utf8.decode(Uint8List.sublistView(b, s.p, s.end), allowMalformed: true);
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        p += 8;
      case 2:
        sub();
      case 5:
        p += 4;
      default:
        throw FormatException('campo $wire');
    }
  }
}

/// Áreas e linhas de fundo do minimapa.
const miniPark = 1, miniWater = 2, miniRiver = 3, miniRail = 4;

/// O que o minimapa desenha de um quadrado:
///   'w' ruas: [tipo, lat0, lng0, dlat, dlng, ...] em 1e-5 grau. tipo = grupo
///       da cor no mapa grande x 10 (1 rodovia, 2 primária e expressa, 3
///       secundária/terciária, 4 local) + classe na pista 3D (1 a 5; 6 =
///       serviço, só no minimapa);
///   'a' fundo: [parque/água/rio/trilho, [lat0, lng0, dlat, ...], ...].
Map<String, List<Object>> miniTile(Uint8List data, int x, int y, [int z = miniZoom]) {
  final ways = <Object>[], areas = <Object>[];
  final n = 1 << z;
  for (final r = _Pbf(data); r.more;) {
    final tag = r.varint();
    if (tag >> 3 != 3) {
      r.skip(tag & 7);
      continue;
    }
    final layer = r.sub();
    var name = '', extent = 4096;
    final feats = <_Pbf>[], keys = <String>[], vals = <_Pbf>[];
    while (layer.more) {
      final t = layer.varint();
      switch (t >> 3) {
        case 1:
          name = layer.text();
        case 2:
          feats.add(layer.sub());
        case 3:
          keys.add(layer.text());
        case 4:
          vals.add(layer.sub());
        case 5:
          extent = layer.varint();
        default:
          layer.skip(t & 7);
      }
    }
    final area = switch (name) {
      'park' => miniPark,
      'water' => miniWater,
      'waterway' => miniRiver,
      _ => 0,
    };
    if (area == 0 && name != 'transportation') continue;

    Object value(int i) {
      final v = _Pbf(vals[i].b, vals[i].p, vals[i].end);
      final t = v.varint();
      if (t >> 3 == 1) return v.text();
      return t & 7 == 0 ? v.varint() : 0;
    }

    List<int> encode(List<int> pts) {
      final out = <int>[];
      var la = 0, lo = 0;
      for (var i = 0; i < pts.length; i += 2) {
        final m = pi * (1 - 2 * (y + pts[i + 1] / extent) / n);
        final a = (atan((exp(m) - exp(-m)) / 2) * 180 / pi * 1e5).round();
        final o = (((x + pts[i] / extent) / n * 360 - 180) * 1e5).round();
        if (i > 0 && a == la && o == lo) continue;
        out..add(a - la)..add(o - lo);
        la = a;
        lo = o;
      }
      return out;
    }

    for (final f in feats) {
      final props = <String, Object>{};
      var type = 0;
      final lines = <List<int>>[];
      while (f.more) {
        final t = f.varint();
        switch (t >> 3) {
          case 2:
            for (final s = f.sub(); s.more;) {
              final k = keys[s.varint()];
              props[k] = value(s.varint());
            }
          case 3:
            type = f.varint();
          case 4:
            final g = f.sub();
            var px = 0, py = 0;
            while (g.more) {
              final c = g.varint();
              if (c & 7 == 7) continue; // fecha o contorno
              for (var i = c >> 3; i > 0; i--) {
                final dx = g.varint(), dy = g.varint();
                px += (dx >> 1) ^ -(dx & 1);
                py += (dy >> 1) ^ -(dy & 1);
                if (c & 7 == 1) lines.add([]);
                lines.last..add(px)..add(py);
              }
            }
          default:
            f.skip(t & 7);
        }
      }
      if (area != 0) {
        if (type != (area == miniRiver ? 2 : 3)) continue;
        final rings = [for (final l in lines) encode(l)]..removeWhere((e) => e.length < 4);
        if (rings.isNotEmpty) areas.add([area, ...rings]);
        continue;
      }
      if (type != 2) continue;
      if (props['class'] == 'rail') {
        areas.add([miniRail, for (final l in lines) encode(l)]);
        continue;
      }
      if (props['brunnel'] == 'tunnel') continue; // o mapa grande não mostra
      final ramp = props['ramp'] == 1;
      final kind = switch (props['class']) {
        'motorway' => ramp ? 14 : 11,
        'trunk' => ramp ? 24 : 21,
        'primary' => ramp ? 24 : 22,
        'secondary' => ramp ? 34 : 33,
        'tertiary' => 34,
        'minor' => 45,
        'service' => 46,
        _ => 0,
      };
      if (kind == 0) continue;
      for (final l in lines) {
        final e = encode(l);
        if (e.length >= 4) ways.add([kind, ...e]);
      }
    }
  }
  return {'w': ways, 'a': areas};
}
