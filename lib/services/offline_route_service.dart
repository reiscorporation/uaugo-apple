// ============================================================================
// offline_route_service.dart — Rota calculada no celular (27/12)
//
// O que faz: SÓ quando falta internet e a pessoa baixou o estado, calcula a
//   rota no próprio aparelho (mesmo motor e mesmo formato do servidor).
//   Com internet, nunca é usado: a rota vem do servidor.
// Quem usa: RouteEngineService.route.
// Onde mexer: até onde dá para ir em logic/offline_coverage.dart; lado nativo
//   em OfflineRouter.kt (Android) e OfflineRouter.swift (iPhone).
// ============================================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../l10n/i18n.dart';
import '../logic/emergency_config.dart' show CountryBorders;
import '../logic/offline_coverage.dart';
import 'offline_map_store.dart';

class OfflineRouteService {
  OfflineRouteService._();

  static const _channel = MethodChannel('uaugo/offline_route');
  static CountryBorders? _borders;

  /// Estado que faltou no último pedido sem internet (para o aviso na tela).
  static String? missing;

  /// "Sem internet, falta baixar Bahia...". Null = o motivo não foi esse.
  static String? get missingText => missing == null
      ? null
      : tr('Sem internet, só dá para traçar rotas dentro dos estados baixados. Falta baixar: {0}.',
          [offlineStateName(missing!)]);

  /// Qualquer resposta (até erro 500) prova que há internet. Dois endereços
  /// ao mesmo tempo, para a queda do nosso servidor não parecer falta dela.
  static const _probes = [
    'https://motor.200-141-16-177.sslip.io/mapa/config.json',
    'https://www.gstatic.com/generate_204',
  ];

  static Future<bool> online() async {
    Future<bool> ask(String u) async {
      try {
        await http.head(Uri.parse(u)).timeout(const Duration(seconds: 3));
        return true;
      } catch (_) {
        return false;
      }
    }

    return Stream.fromFutures(_probes.map(ask)).any((ok) => ok);
  }

  static Future<OfflineCoverage?> coverage() async {
    final store = await OfflineMapStore.instance();
    if (store.states.isEmpty) return null;
    _borders ??= CountryBorders.tryParse(
        jsonDecode(await rootBundle.loadString('assets/data/estados.json')));
    return _borders == null ? null : OfflineCoverage(_borders!, store.routable);
  }

  /// Deve calcular aqui? Nada baixado = nem testa a internet.
  static Future<bool> shouldUse() async {
    missing = null;
    final store = await OfflineMapStore.instance();
    return store.states.isNotEmpty && !await online();
  }

  /// [request] = o mesmo corpo do servidor. Null = não deu (veja [missing]).
  static Future<Map<String, dynamic>?> route(Map<String, dynamic> request) async {
    missing = null;
    final cov = await coverage();
    if (cov == null) return null;
    for (final l in (request['locations'] as List).cast<Map>()) {
      final la = (l['lat'] as num).toDouble(), lo = (l['lon'] as num).toDouble();
      if (cov.covers(la, lo)) continue;
      missing = cov.stateAt(la, lo);
      debugPrint('Motor offline: falta o estado ${missing ?? '?'}');
      return null;
    }
    try {
      final s = await _channel.invokeMethod<String>('route', {
        'config': await _config(),
        'request': jsonEncode(request),
      });
      final j = jsonDecode(s ?? '{}') as Map<String, dynamic>;
      if (j['trip'] is! Map) {
        debugPrint('Motor offline: sem rota (${s?.substring(0, s.length.clamp(0, 200))})');
        return null;
      }
      return j;
    } catch (e) {
      debugPrint('Motor offline falhou: $e');
      return null;
    }
  }

  /// Solta os arquivos antes de apagar ou trocar um estado.
  static Future<void> close() async {
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  static bool _zonesOk = false;

  /// iPhone: o motor só calcula com a tabela de fusos em Library/tzdata (no
  /// Android ela é do sistema). Sem isto, NENHUMA rota sem internet saía no
  /// iPhone (27/12, 1.2.96 build 29). Teste: tool/testar_motor_ios.sh.
  static Future<void> _timeZones() async {
    if (_zonesOk || !Platform.isIOS) return;
    final d = await rootBundle.load('assets/data/fusos.json.gz');
    await writeTimeZones('${(await getLibraryDirectory()).path}/tzdata',
        d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes));
    _zonesOk = true;
  }

  @visibleForTesting
  static Future<void> writeTimeZones(String dir, List<int> packed) async {
    await Directory(dir).create(recursive: true);
    final files = jsonDecode(utf8.decode(gzip.decode(packed))) as Map<String, dynamic>;
    for (final e in files.entries) {
      final f = File('$dir/${e.key}');
      final b = utf8.encode(e.value as String);
      if (await f.exists() && await f.length() == b.length) continue;
      await f.writeAsBytes(b, flush: true);
    }
  }

  /// Escreve a configuração apontando para a pasta dos quadros.
  static Future<String> _config() async {
    await _timeZones();
    final store = await OfflineMapStore.instance();
    final v = store.version!;
    final f = File('${store.tilesDir(v)}/motor.json');
    // Sempre regrava: no iPhone a pasta do app muda a cada atualização.
    final base = await rootBundle.loadString('assets/data/motor_offline.json');
    final want = base.replaceFirst('@QUADROS@', store.tilesDir(v));
    if (!await f.exists() || await f.readAsString() != want) {
      await f.writeAsString(want, flush: true);
    }
    return f.path;
  }
}
