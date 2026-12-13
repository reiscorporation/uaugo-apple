// ============================================================================
// background_frames.dart — Telas do app andando com o iPhone bloqueado
//
// O que faz: 13/12 (Ricardo): com o iPhone bloqueado e o CarPlay conectado,
//   o iOS para de pedir quadros ao Flutter. Sem quadros, nada que dependa da
//   árvore de widgets anda: fechar o mapa, a tela inicial receber o destino,
//   abrir a prévia e o mapa de novo. O destino escolhido no carro só virava
//   rota quando o celular era desbloqueado. Aqui o próprio app desenha os
//   quadros (até 10 por segundo, só quando alguém pediu um) enquanto o
//   celular está fora da frente com o carro conectado.
// Quem usa: main.dart (cria a ligação antes de tudo e avisa do carro).
// ============================================================================

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Ligação do Flutter que sabe desenhar sozinha com o celular bloqueado.
class UauBinding extends WidgetsFlutterBinding {
  /// A ligação em uso (criada no começo do main).
  static UauBinding get instance => _instance!;
  static UauBinding? _instance;

  /// Cria a ligação (uma vez, antes do WidgetsFlutterBinding.ensureInitialized).
  static UauBinding ensureInitialized() => _instance ??= UauBinding._();

  UauBinding._();

  /// Alguém pediu um quadro desde o último desenhado.
  bool _frameWanted = false;

  /// Quadro desenhado por este arquivo (não pelo sistema).
  bool _manual = false;

  /// Último quadro pedido pelo próprio sistema.
  final Stopwatch _sinceSystemFrame = Stopwatch()..start();

  Timer? _pump;
  final Stopwatch _clock = Stopwatch();
  Duration _base = Duration.zero;
  bool _car = false;

  /// Carro (CarPlay) conectado: liga ou desliga os quadros próprios.
  set carConnected(bool v) {
    _car = v;
    _update();
  }

  @override
  void scheduleFrame() {
    _frameWanted = true;
    super.scheduleFrame();
  }

  @override
  void scheduleForcedFrame() {
    _frameWanted = true;
    super.scheduleForcedFrame();
  }

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    _frameWanted = false;
    if (!_manual) _sinceSystemFrame.reset();
    super.handleBeginFrame(rawTimeStamp);
  }

  @override
  void handleAppLifecycleStateChanged(AppLifecycleState state) {
    super.handleAppLifecycleStateChanged(state);
    _update();
  }

  void _update() {
    // Só no iPhone: o Android Auto não teve esse problema relatado.
    final on = Platform.isIOS &&
        _car &&
        lifecycleState != null &&
        lifecycleState != AppLifecycleState.resumed;
    if (on == (_pump != null)) return;
    if (on) {
      _base = currentSystemFrameTimeStamp;
      _clock
        ..reset()
        ..start();
      _pump = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    } else {
      _pump?.cancel();
      _pump = null;
      _clock.stop();
      // O próximo quadro do sistema continua o tempo das animações sem saltos.
      resetEpoch();
    }
  }

  void _tick() {
    if (!_frameWanted || schedulerPhase != SchedulerPhase.idle) return;
    // O sistema ainda está desenhando (tela acesa): deixa com ele.
    if (_sinceSystemFrame.elapsedMilliseconds < 400) return;
    _manual = true;
    try {
      handleBeginFrame(_base + _clock.elapsed);
    } catch (e, s) {
      _report(e, s);
    }
    _manual = false;
    // Como o sistema faz: as microtarefas rodam entre o começo e o desenho.
    Timer.run(() {
      if (schedulerPhase != SchedulerPhase.midFrameMicrotasks) return;
      try {
        handleDrawFrame();
      } catch (e, s) {
        _report(e, s);
      }
    });
  }

  void _report(Object e, StackTrace s) => FlutterError.reportError(
      FlutterErrorDetails(exception: e, stack: s, library: 'background_frames'));
}
