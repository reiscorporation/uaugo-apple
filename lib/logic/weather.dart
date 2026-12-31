import '../l10n/i18n.dart';
/// Classificação da chuva (códigos WMO do Open-Meteo), função pura.
enum RainLevel { none, light, moderate, heavy, storm }

/// Nível de chuva pelo código do tempo (WMO) e pela quantidade em 15 min.
RainLevel rainLevel(int weatherCode, double mmPer15min) {
  if (weatherCode >= 95) return RainLevel.storm; // trovoada
  // Converte para mm/h (o Open-Meteo dá a soma em 15 min).
  final mmh = mmPer15min * 4;
  final rainyCode = (weatherCode >= 51 && weatherCode <= 67) ||
      (weatherCode >= 80 && weatherCode <= 82);
  if (!rainyCode && mmh < 0.4) return RainLevel.none;
  if (mmh >= 8) return RainLevel.heavy;
  if (mmh >= 2) return RainLevel.moderate;
  return RainLevel.light;
}

/// Modelos de previsão consultados (Open-Meteo). Avisar só quando a
/// maioria concorda corta os alarmes falsos de um modelo só. O servidor pode
/// trocar a lista (config.json "chuva": {"modelos": [...]}).
const rainModels = ['gfs_seamless', 'icon_seamless', 'ecmwf_ifs025'];

/// 20/12 (Ricardo pegou chuva forte numa sexta sem aviso no CarPlay): regras
/// do alerta de chuva decididas no servidor, em /mapa/config.json:
/// "chuva": {"passo_km": 5, "ate_km": 30, "lado_km": 3, "intervalo_min": 5,
///   "pausa_min": 20, "forte_um_modelo": true, "avisar_na_regiao": true,
///   "modelos": ["gfs_seamless", "icon_seamless", "ecmwf_ifs025"]}.
/// Valores fora dos limites voltam ao padrão (config quebrado não desliga
/// o alerta).
class RainConfig {
  const RainConfig({
    this.stepKm = 5,
    this.untilKm = 30,
    this.sideKm = 3,
    this.everyMin = 5,
    this.pauseMin = 20,
    this.strongOneModel = true,
    this.warnHere = true,
    this.models = rainModels,
  });

  /// Distância entre os pontos consultados ao longo da rota.
  final double stepKm;

  /// Até onde olhar à frente.
  final double untilKm;

  /// Pontos de cada lado da rota (0 = só a linha).
  final double sideKm;

  /// De quanto em quanto tempo consulta.
  final int everyMin;

  /// Tempo mínimo entre dois avisos de chuva à frente (chuva mais forte
  /// que a do último aviso fura a pausa).
  final int pauseMin;

  /// Chuva forte/tempestade: basta um modelo prever.
  final bool strongOneModel;

  /// Avisar ao entrar numa área com chuva ("Chuva forte na sua região").
  final bool warnHere;

  final List<String> models;

  /// No máximo 40 pontos por consulta (uma chamada só ao Open-Meteo).
  static const maxPoints = 40;

  /// Distâncias (m) à frente: 0 (onde o piloto está), passo, 2×passo...
  List<int> get distances {
    final out = <int>[];
    final per = sideKm > 0 ? 3 : 1;
    for (var d = 0.0; d <= untilKm + 0.01 && (out.length + 1) * per <= maxPoints; d += stepKm) {
      out.add((d * 1000).round());
    }
    return out;
  }

  static RainConfig fromJson(Object? j) {
    if (j is! Map) return const RainConfig();
    const d = RainConfig();
    double n(String k, double def, double lo, double hi) {
      final v = j[k];
      return v is num && v >= lo && v <= hi ? v.toDouble() : def;
    }

    bool b(String k, bool def) => j[k] is bool ? j[k] as bool : def;
    final ms = j['modelos'];
    final models = ms is List &&
            ms.isNotEmpty &&
            ms.length <= 4 &&
            ms.every((m) => m is String && RegExp(r'^[a-z0-9_]+$').hasMatch(m))
        ? List<String>.unmodifiable(ms.cast<String>())
        : d.models;
    return RainConfig(
      stepKm: n('passo_km', d.stepKm, 2, 20),
      untilKm: n('ate_km', d.untilKm, 5, 60),
      sideKm: n('lado_km', d.sideKm, 0, 10),
      everyMin: n('intervalo_min', d.everyMin.toDouble(), 2, 30).round(),
      pauseMin: n('pausa_min', d.pauseMin.toDouble(), 5, 120).round(),
      strongOneModel: b('forte_um_modelo', d.strongOneModel),
      warnHere: b('avisar_na_regiao', d.warnHere),
      models: models,
    );
  }
}

/// Nível de chuva pelo código do tempo atual (WMO). Garoa não conta.
RainLevel codeRain(int c) {
  if (c >= 95) return RainLevel.storm;
  if (c == 65 || c == 67 || c == 82) return RainLevel.heavy;
  if (c == 63 || c == 66 || c == 81) return RainLevel.moderate;
  if (c == 61 || c == 80) return RainLevel.light;
  return RainLevel.none;
}

/// Chuva num ponto ([mmPer15minByModel]: maior chuva prevista por modelo nos
/// próximos 15–30 min). Fraca/moderada: só quando pelo menos 2 modelos
/// concordam (o nível do 2º mais forte). Forte/tempestade: basta um modelo
/// ([strongOneModel], 20/12: pancada de verão escapava do consenso). O código
/// do tempo atual também conta.
RainLevel rainConsensus(int weatherCode, List<double> mmPer15minByModel,
    {bool strongOneModel = true}) {
  final levels = [
    for (final mm in mmPer15minByModel)
      // O código do tempo (WMO) só decide a trovoada; a quantidade decide o resto.
      rainLevel(weatherCode >= 95 ? weatherCode : 0, mm),
  ]..sort((a, b) => b.index.compareTo(a.index));
  var r = RainLevel.none;
  if (levels.isNotEmpty) {
    if (strongOneModel && levels.first.index >= RainLevel.heavy.index) {
      r = levels.first;
    } else if (levels.length >= 2) {
      r = levels[1];
    } else if (levels.length == 1) {
      r = levels.first;
    }
  }
  final c = codeRain(weatherCode);
  return c.index > r.index ? c : r;
}

/// O que avisar, dado o nível em cada ponto ([levels][0] = onde o piloto
/// está): a primeira chuva à frente MAIS FORTE que a de agora (índice > 0),
/// ou a chuva onde ele está (índice 0). null = nada a avisar.
(RainLevel, int)? rainToAlert(List<RainLevel> levels) {
  if (levels.isEmpty) return null;
  final here = levels.first;
  for (var i = 1; i < levels.length; i++) {
    if (levels[i].index > here.index) return (levels[i], i);
  }
  if (here != RainLevel.none) return (here, 0);
  return null;
}

/// Decide o aviso desta consulta. [prevHere]: chuva onde o piloto estava na
/// consulta anterior; [paused]: ainda na pausa do último aviso, que foi de
/// nível [lastLevel]. Chuva à frente calada pela pausa não esconde mais a que
/// começou AQUI (31/12: esse aviso se perdia).
(RainLevel, int)? pickRainAlert(List<RainLevel> levels,
    {required RainLevel prevHere,
    required bool paused,
    required RainLevel lastLevel,
    bool warnHere = true}) {
  final a = rainToAlert(levels);
  if (a == null) return null;
  if (a.$2 > 0 && !(paused && a.$1.index <= lastLevel.index)) return a;
  final here = levels.first;
  return warnHere && here.index > prevHere.index ? (here, 0) : null;
}

/// Nome do nível para mostrar e falar.
String rainWord(RainLevel l) => switch (l) {
      RainLevel.storm => tr('Tempestade'),
      RainLevel.heavy => tr('Chuva forte'),
      RainLevel.moderate => tr('Chuva'),
      RainLevel.light => tr('Chuva fraca'),
      RainLevel.none => '',
    };

/// "Chuva forte a aproximadamente 4 quilômetros à frente".
String rainSpeech(RainLevel l, double meters) {
  final km = (meters / 1000).round();
  return tr('{0} a aproximadamente {1} à frente', [rainWord(l), km <= 1 ? tr('um quilômetro') : tr('{0} quilômetros', [km])]);
}

/// "Atenção: chuva forte na sua região".
String rainHereSpeech(RainLevel l) =>
    tr('Atenção: {0} na sua região', [rainWord(l).toLowerCase()]);
