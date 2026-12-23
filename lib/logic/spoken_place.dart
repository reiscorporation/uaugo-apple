// ============================================================================
// spoken_place.dart — Destino falado: qual resultado da busca é o pedido
//
// O que faz: Escolhe, entre os resultados (do mais perto para o mais longe), o
//   que tem o NOME dito. Antes valia o mais perto: pedir "RibeirãoShopping" ao
//   Gemini levava ao Shopping Santa Úrsula, a 300 m (23/12).
// Quem usa: HomeScreen._matchFor (destino falado, Gemini, Siri).
// ============================================================================

import 'alert_intent.dart' show normalizeSpoken;

String _compact(String s) => normalizeSpoken(s).replaceAll(' ', '');

/// Posição em [places] do lugar pedido em [query]. O mais perto que contém o
/// nome dito; até 3 km além dele, um com o nome exato ganha ("Ribeirão
/// Shopping" em vez de uma loja dentro dele). Longe não: "Hospital das
/// Clínicas" é o da cidade, não o de São Paulo. Nenhum com o nome: o mais perto.
int pickSpoken(String query, List<({String title, int? meters})> places) {
  final names = {_compact(query), _compact(query.split(',').first)}
    ..removeWhere((n) => n.length < 3);
  final near = places.indexWhere((p) => names.any(_compact(p.title).contains));
  if (near < 0) return 0;
  final from = places[near].meters;
  for (var i = near; i < places.length; i++) {
    final m = places[i].meters;
    if (i > near && (from == null || m == null || m - from > 3000)) continue;
    if (names.contains(_compact(places[i].title))) return i;
  }
  return near;
}
