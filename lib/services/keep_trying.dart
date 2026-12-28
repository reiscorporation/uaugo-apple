// ============================================================================
// keep_trying.dart — Tentar de novo até conseguir
//
// O que faz: repete uma tarefa (baixar radares, pedágios, limites...) com
//   intervalos crescentes até dar certo. 28/12 (Ricardo: "tem que funcionar
//   sempre"): antes, uma falha de internet ao abrir o mapa deixava a viagem
//   toda sem radar, pedágio ou lombada, sem ninguém saber.
// Quem usa: RadarService, TollService, PoiService, SpeedService.
// ============================================================================

import 'dart:async';

import 'package:flutter/foundation.dart';

final _running = <String>{};

/// Repete [task] até devolver true (erro conta como false). Uma por [name].
Future<void> keepTrying(
  String name,
  Future<bool> Function() task, {
  Duration first = const Duration(seconds: 10),
  Duration max = const Duration(minutes: 1),
}) async {
  if (!_running.add(name)) return;
  try {
    var wait = first;
    while (true) {
      try {
        if (await task()) return;
      } catch (e) {
        debugPrint('$name: nova tentativa em ${wait.inSeconds} s ($e)');
      }
      await Future<void>.delayed(wait);
      wait = wait * 2 > max ? max : wait * 2;
    }
  } finally {
    _running.remove(name);
  }
}
