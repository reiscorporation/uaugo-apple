// ============================================================================
// offline_search_service.dart — Busca de lugares no celular, sem internet
//
// O que faz: Quando falta internet, procura o destino nos estados baixados
//   (logic/offline_search.dart). Roda numa tarefa à parte, para a tela não
//   travar, e solta a memória depois de 2 minutos sem uso.
// Quem usa: PlacesService (celular, Android Auto e CarPlay).
// ============================================================================

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../logic/offline_search.dart';
import 'offline_map_store.dart';

class OfflineSearchService {
  OfflineSearchService._();

  static SendPort? _port;
  static Isolate? _isolate;
  static Future<void>? _starting;
  static Timer? _idle;

  /// Arquivos de busca dos estados baixados.
  static Future<Map<String, String>> files() async {
    final store = await OfflineMapStore.instance();
    return {
      for (final u in store.states.keys)
        if (await File(store.searchFile(u)).exists()) u: store.searchFile(u),
    };
  }

  static Future<List<OfflineHit>> search(String text,
          {double? lat, double? lng, bool nearest = false}) async =>
      searchIn(await files(), text, lat: lat, lng: lng, nearest: nearest);

  @visibleForTesting
  static Future<List<OfflineHit>> searchIn(Map<String, String> files, String text,
      {double? lat, double? lng, bool nearest = false}) async {
    if (files.isEmpty) return const [];
    _idle?.cancel();
    if (_port == null) {
      try {
        await (_starting ??= _start());
      } finally {
        _starting = null;
      }
    }
    final back = ReceivePort();
    try {
      _port!.send((back.sendPort, files, text, lat, lng, nearest));
      final r = await back.first.timeout(const Duration(seconds: 20));
      if (r is! List<OfflineHit>) throw StateError('$r');
      return r;
    } finally {
      back.close();
      _idle?.cancel();
      _idle = Timer(const Duration(minutes: 2), close);
    }
  }

  static Future<void> _start() async {
    final up = ReceivePort();
    _isolate = await Isolate.spawn(_worker, up.sendPort);
    _port = await up.first as SendPort;
  }

  /// Solta a memória (e os arquivos, antes de apagar ou trocar um estado).
  static void close() {
    _idle?.cancel();
    _isolate?.kill();
    _isolate = null;
    _port = null;
  }

  static void _worker(SendPort up) {
    final inbox = ReceivePort();
    final open = <String, OfflineSearchIndex>{};
    up.send(inbox.sendPort);
    inbox.listen((m) {
      final (back, files, text, lat, lng, nearest) =
          m as (SendPort, Map<String, String>, String, double?, double?, bool);
      try {
        final out = <OfflineHit>[];
        for (final e in files.entries) {
          try {
            final ix = open[e.key] ??= OfflineSearchIndex(
                e.key, Uint8List.fromList(gzip.decode(File(e.value).readAsBytesSync())));
            out.addAll(ix.search(text,
                lat: lat, lng: lng, max: nearest ? 60 : 20, nearest: nearest));
          } catch (_) {
            // Um estado com arquivo ruim não derruba os outros.
          }
        }
        out.sort((a, b) => nearest
            ? (a.meters ?? 0).compareTo(b.meters ?? 0)
            : a.score.compareTo(b.score));
        back.send(out.take(nearest ? 60 : 20).toList());
      } catch (x) {
        back.send('$x');
      }
    });
  }
}
