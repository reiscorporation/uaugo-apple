// ============================================================================
// share_pending_sheet.dart — Mensagem da viagem pronta para enviar
//
// O que faz: Mostra, no celular, um botão de WhatsApp e um de SMS para cada
//   contato por telefone, com o texto já escrito. Quem envia é a pessoa.
// Quem usa: MapScreen, depois de compartilhar (pelo carro ou pelo celular).
// ============================================================================

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/i18n.dart';
import '../services/companion_service.dart';
import 'safe_sheet.dart';

Future<void> showPendingShare(BuildContext context, PendingShare s) {
  Future<void> open(Uri u) async {
    var ok = false;
    try {
      ok = await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) SharePlus.instance.share(ShareParams(text: s.text));
  }

  final body = Uri.encodeComponent(s.text);
  final sep = Platform.isIOS ? '&' : '?';
  return showSafeSheet<void>(
    context: context,
    builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
      ListTile(
        leading: const Icon(Icons.outgoing_mail, size: 32),
        title: Text(tr('Mensagem da viagem pronta'),
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(tr('Escolha por onde mandar e toque em Enviar.')),
      ),
      for (final c in s.to)
        ListTile(
          title: Text(c.name),
          subtitle: Text('+${c.phone}'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'WhatsApp',
              icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
              onPressed: () => open(Uri.parse('https://wa.me/${c.phone}?text=$body')),
            ),
            IconButton(
              tooltip: 'SMS',
              icon: const Icon(Icons.sms_outlined),
              onPressed: () => open(Uri.parse('sms:+${c.phone}${sep}body=$body')),
            ),
          ]),
        ),
      ListTile(
        leading: const Icon(Icons.share),
        title: Text(tr('Outra pessoa ou outro app')),
        onTap: () => SharePlus.instance.share(ShareParams(text: s.text)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('Pronto'))),
        ),
      ),
    ]),
  );
}
