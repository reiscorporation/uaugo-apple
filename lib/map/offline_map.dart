// ============================================================================
// offline_map.dart — Mapa guardado no celular quando falta internet (27/12)
//
// O que faz: Percebe que a internet caiu e, se a pessoa baixou o estado,
//   troca o fundo do mapa pelo arquivo do celular; volta sozinho quando a
//   internet volta. Sem nenhum estado baixado, não faz nada (nem testa a rede).
// Quem usa: uau_map_style.dart (fontes), UauMap e CarService (redesenham).
// Onde mexer: tempos em [_every]; letras dos nomes em assets/letras.
// ============================================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';

import '../logic/offline_coverage.dart';
import '../services/offline_map_store.dart';
import '../services/offline_route_service.dart';

/// Arquivos em uso (o estado onde a pessoa está vem primeiro).
class OfflineMapFiles {
  const OfflineMapFiles(this.maps, this.glyphs);
  final List<String> maps;
  final String glyphs;
}

class OfflineMap {
  OfflineMap._();

  /// Null = mapa da internet (o normal).
  static final active = ValueNotifier<OfflineMapFiles?>(null);

  static const _every = Duration(seconds: 12);
  static const _ranges = ['0-255', '256-511', '512-767', '8192-8447'];
  static Timer? _timer;
  static bool _busy = false;
  static bool _started = false;
  static int _fails = 0;
  static String? _glyphs;

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    final store = await OfflineMapStore.instance();
    store.changed.addListener(_arm);
    _arm();
  }

  /// Só vigia a internet de quem baixou algum estado.
  static Future<void> _arm() async {
    final store = await OfflineMapStore.instance();
    _timer?.cancel();
    _timer = null;
    if (store.states.isEmpty) {
      active.value = null;
      return;
    }
    _timer = Timer.periodic(_every, (_) => check());
    unawaited(check());
  }

  /// Outra parte do app já confirmou que a internet caiu: não espera a
  /// segunda falha.
  static Future<void> confirm() async {
    if (_timer == null || active.value != null) return;
    for (var i = 0; _busy && i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (_fails == 0) _fails = 1;
    await check();
  }

  static Future<void> check() async {
    if (_busy) return;
    _busy = true;
    try {
      if (await OfflineRouteService.online()) {
        _fails = 0;
        active.value = null;
        return;
      }
      // Uma falha isolada (túnel, troca de antena) não troca o mapa; ao abrir
      // o app já sem internet, troca na primeira.
      _fails++;
      if (_fails == 1 && _timer != null && _seenOnline) return;
      final p = await Geolocator.getLastKnownPosition();
      final cov = await OfflineRouteService.coverage();
      if (p == null || cov == null) return;
      final store = await OfflineMapStore.instance();
      final maps = <String>[
        for (final uf in nearStates(cov, store.states.keys.toSet(), p.latitude, p.longitude))
          if (File(store.mapFile(uf)).existsSync())
            'pmtiles://${Uri.file(store.mapFile(uf))}',
      ];
      if (maps.isEmpty) {
        active.value = null;
      } else if (!listEquals(maps, active.value?.maps)) {
        active.value = OfflineMapFiles(maps, await _letters());
      }
    } catch (e) {
      debugPrint('Mapa offline: $e');
    } finally {
      if (_fails == 0) _seenOnline = true;
      _busy = false;
    }
  }

  static bool _seenOnline = false;

  /// Estado da posição e os vizinhos a ~40 km, só os baixados (até 3).
  @visibleForTesting
  static List<String> nearStates(
      OfflineCoverage cov, Set<String> stored, double lat, double lng) {
    const d = 0.36;
    final out = <String>{};
    for (final (a, b) in const [
      (0.0, 0.0), (d, 0.0), (-d, 0.0), (0.0, d), (0.0, -d),
      (d, d), (d, -d), (-d, d), (-d, -d),
    ]) {
      final uf = cov.stateAt(lat + a, lng + b);
      if (uf != null && stored.contains(uf)) out.add(uf);
    }
    return out.take(3).toList();
  }

  /// Copia as letras para um arquivo (o mapa não lê de dentro do app).
  static Future<String> _letters() async {
    final g = _glyphs;
    if (g != null) return g;
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/offline/letras');
    await dir.create(recursive: true);
    for (final r in _ranges) {
      final f = File('${dir.path}/$r.pbf');
      final d = await rootBundle.load('assets/letras/$r.pbf');
      if (await f.exists() && await f.length() == d.lengthInBytes) continue;
      await f.writeAsBytes(d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes));
    }
    return _glyphs = '${Uri.directory(dir.path, windows: false)}{range}.pbf';
  }
}
