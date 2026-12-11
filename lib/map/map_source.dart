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

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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
      final u = m is Map ? m['mapa'] : null;
      if (u is! String || !valid(u)) return;
      _url = u;
      await (await SharedPreferences.getInstance()).setString(_key, u);
    } catch (_) {}
  }
}
