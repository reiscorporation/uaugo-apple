// ============================================================================
// emergency_service.dart — Números do SOS do país onde o aparelho está
//
// O que faz: guarda a tabela do servidor ("emergencia" no config.json da VPS)
//   e as fronteiras ("fronteiras": {"url", "v"}), e responde quais números
//   mostrar. Vale sem internet: usa a última cópia do servidor ou, na primeira
//   abertura, a que vem no app (assets/data).
// Quem usa: SOS do celular (map_screen), Android Auto e CarPlay (CarService),
//   contato de emergência (settings_screen). MapSource.refresh entrega o que
//   veio do servidor.
// Onde mexer: números = config.json na VPS; formato = emergency_config.dart.
// ============================================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/i18n.dart';
import '../logic/emergency_config.dart';

class EmergencyService {
  EmergencyService._();
  static final instance = EmergencyService._();

  static const _cfgKey = 'emergency_cfg';
  static const _countryKey = 'emergency_country';
  static const _bordersKey = 'emergency_borders_v';

  EmergencyConfig _cfg = const EmergencyConfig();
  CountryBorders? _borders;
  double? _lat, _lng;

  /// País onde o aparelho está (o último conhecido, sem GPS).
  String? country;

  /// Testes: tabela e fronteiras prontas.
  @visibleForTesting
  void use(EmergencyConfig cfg, CountryBorders? borders) {
    _cfg = cfg;
    _borders = borders;
    country = _lat = _lng = null;
  }

  /// Sem rede: última cópia do servidor ou a que vem no app.
  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    country = p.getString(_countryKey);
    _cfg = _parse(p.getString(_cfgKey)) ??
        _parse(await _asset('emergencia.json')) ??
        _cfg;
    _loadBorders(); // sem esperar: não atrasa a abertura (1,4 MB)
  }

  Future<void> _loadBorders() async {
    String? saved;
    try {
      final f = await _bordersFile();
      if (await f.exists()) saved = await f.readAsString();
    } catch (_) {}
    _borders = await _readBorders(saved) ?? await _readBorders(await _asset('fronteiras.json'));
  }

  static EmergencyConfig? _parse(String? s) {
    if (s == null) return null;
    try {
      return EmergencyConfig.tryParse(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _asset(String name) async {
    try {
      return await rootBundle.loadString('assets/data/$name');
    } catch (_) {
      return null;
    }
  }

  static Future<CountryBorders?> _readBorders(String? s) async =>
      s == null ? null : compute(_decodeBorders, s);

  static CountryBorders? _decodeBorders(String s) {
    try {
      return CountryBorders.tryParse(jsonDecode(s));
    } catch (_) {
      return null;
    }
  }

  static Future<File> _bordersFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/fronteiras.json');

  /// Veio do servidor (config.json). Tabela com erro é ignorada.
  Future<void> apply(Object? table, Object? borders) async {
    final p = await SharedPreferences.getInstance();
    final c = EmergencyConfig.tryParse(table);
    if (c != null) {
      _cfg = c;
      await p.setString(_cfgKey, jsonEncode(table));
    }
    if (borders is! Map) return;
    final v = borders['v'], url = Uri.tryParse('${borders['url']}');
    if (v is! int || url == null || url.scheme != 'https' || v <= (p.getInt(_bordersKey) ?? 1)) return;
    try {
      final r = await http.get(url).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) return;
      final s = utf8.decode(r.bodyBytes);
      final b = await _readBorders(s);
      if (b == null) return;
      await (await _bordersFile()).writeAsString(s, flush: true);
      _borders = b;
      _lat = _lng = null; // confere de novo o país
      await p.setInt(_bordersKey, v);
    } catch (_) {}
  }

  /// Posição nova. Só procura o país de novo depois de andar uns 200 m.
  void update(double lat, double lng) {
    final b = _borders;
    if (b == null) return;
    if (_lat != null && (lat - _lat!).abs() < 0.002 && (lng - _lng!).abs() < 0.002) return;
    _lat = lat;
    _lng = lng;
    final c = b.countryAt(lat, lng);
    if (c == country) return;
    country = c;
    SharedPreferences.getInstance().then((p) =>
        c == null ? p.remove(_countryKey) : p.setString(_countryKey, c));
  }

  /// Números do país atual: (número, nome no idioma do app).
  List<(String, String)> get numbers => [
        for (final n in _cfg.numbersFor(country)) (n.number, n.label(I18n.code)),
      ];

  /// País a gravar com um contato novo: onde o aparelho está.
  String? get contactCountry => country ?? _cfg.contactCountry;

  /// DDI que entra no telefone escrito sem "+".
  String ddi(String? c) => _cfg.countries[c ?? _cfg.contactCountry]?.ddi ?? '';

  bool validPhone(String phone, String? contactCountry) =>
      _cfg.validPhone(phone, contactCountry ?? _cfg.contactCountry);

  /// Telefone internacional, só dígitos. Vale o país do CONTATO, não o de onde
  /// o aparelho está (viajando, o contato continua com o DDI de casa).
  String international(String phone, String? contactCountry) =>
      _cfg.international(phone, contactCountry ?? _cfg.contactCountry);
}
