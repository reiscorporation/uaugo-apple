// ============================================================================
// open_status.dart — "Aberto agora" / "Fechado" dos lugares (28/11)
//
// O que faz: Guarda o que o Google informa do horário de um estabelecimento
//   (aberto agora? e quando abre ou fecha) e monta o texto da tela e da voz.
// Quem usa: a busca "Para onde?", o "procurar no caminho" (tela, voz,
//   Android Auto e CarPlay) e a busca do carro.
// Onde mexer: os dados vêm do servidor (functions/maps.js: "find" e "open").
// ============================================================================

import '../l10n/i18n.dart';

/// Situação do lugar agora, como o Google informa. [open] null = o Google
/// não tem o horário (não mostra nada).
class OpenStatus {
  final bool? open;

  /// Quando fecha (se aberto) ou abre (se fechado); null = não informado
  /// (aberto sem hora para fechar = 24 horas).
  final DateTime? next;
  const OpenStatus(this.open, [this.next]);

  static const unknown = OpenStatus(null);

  /// Do servidor: {"open": true|false|null, "next": "2026-11-28T22:00:00Z"}.
  factory OpenStatus.fromJson(Object? j) {
    if (j is! Map) return unknown;
    final o = j['open'];
    final n = j['next'];
    return OpenStatus(o is bool ? o : null,
        n is String ? DateTime.tryParse(n)?.toLocal() : null);
  }

  bool get known => open != null;
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// "às 22:00", "amanhã às 08:00" ou "segunda às 08:00".
String _when(DateTime t, DateTime now) {
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = day.difference(today).inDays;
  if (diff <= 0) return tr('às {0}', [_hhmm(t)]);
  if (diff == 1) return tr('amanhã às {0}', [_hhmm(t)]);
  const days = ['segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado', 'domingo'];
  return tr('{0} às {1}', [tr(days[t.weekday - 1]), _hhmm(t)]);
}

/// Texto da tela: "Aberto agora · fecha às 22:00", "Fechado · abre amanhã
/// às 08:00", "Aberto 24 horas". Vazio se o Google não informou.
String openLabel(OpenStatus s, {DateTime? now}) {
  if (s.open == null) return '';
  final n = now ?? DateTime.now();
  final t = s.next;
  if (s.open!) {
    if (t == null) return tr('Aberto 24 horas');
    return '${tr('Aberto agora')} · ${tr('fecha {0}', [_when(t, n)])}';
  }
  if (t == null) return tr('Fechado agora');
  return '${tr('Fechado')} · ${tr('abre {0}', [_when(t, n)])}';
}

/// Texto falado: "aberto agora" / "fechado agora, abre às 18:00".
String openSpoken(OpenStatus s, {DateTime? now}) {
  if (s.open == null) return '';
  if (s.open!) return tr('aberto agora');
  final t = s.next;
  if (t == null) return tr('fechado agora');
  return tr('fechado agora, abre {0}', [_when(t, now ?? DateTime.now())]);
}
