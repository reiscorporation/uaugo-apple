// ============================================================================
// coverage.dart — Onde o UauGo traça rotas
//
// O que faz: diz se um ponto está na área do motor de rotas (América do Sul,
//   o mapa da VPS) e se está no Brasil (onde há radares, pedágios e a voz
//   feita para o país). Fora da América do Sul o app não traça rota e avisa
//   no celular e no carro (exigência da revisão da Play, 19/12: "rota
//   insegura/incompleta" no Android Auto fora da área do motor).
// Quem usa: TripPreviewSheet (prévia da rota).
// Onde mexer: os contornos são grosseiros de propósito (alguns km de folga
//   nas fronteiras). O do Brasil só decide um aviso, nunca bloqueia rota.
// ============================================================================

/// O ponto está na área do motor de rotas (América do Sul)?
bool inRouteCoverage(double lat, double lng) {
  if (lat < -56.5 || lat > 12.8 || lng < -82 || lng > -34) return false;
  // Panamá e Costa Rica ficam dentro do retângulo, mas fora do mapa.
  if (lng < -77.2 && lat > 7.0) return false;
  return true;
}

/// O ponto está no Brasil? Contorno simplificado (lat, lng): pelo mar com
/// folga, pelas fronteiras secas passando pelas cidades da divisa.
bool inBrazil(double lat, double lng) {
  if (lat < -34.5 || lat > 5.6 || lng < -74.2 || lng > -28.0) return false;
  return _inside(lat, lng, _brasil);
}

const _brasil = <(double, double)>[
  // Litoral (pelo mar), do Amapá ao Chuí.
  (4.6, -51.4), (2.0, -48.0), (-0.5, -43.0), (-2.0, -38.0), (-4.5, -34.6),
  (-8.0, -34.0), (-13.0, -37.8), (-18.5, -38.5), (-23.3, -40.0),
  (-25.5, -47.5), (-29.5, -48.8), (-33.9, -53.0),
  // Uruguai.
  (-33.75, -53.5), (-32.6, -53.3), (-31.9, -54.2), (-30.9, -55.55),
  (-30.4, -56.45), (-30.2, -57.6),
  // Argentina (rio Uruguai, Iguaçu).
  (-29.75, -57.1), (-29.1, -56.55), (-28.65, -56.0), (-27.9, -55.1),
  (-27.15, -53.75), (-26.25, -53.65), (-25.6, -54.6),
  // Paraguai.
  (-24.05, -54.3), (-23.9, -55.4), (-22.55, -55.75), (-22.1, -56.5),
  (-21.7, -57.9), (-20.2, -58.15),
  // Bolívia.
  (-19.0, -57.7), (-17.6, -58.4), (-16.3, -58.4), (-15.3, -60.25),
  (-13.7, -60.9), (-12.5, -63.4), (-11.9, -65.0), (-10.8, -65.35),
  (-9.7, -65.4), (-10.3, -67.2), (-11.0, -68.75), (-10.95, -69.6),
  // Peru.
  (-9.4, -72.6), (-7.5, -74.0), (-5.0, -72.9), (-4.2, -69.95),
  // Colômbia.
  (-1.2, -69.4), (1.1, -69.8), (1.2, -66.85),
  // Venezuela.
  (0.8, -66.0), (2.2, -63.4), (4.0, -62.8), (4.5, -61.0), (5.2, -60.7),
  // Guiana, Suriname, Guiana Francesa.
  (3.4, -59.8), (1.3, -58.8), (2.0, -56.5), (2.3, -54.6), (3.85, -51.8),
];

/// Ponto dentro do polígono (raio cruzando as arestas).
bool _inside(double lat, double lng, List<(double, double)> poly) {
  var inside = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final (yi, xi) = poly[i];
    final (yj, xj) = poly[j];
    if ((yi > lat) != (yj > lat) &&
        lng < (xj - xi) * (lat - yi) / (yj - yi) + xi) {
      inside = !inside;
    }
  }
  return inside;
}
