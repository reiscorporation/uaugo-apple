// ============================================================================
// siri_service.dart — Pedidos da Siri (iPhone e CarPlay)
//
// O que faz: Recebe do iOS (UauGoIntents.swift, canal "uaugo/siri") o que o
//   usuário pediu à Siri e faz como se tivesse falado "UauGo, ..." ao app:
//     navigate:<destino>  → "Navegar até X com o UauGo"
//     saved:casa|trabalho → "Ir para casa com o UauGo"
//     find:<categoria>    → "Procurar posto no UauGo" (no caminho)
//     alert:<tipo>        → "Marcar radar no UauGo"
//   "Quanto falta" é respondido pelo próprio Swift (estado do modo carro).
// Quem usa: main.dart (init).
// Onde mexer: Frases da Siri: ios/Runner/UauGoIntents.swift.
// ============================================================================

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/i18n.dart';
import '../logic/find_places.dart';
import '../logic/voice_commands.dart';
import '../models/hazard.dart';
import 'saved_places_service.dart';
import 'shared_place_service.dart';
import 'voice_command_service.dart';
import 'voice_service.dart';

class SiriService {
  SiriService._();

  static const _ch = MethodChannel('uaugo/siri');

  /// Liga o canal e pega o pedido que abriu o app (se houver).
  static void init() {
    if (kIsWeb || !Platform.isIOS) return;
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'action') await handle(c.arguments as String);
    });
    _ch.invokeMethod<List<Object?>>('initial').then((l) async {
      for (final a in l ?? const <Object?>[]) {
        if (a is String) await handle(a);
      }
    }, onError: (_) {});
  }

  /// Faz o pedido. Com o mapa aberto, vai como comando de voz (mesmas regras:
  /// expedição, simulação, conta); senão, pela tela inicial.
  @visibleForTesting
  static Future<void> handle(String a) async {
    final i = a.indexOf(':');
    if (i <= 0) return;
    final kind = a.substring(0, i), arg = a.substring(i + 1).trim();
    final cmd = VoiceCommandService.instance;
    debugPrint('Siri: $kind "$arg" (mapa aberto: ${cmd.mapOpen})');
    switch (kind) {
      case 'navigate' when arg.isNotEmpty:
        if (cmd.mapOpen) {
          cmd.inject(GoToCommand(text: arg));
        } else {
          SharedPlaceService.instance
            ..fromVoice = true
            ..pending.value = arg;
        }
      case 'saved':
        final key = arg == savedWork ? savedWork : savedHome;
        if (cmd.mapOpen) {
          cmd.inject(GoToCommand(saved: key));
          return;
        }
        await SavedPlacesService.instance.load();
        final p = SavedPlacesService.instance.get(key);
        if (p == null) {
          VoiceService.instance.reply(tr('Você ainda não salvou {0}. Salve na tela inicial.',
              [key == savedHome ? tr('casa') : tr('o trabalho')]));
          return;
        }
        SharedPlaceService.instance
          ..fromVoice = true
          ..pending.value = 'geo:${p.lat},${p.lng}?q=${p.lat},${p.lng}'
              '(${Uri.encodeComponent(p.name)})';
      case 'find':
        final cat = FindCategory.values.where((c) => c.name == arg).firstOrNull;
        if (cmd.mapOpen) {
          cmd.inject(FindCommand(cat));
        } else if (cat != null) {
          // Sem rota aberta: o "Para onde?" já abre com os mais perto.
          SharedPlaceService.instance.pending.value = cat.spoken;
        }
      case 'alert':
        final t = HazardType.fromName(arg);
        if (t == null) return;
        if (cmd.mapOpen) {
          cmd.inject(ReportCommand(t));
        } else {
          VoiceService.instance
              .reply(tr('Para marcar alertas, abra o mapa ou a navegação no UauGo.'));
        }
    }
  }
}
