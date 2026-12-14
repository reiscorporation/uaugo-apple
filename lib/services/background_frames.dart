// ============================================================================
// background_frames.dart — Telas do app andando com o iPhone bloqueado
//
// O que faz: 13/12 (Ricardo): com o iPhone bloqueado e o CarPlay conectado,
//   o iOS para de pedir quadros ao Flutter. Sem quadros, nada que dependa da
//   árvore de widgets anda: fechar o mapa, a tela inicial receber o destino,
//   abrir a prévia e o mapa de novo. O destino escolhido no carro só virava
//   rota quando o celular era desbloqueado. Aqui o próprio app desenha os
//   quadros (até 4 por segundo, só quando alguém pediu um e o sistema não
//   desenhou) enquanto o carro está conectado.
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

  /// Desde quando o quadro pedido espera (o sistema desenha em ~16 ms; se
  /// passar de [_stall], o sistema parou de desenhar).
  final Stopwatch _wantedFor = Stopwatch();
  static const _stall = Duration(milliseconds: 300);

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
    _want();
    super.scheduleFrame();
  }

  @override
  void scheduleForcedFrame() {
    _want();
    super.scheduleForcedFrame();
  }

  void _want() {
    if (!_frameWanted) {
      _wantedFor
        ..reset()
        ..start();
    }
    _frameWanted = true;
  }

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    _frameWanted = false;
    _wantedFor.stop();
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
    // 15/12 (Ricardo: na 1.2.82 o CarPlay continuava sem rota com o iPhone
    // bloqueado): com a tela do carro ativa, o iOS trata o app como "na
    // frente" e o aviso de "saiu da tela" pode nunca chegar. Não depende
    // mais dele: com o carro conectado, o relógio fica ligado e só desenha
    // quando um quadro pedido espera mais de 300 ms (o sistema parou).
    final on = Platform.isIOS && _car;
    if (on == (_pump != null)) return;
    if (on) {
      _base = currentSystemFrameTimeStamp;
      _clock
        ..reset()
        ..start();
      // 4 quadros por segundo: basta para as telas andarem (abrir a prévia,
      // o mapa) sem pesar no CarPlay, que usa a mesma linha de execução.
      _pump = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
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
    // Pedido há pouco: o quadro do sistema ainda pode chegar.
    if (_wantedFor.elapsed < _stall) return;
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
