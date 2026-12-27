// ============================================================================
// offline_download_service.dart — Baixar estados para usar sem internet (27/12)
//
// O que faz: Lê a lista de pacotes do servidor (tamanho e versão) e baixa mapa
//   e rotas do estado que a pessoa escolheu. Continua de onde parou se a
//   conexão cair, confere o arquivo (sha256) e só então instala. A fila segue
//   com a tela fechada, enquanto o app estiver aberto.
// Quem usa: screens/offline_screen.dart.
// Onde mexer: pacotes na VPS em mapa/publico/offline (publicar_pacotes.py).
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mini_map_service.dart';
import 'offline_map_store.dart';
import 'offline_route_service.dart';
import 'offline_search_service.dart';
import 'poi_service.dart';
import 'speed_service.dart';
import 'vias_service.dart';

class OfflineFile {
  const OfflineFile(this.name, this.bytes, this.sha);
  final String name, sha;
  final int bytes;

  static OfflineFile parse(Map j) =>
      OfflineFile(j['u'] as String, j['b'] as int, j['s'] as String);
}

class OfflinePack {
  const OfflinePack(this.uf, this.version, this.routes, this.map, [this.search]);
  final String uf, version;
  final OfflineFile routes, map;

  /// Busca por nome (27/12; listas antigas não têm).
  final OfflineFile? search;
  int get bytes => routes.bytes + map.bytes + (search?.bytes ?? 0);

  /// Nome de arquivo simples, nunca um caminho.
  static final _safe = RegExp(r'^[\w.-]+$');

  static List<OfflinePack> parseAll(String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    final out = [
      for (final e in (j['ufs'] as Map).entries)
        OfflinePack('${e.key}', j['v'] as String,
            OfflineFile.parse(e.value['rotas'] as Map),
            OfflineFile.parse(e.value['mapa'] as Map),
            e.value['busca'] is Map ? OfflineFile.parse(e.value['busca'] as Map) : null),
    ]..sort((a, b) => a.uf.compareTo(b.uf));
    if (!_safe.hasMatch(j['v'] as String) ||
        out.any((p) => !_safe.hasMatch(p.routes.name) || !_safe.hasMatch(p.map.name) ||
              (p.search != null && !_safe.hasMatch(p.search!.name)))) {
      throw const FormatException('pacotes.json');
    }
    return out;
  }
}

enum OfflineError { network, space, damaged }

class OfflineDownloadService {
  OfflineDownloadService._();
  static final instance = OfflineDownloadService._();

  @visibleForTesting
  String base = 'https://motor.200-141-16-177.sslip.io/mapa/offline';

  /// Estado baixando agora, os que esperam, o quanto já veio (0 a 1).
  final current = ValueNotifier<String?>(null);
  final queue = ValueNotifier<List<String>>(const []);
  final progress = ValueNotifier<double>(0);
  final error = ValueNotifier<(String, OfflineError)?>(null);

  http.Client? _client;
  bool _cancel = false;
  final _packs = <String, OfflinePack>{};

  /// Lista do servidor. Lança se não houver internet.
  Future<List<OfflinePack>> available() async {
    final r = await http
        .get(Uri.parse('$base/pacotes.json'))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) throw HttpException('pacotes ${r.statusCode}');
    final list = OfflinePack.parseAll(utf8.decode(r.bodyBytes));
    _packs.addAll({for (final p in list) p.uf: p});
    return list;
  }

  void download(Iterable<String> ufs) {
    error.value = null;
    queue.value = [
      ...queue.value,
      for (final u in ufs)
        if (u != current.value && !queue.value.contains(u) && _packs.containsKey(u)) u,
    ];
    if (current.value == null) unawaited(_run());
  }

  /// Para tudo. O que já veio fica guardado para continuar depois.
  void cancel() {
    _cancel = true;
    queue.value = const [];
    _client?.close();
  }

  Future<void> remove(String uf) async {
    await OfflineRouteService.close();
    OfflineSearchService.close();
    MiniMapService.instance.packsChanged();
    await (await OfflineMapStore.instance()).remove(uf);
  }

  Future<void> _run() async {
    _cancel = false;
    while (queue.value.isNotEmpty && !_cancel) {
      final uf = queue.value.first;
      queue.value = queue.value.sublist(1);
      current.value = uf;
      progress.value = 0;
      try {
        await _one(_packs[uf]!);
      } catch (e) {
        debugPrint('Offline $uf: $e');
        if (!_cancel) {
          error.value = (
            uf,
            e is FormatException
                ? OfflineError.damaged
                : e is FileSystemException
                    ? OfflineError.space
                    : OfflineError.network,
          );
        }
        queue.value = const [];
      }
    }
    current.value = null;
    // Pedido feito logo depois de cancelar.
    if (queue.value.isNotEmpty) unawaited(_run());
  }

  Future<void> _one(OfflinePack p) async {
    final store = await OfflineMapStore.instance();
    final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}/offline/baixar');
    await dir.create(recursive: true);
    // Sobras de versões antigas ou de outro estado cancelado.
    await for (final f in dir.list()) {
      final n = f.uri.pathSegments.last;
      if (![p.map.name, p.routes.name, if (p.search != null) p.search!.name].any(n.startsWith)) {
        await f.delete();
      }
    }
    final map = await _fetch(p.map, dir, 0, p.bytes);
    final routes = await _fetch(p.routes, dir, p.map.bytes, p.bytes);
    if (p.search case final s?) {
      await _putSearch(p.uf, await _fetch(s, dir, p.map.bytes + p.routes.bytes, p.bytes), s);
    }
    // Limites, lombadas e postos do estado, como antes.
    await SpeedService.instance.prefetch(p.uf);
    await PoiService.instance.prefetch(p.uf);
    await ViasService.instance.prefetch(p.uf); // faixas da pista 3D
    await OfflineRouteService.close();
    MiniMapService.instance.packsChanged();
    await map.rename(store.mapFile(p.uf));
    await store.install(p.uf, p.version, routes);
    await routes.delete();
  }

  Future<void> _putSearch(String uf, File f, OfflineFile s) async {
    OfflineSearchService.close();
    await f.rename((await OfflineMapStore.instance()).searchFile(uf));
    await (await SharedPreferences.getInstance()).setString('offlineBusca_$uf', s.name);
  }

  /// Quem baixou o estado antes de existir a busca por nome (ou tem uma
  /// antiga) recebe só ela, que é pequena, sem baixar tudo de novo.
  Future<void> topUpSearch() async {
    try {
      final store = await OfflineMapStore.instance();
      if (store.states.isEmpty || current.value != null) return;
      for (final uf in store.states.keys.toList()) {
        await ViasService.instance.prefetch(uf);
      }
      final packs = await available();
      final prefs = await SharedPreferences.getInstance();
      final dir = Directory('${(await getTemporaryDirectory()).path}/busca');
      await dir.create(recursive: true);
      for (final p in packs) {
        final s = p.search;
        if (s == null || !store.states.containsKey(p.uf) || current.value != null) continue;
        if (prefs.getString('offlineBusca_${p.uf}') == s.name &&
            await File(store.searchFile(p.uf)).exists()) {
          continue;
        }
        final r = await http.get(Uri.parse('$base/${s.name}')).timeout(const Duration(minutes: 2));
        if (r.statusCode != 200 || sha256.convert(r.bodyBytes).toString() != s.sha) continue;
        final f = File('${dir.path}/${s.name}');
        await f.writeAsBytes(r.bodyBytes, flush: true);
        await _putSearch(p.uf, f, s);
        debugPrint('Offline ${p.uf}: busca por nome atualizada');
      }
    } catch (e) {
      debugPrint('Offline: busca por nome fica para depois ($e)');
    }
  }

  Future<File> _fetch(OfflineFile f, Directory dir, int before, int total) async {
    final done = File('${dir.path}/${f.name}');
    if (await done.exists()) return done;
    final part = File('${dir.path}/${f.name}.parte');
    for (var tries = 0;; tries++) {
      try {
        await resume(f, part, before, total);
        break;
      } on FileSystemException {
        rethrow;
      } on FormatException {
        rethrow;
      } catch (_) {
        if (_cancel || tries >= 4) rethrow;
        await Future<void>.delayed(Duration(seconds: 2 << tries));
      }
    }
    final sha = await compute(_sha, part.path);
    if (sha != f.sha) {
      await part.delete();
      throw FormatException('sha ${f.name}');
    }
    return part.rename(done.path);
  }

  /// Baixa o que falta de [f] em [part]. Queda da conexão = lança, e o que
  /// já veio continua no arquivo.
  @visibleForTesting
  Future<void> resume(OfflineFile f, File part, int before, int total) async {
    var have = await part.exists() ? await part.length() : 0;
    if (have > f.bytes) {
      await part.delete();
      have = 0;
    }
    if (have == f.bytes) return;
    final c = _client = http.Client();
    // Escrita direta (não IOSink): nele, a queda da conexão virava erro de
    // arquivo e o app achava que faltava espaço (27/12).
    RandomAccessFile? out;
    try {
      final req = http.Request('GET', Uri.parse('$base/${f.name}'));
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final r = await c.send(req).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        have = 0; // o servidor mandou tudo de novo
      } else if (r.statusCode != 206) {
        throw HttpException('${f.name} ${r.statusCode}');
      }
      out = await part.open(mode: have > 0 ? FileMode.append : FileMode.write);
      await for (final b in r.stream.timeout(const Duration(seconds: 30))) {
        await out.writeFrom(b);
        have += b.length;
        progress.value = (before + have) / total;
      }
    } finally {
      await out?.close();
      c.close();
    }
    if (have != f.bytes) throw const HttpException('conexão cortada');
  }

  static Future<String> _sha(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
}
