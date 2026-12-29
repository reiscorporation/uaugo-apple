// ============================================================================
// trip_remaining.dart — Viagem sem as paradas já visitadas
//
// O que faz: Ao transformar a viagem em andamento num comboio ("Viajar
//   junto"), tira as paradas por onde já passou, somando os trechos delas no
//   seguinte. O traçado não muda. Sem isso o comboio mandaria voltar a elas.
// Quem usa: MapScreen. Testes: test/trip_remaining_test.dart.
// ============================================================================

import '../models/expedition.dart';
import 'package:comboio/logic/navigation.dart';
import '../models/trip.dart';

Trip withoutVisited(Trip t, Set<String> visited) {
  final out = <Stop>[];
  var dist = 0, dur = 0;
  final steps = <NavStep>[];
  for (var i = 0; i < t.stops.length; i++) {
    final s = t.stops[i];
    if (i > 0 && i < t.stops.length - 1 && visited.contains(s.id)) {
      dist += s.legDistanceM;
      dur += s.legDurationS;
      steps.addAll(s.steps);
      continue;
    }
    out.add(Stop(
      id: s.id,
      name: s.name,
      address: s.address,
      lat: s.lat,
      lng: s.lng,
      order: out.length,
      createdBy: s.createdBy,
      type: s.type,
      stayMin: s.stayMin,
      notes: s.notes,
      nextDayStart: s.nextDayStart,
      legDistanceM: s.legDistanceM + dist,
      legDurationS: s.legDurationS + dur,
      steps: [...steps, ...s.steps],
    ));
    dist = dur = 0;
    steps.clear();
  }
  return Trip(
      title: t.title,
      plan: t.plan,
      stops: out,
      typicalS: t.typicalS,
      riskCount: t.riskCount,
      hasToll: t.hasToll,
      summary: t.summary);
}
