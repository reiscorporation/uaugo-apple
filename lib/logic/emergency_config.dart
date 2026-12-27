// ============================================================================
// emergency_config.dart — Números de emergência por país (27/12, Ricardo)
//
// O que faz: lê os números, o DDI e as fronteiras que vêm do SERVIDOR e diz em
//   que país um ponto está. Nenhum país é citado no código: incluir um país ou
//   trocar um número é só mudar o servidor, sem versão nova.
// Formato ("emergencia" no config.json; cópia em assets/data/emergencia.json):
//   {"padrao": {"contato": "BR", "numeros": [...]},
//    "paises": {"BR": {"ddi": "55", "digitos": 10,
//                      "numeros": [{"n": "192", "pt": "...", "en": "...", "es": "..."}]}}}
//   contato = país do contato salvo sem país (antes de 27/12).
//   digitos = menor telefone nacional (com DDD), para saber se já tem o DDI.
// Fronteiras: {"BR": [[lng, lat, lng, lat, ...], ...]} (um anel por parte).
// Quem usa: EmergencyService.
// ============================================================================

class EmergencyNumber {
  const EmergencyNumber(this.number, this.labels);

  final String number;
  final Map<String, String> labels;

  /// Nome no idioma do app (sem ele: inglês, português).
  String label(String lang) => labels[lang] ?? labels['en'] ?? labels['pt'] ?? '';

  static EmergencyNumber? fromJson(Object? j) {
    if (j is! Map) return null;
    final n = '${j['n'] ?? ''}'.trim();
    // Só o que dá para discar (evita servidor com erro de digitação).
    if (!RegExp(r'^[0-9*#+]{2,15}$').hasMatch(n)) return null;
    return EmergencyNumber(n, {
      for (final e in j.entries)
        if (e.key != 'n' && e.value is String) '${e.key}': e.value as String,
    });
  }
}

class EmergencyCountry {
  const EmergencyCountry({this.ddi = '', this.digits = 0, this.numbers = const []});

  final String ddi;
  final int digits;
  final List<EmergencyNumber> numbers;

  static EmergencyCountry fromJson(Object? j) {
    if (j is! Map) return const EmergencyCountry();
    final l = j['numeros'];
    return EmergencyCountry(
      ddi: '${j['ddi'] ?? ''}'.replaceAll(RegExp(r'\D'), ''),
      digits: (j['digitos'] as num?)?.toInt() ?? 0,
      numbers: l is List
          ? l.map(EmergencyNumber.fromJson).whereType<EmergencyNumber>().toList()
          : const [],
    );
  }
}

class EmergencyConfig {
  const EmergencyConfig({this.fallback = const EmergencyCountry(), this.countries = const {}, this.contactCountry});

  /// Fora dos países conhecidos.
  final EmergencyCountry fallback;
  final Map<String, EmergencyCountry> countries;

  /// País de um contato salvo sem país.
  final String? contactCountry;

  /// null se o texto do servidor não serve (o app fica com o último bom).
  static EmergencyConfig? tryParse(Object? j) {
    if (j is! Map || j['paises'] is! Map) return null;
    final f = EmergencyCountry.fromJson(j['padrao']);
    final c = {
      for (final e in (j['paises'] as Map).entries)
        '${e.key}': EmergencyCountry.fromJson(e.value),
    }..removeWhere((_, v) => v.numbers.isEmpty);
    return f.numbers.isEmpty || c.isEmpty ? null : EmergencyConfig(
            fallback: f, countries: c, contactCountry: (j['padrao'] as Map)['contato'] as String?);
  }

  List<EmergencyNumber> numbersFor(String? country) =>
      (countries[country] ?? fallback).numbers;

  /// Telefone completo? No país do contato, com DDD; com "+", ao menos 8.
  bool validPhone(String phone, String? country) {
    final d = phone.replaceAll(RegExp(r'\D'), '');
    if (phone.trim().startsWith('+')) return d.length >= 8 && d.length <= 15;
    return d.length >= (countries[country]?.digits ?? 8) && d.length <= 15;
  }

  /// Telefone em formato internacional, só dígitos, sem o "+". Com "+" vale
  /// como foi escrito; senão entra o DDI de [country] (o país do contato).
  String international(String phone, String? country) {
    final d = phone.replaceAll(RegExp(r'\D'), '');
    if (phone.trim().startsWith('+')) return d;
    final c = countries[country];
    if (c == null || c.ddi.isEmpty) return d;
    if (d.startsWith(c.ddi) && d.length >= c.ddi.length + c.digits) return d;
    return c.ddi + d.replaceFirst(RegExp(r'^0+'), '');
  }
}

/// Contornos dos países, para saber onde o aparelho está sem internet.
class CountryBorders {
  CountryBorders(this._rings)
      : _boxes = {
          for (final e in _rings.entries) e.key: [for (final r in e.value) _box(r)],
        };

  final Map<String, List<List<double>>> _rings;
  final Map<String, List<(double, double, double, double)>> _boxes;

  /// null se o arquivo não serve.
  static CountryBorders? tryParse(Object? j) {
    if (j is! Map || j.isEmpty) return null;
    try {
      return CountryBorders({
        for (final e in j.entries)
          '${e.key}': [
            for (final r in e.value as List)
              [for (final v in r as List) (v as num).toDouble()],
          ],
      });
    } catch (_) {
      return null;
    }
  }

  static (double, double, double, double) _box(List<double> r) {
    var a = 999.0, b = 999.0, c = -999.0, d = -999.0;
    for (var i = 0; i + 1 < r.length; i += 2) {
      if (r[i] < a) a = r[i];
      if (r[i + 1] < b) b = r[i + 1];
      if (r[i] > c) c = r[i];
      if (r[i + 1] > d) d = r[i + 1];
    }
    return (a, b, c, d);
  }

  /// Código do país (ISO de 2 letras) ou null se não está em nenhum.
  String? countryAt(double lat, double lng) {
    for (final e in _rings.entries) {
      for (var i = 0; i < e.value.length; i++) {
        final (a, b, c, d) = _boxes[e.key]![i];
        if (lng < a || lat < b || lng > c || lat > d) continue;
        if (_inside(e.value[i], lat, lng)) return e.key;
      }
    }
    return null;
  }

  static bool _inside(List<double> r, double lat, double lng) {
    var inside = false;
    for (var i = 0, j = r.length - 2; i + 1 < r.length; j = i, i += 2) {
      final xi = r[i], yi = r[i + 1], xj = r[j], yj = r[j + 1];
      if ((yi > lat) != (yj > lat) && lng < (xj - xi) * (lat - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
    }
    return inside;
  }
}
