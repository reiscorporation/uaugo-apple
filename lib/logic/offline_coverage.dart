// ============================================================================
// offline_coverage.dart — Até onde dá para calcular rota sem internet (27/12)
//
// O que faz: Com os estados que a pessoa baixou, diz se a saída e o destino
//   estão cobertos e, num recálculo, até que ponto da rota já traçada dá para
//   chegar. Só regra pura (sem rede nem disco), para os testes.
// Quem usa: o cálculo no celular, que SÓ entra quando falta internet.
// Onde mexer: contornos em assets/data/estados.json (scripts/gerar-estados.py).
// ============================================================================

import 'emergency_config.dart' show CountryBorders;

enum OfflineReachKind {
  /// Saída e destino em estados baixados: rota completa.
  full,

  /// Destino fora: leva até o último ponto coberto da rota já traçada.
  partial,

  /// A posição atual não está em estado baixado.
  originOutside,

  /// Destino fora e sem rota traçada para seguir.
  destinationOutside,
}

class OfflineReach {
  const OfflineReach(this.kind, {this.target, this.missing});

  final OfflineReachKind kind;

  /// Até onde calcular (o destino, ou o último ponto coberto da rota).
  final (double, double)? target;

  /// Estado que falta baixar (null = fora dos estados conhecidos).
  final String? missing;

  bool get canRoute => target != null;
}

class OfflineCoverage {
  const OfflineCoverage(this.states, this.stored);

  final CountryBorders states;

  /// Estados com mapa e rotas no aparelho (UF).
  final Set<String> stored;

  /// Trecho mínimo que vale a pena: abaixo disto a rota até a divisa não
  /// ajuda (a pessoa já está praticamente nela).
  static const minPoints = 2;

  String? stateAt(double lat, double lng) => states.countryAt(lat, lng);

  bool covers(double lat, double lng) => stored.contains(stateAt(lat, lng));

  /// [route] = o que falta da rota já traçada, a partir da posição atual
  /// (vazio numa rota nova).
  OfflineReach reach((double, double) from, (double, double) to,
      {List<(double, double)> route = const []}) {
    final here = stateAt(from.$1, from.$2);
    if (!stored.contains(here)) {
      return OfflineReach(OfflineReachKind.originOutside, missing: here);
    }
    final dest = stateAt(to.$1, to.$2);
    if (stored.contains(dest)) {
      return OfflineReach(OfflineReachKind.full, target: to);
    }
    // Para no primeiro ponto fora: depois dele a rota pode até voltar para um
    // estado baixado, mas o meio do caminho não existe no aparelho.
    var n = 0;
    while (n < route.length && covers(route[n].$1, route[n].$2)) {
      n++;
    }
    if (n >= minPoints) {
      return OfflineReach(OfflineReachKind.partial,
          target: route[n - 1], missing: dest);
    }
    return OfflineReach(OfflineReachKind.destinationOutside, missing: dest);
  }
}

/// Nome por extenso dos estados baixáveis.
const _stateNames = {
  'AC': 'Acre', 'AL': 'Alagoas', 'AM': 'Amazonas', 'AP': 'Amapá', 'BA': 'Bahia',
  'CE': 'Ceará', 'DF': 'Distrito Federal', 'ES': 'Espírito Santo', 'GO': 'Goiás',
  'MA': 'Maranhão', 'MG': 'Minas Gerais', 'MS': 'Mato Grosso do Sul',
  'MT': 'Mato Grosso', 'PA': 'Pará', 'PB': 'Paraíba', 'PE': 'Pernambuco',
  'PI': 'Piauí', 'PR': 'Paraná', 'RJ': 'Rio de Janeiro',
  'RN': 'Rio Grande do Norte', 'RO': 'Rondônia', 'RR': 'Roraima',
  'RS': 'Rio Grande do Sul', 'SC': 'Santa Catarina', 'SE': 'Sergipe',
  'SP': 'São Paulo', 'TO': 'Tocantins',
};

String offlineStateName(String uf) => _stateNames[uf] ?? uf;
