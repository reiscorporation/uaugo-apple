// ============================================================================
// map_source.dart — Qual arquivo de mapa o UauGo usa (decidido no servidor)
//
// O que faz: Lê https://motor.../mapa/config.json ({"mapa": "<url .pmtiles>"})
//   e guarda o endereço no aparelho. Assim trocar o mapa (ex.: Brasil →
//   América do Sul) é só mudar o config.json na VPS, sem versão nova.
// Quem usa: main.dart (load/refresh) e uau_map_style.dart (url).
// Onde mexer: o padrão de reserva em [_fallback]; a VPS em
//   /opt/helpaitech/mapa/publico (config.json e o link atual.pmtiles).
// ============================================================================

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../logic/weather.dart';
import '../services/brand_service.dart';
import '../services/car_service.dart';
import '../services/emergency_service.dart';

class MapSource {
  MapSource._();

  static const _configUrl =
      'https://motor.200-141-16-177.sslip.io/mapa/config.json';
  static const _fallback =
      'https://motor.200-141-16-177.sslip.io/mapa/atual.pmtiles';
  static const _key = 'map_source_url';

  static String _url = _fallback;

  /// Endereço do .pmtiles em uso.
  static String get url => _url;

  static const _carKey = 'car_layout';

  /// 15/12 (Ricardo): câmera e margens do mapa do carro decididas no
  /// servidor — "carro" vale para os dois, "carro_android"/"carro_ios" por
  /// cima. JSON pronto para o lado nativo (que confere os limites).
  static String carLayout = '{}';

  static const _rainKey = 'rain_cfg';

  /// 20/12 (Ricardo): regras do alerta de chuva no servidor ("chuva" no
  /// config.json): mudar tempo/distância/regra não precisa de versão nova.
  static RainConfig rain = const RainConfig();

  /// Aceita só https terminando em .pmtiles (evita config quebrado).
  static bool valid(String? u) {
    if (u == null) return false;
    final p = Uri.tryParse(u);
    return p != null && p.scheme == 'https' && p.path.endsWith('.pmtiles');
  }

  /// Rápido (sem rede): usa o último endereço que o servidor mandou.
  static Future<void> load() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_key);
      if (valid(s)) _url = s!;
      carLayout = (await SharedPreferences.getInstance()).getString(_carKey) ?? '{}';
      final rc = (await SharedPreferences.getInstance()).getString(_rainKey);
      if (rc != null) rain = RainConfig.fromJson(jsonDecode(rc));
    } catch (_) {}
  }

  /// Pergunta ao servidor; vale no próximo desenho do mapa / próxima abertura.
  static Future<void> refresh() async {
    try {
      final r = await http
          .get(Uri.parse(_configUrl))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return;
      final m = jsonDecode(r.body);
      if (m is Map) await _saveCar(m);
      if (m is Map) await _saveRain(m['chuva']);
      // 27/12: números do SOS por país.
      if (m is Map) EmergencyService.instance.apply(m['emergencia'], m['fronteiras']);
      if (m is Map) BrandService.apply(m['marca']); // marca do servidor (17/12)
      final u = m is Map ? m['mapa'] : null;
      if (u is! String || !valid(u)) return;
      _url = u;
      await (await SharedPreferences.getInstance()).setString(_key, u);
    } catch (_) {}
  }

  /// Vale na hora (a próxima consulta de chuva já usa).
  static Future<void> _saveRain(Object? j) async {
    rain = RainConfig.fromJson(j);
    final p = await SharedPreferences.getInstance();
    if (j is Map) {
      await p.setString(_rainKey, jsonEncode(j));
    } else {
      await p.remove(_rainKey);
    }
  }

  static Future<void> _saveCar(Map m) async {
    final out = <String, num>{};
    for (final k in ['carro', Platform.isIOS ? 'carro_ios' : 'carro_android']) {
      final v = m[k];
      if (v is Map) {
        v.forEach((key, val) {
          if (key is String && val is num) out[key] = val;
        });
      }
    }
    final j = jsonEncode(out);
    if (j == carLayout) return;
    carLayout = j;
    await (await SharedPreferences.getInstance()).setString(_carKey, j);
    CarService.instance.sendLayout();
  }
}
