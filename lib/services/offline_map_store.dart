// ============================================================================
// offline_map_store.dart — Estados baixados para usar sem internet (27/12)
//
// O que faz: Guarda no aparelho, por estado, as rotas (quadros do Valhalla) e
//   o mapa (.pmtiles). Instala, lista e apaga. Só baixa o que a pessoa pedir.
//   Pastas: <app>/offline/rotas/<versao>/ (quadros de todos os estados juntos:
//   os da divisa são os mesmos arquivos), mapa-UF.pmtiles e estados.json.
// Quem usa: offline_route_service.dart e a tela "Usar sem internet".
// Onde mexer: pacotes feitos na VPS por /opt/helpaitech/offline.
// ============================================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// O que está guardado de um estado.
class OfflineState {
  const OfflineState(this.uf, this.version, this.tiles, this.bytes);

  final String uf;

  /// Quadros de versões diferentes não se misturam na mesma rota.
  final String version;
  final List<String> tiles;
  final int bytes;

  Map<String, dynamic> toJson() => {'v': version, 'q': tiles, 'b': bytes};
}

class OfflineMapStore {
  OfflineMapStore(this._root);

  static OfflineMapStore? _instance;
  static Future<OfflineMapStore> instance() async => _instance ??=
      await OfflineMapStore('${(await getApplicationSupportDirectory()).path}/offline')
          .load();

  final String _root;
  final Map<String, OfflineState> _states = {};

  /// Muda quando um estado entra ou sai.
  final changed = ValueNotifier<int>(0);

  Map<String, OfflineState> get states => Map.unmodifiable(_states);

  /// Versão usada nas rotas: a que tem mais estados (empate: a mais nova).
  /// Assim, no meio de uma atualização, o que já funcionava continua.
  String? get version {
    final n = <String, int>{};
    for (final s in _states.values) {
      n[s.version] = (n[s.version] ?? 0) + 1;
    }
    String? best;
    for (final v in n.keys.toList()..sort()) {
      if (best == null || n[v]! >= n[best]!) best = v;
    }
    return best;
  }

  /// Estados que entram no cálculo (só os da mesma versão).
  Set<String> get routable =>
      {for (final s in _states.values) if (s.version == version) s.uf};

  String tilesDir(String version) => '$_root/rotas/$version';
  String mapFile(String uf) => '$_root/mapa-$uf.pmtiles';

  /// Busca por nome sem internet (cidades, ruas, lugares).
  String searchFile(String uf) => '$_root/busca-$uf.tsv.gz';
  File get _index => File('$_root/estados.json');

  Future<OfflineMapStore> load() async {
    try {
      if (!await _index.exists()) return this;
      final j = jsonDecode(await _index.readAsString()) as Map<String, dynamic>;
      for (final e in j.entries) {
        final v = e.value as Map;
        _states[e.key] = OfflineState(e.key, v['v'] as String,
            (v['q'] as List).cast<String>(), v['b'] as int);
      }
    } catch (e) {
      debugPrint('Offline: índice ilegível ($e)');
    }
    return this;
  }

  Future<void> _save() async {
    await Directory(_root).create(recursive: true);
    final tmp = File('$_root/estados.json.tmp');
    await tmp.writeAsString(
        jsonEncode({for (final s in _states.values) s.uf: s.toJson()}),
        flush: true);
    await tmp.rename(_index.path);
    changed.value++;
  }

  /// Instala o pacote de rotas [tar] (e o mapa, se já estiver em [mapFile]).
  /// Só entra no índice depois de tudo gravado.
  Future<void> install(String uf, String version, File tar) async {
    final names = await compute(_extract, (tar.path, tilesDir(version)));
    final map = File(mapFile(uf));
    final bytes = await tar.length() + (await map.exists() ? await map.length() : 0);
    final old = _states[uf];
    _states[uf] = OfflineState(uf, version, names, bytes);
    await _save();
    if (old != null) await _sweep(old);
  }

  /// Apaga o estado. Quadros da divisa ficam se outro estado usa.
  Future<void> remove(String uf) async {
    final old = _states.remove(uf);
    if (old == null) return;
    await _save();
    await _sweep(old);
    final map = File(mapFile(uf));
    if (await map.exists()) await map.delete();
    final names = File(searchFile(uf));
    if (await names.exists()) await names.delete();
  }

  Future<void> _sweep(OfflineState old) async {
    final used = {
      for (final s in _states.values)
        if (s.version == old.version) ...s.tiles,
    };
    for (final t in old.tiles) {
      if (used.contains(t)) continue;
      final f = File('${tilesDir(old.version)}/$t');
      if (await f.exists()) await f.delete();
    }
  }

  /// Abre o .tar (nomes "2/000/123/456.gph.gz"); devolve os nomes.
  static Future<List<String>> _extract((String, String) a) async {
    final (tar, dir) = a;
    final f = await File(tar).open();
    final names = <String>[];
    try {
      final len = await f.length();
      var pos = 0;
      while (pos + 512 <= len) {
        await f.setPosition(pos);
        final h = await f.read(512);
        if (h.every((b) => b == 0)) break;
        String text(int o, int n) =>
            ascii.decode(h.sublist(o, o + n).takeWhile((b) => b != 0).toList());
        final name = text(0, 100);
        final size = int.parse(text(124, 12).trim(), radix: 8);
        // Só quadros do motor: nada de caminho para fora da pasta.
        if (!tileName.hasMatch(name)) throw FormatException('pacote: $name');
        final data = await f.read(size);
        if (data.length != size) throw const FormatException('pacote cortado');
        final out = File('$dir/$name');
        await out.parent.create(recursive: true);
        await out.writeAsBytes(data);
        names.add(name);
        pos += 512 + ((size + 511) ~/ 512) * 512;
      }
    } finally {
      await f.close();
    }
    if (names.isEmpty) throw const FormatException('pacote vazio');
    return names;
  }

  @visibleForTesting
  static final tileName = RegExp(r'^[0-2](/\d{3})+\.gph\.gz$');
}
