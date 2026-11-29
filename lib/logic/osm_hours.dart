// ============================================================================
// osm_hours.dart — Horário de funcionamento do OpenStreetMap (29/11)
//
// O que faz: Entende o texto "opening_hours" do OpenStreetMap ("Mo-Fr
//   08:00-18:00; Sa 08:00-12:00", "24/7") e diz se o lugar está aberto
//   agora e quando abre/fecha. Grátis e sem internet (dados no nosso banco,
//   public/horarios/UF.json.gz), no lugar da consulta paga ao Google.
// Quem usa: OsmHoursService (busca "Para onde?" e a busca do carro).
// Onde mexer: só a parte comum do formato; o que não entende (meses,
//   feriados com data, "sunrise"...) devolve "não sei" e não mostra nada.
// ============================================================================

import 'open_status.dart';

const _days = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

/// Uma regra: dias da semana (0 = segunda) e faixas em minutos do dia
/// (fim pode passar de 1440: passa da meia-noite). Faixas vazias = fechado.
class _Rule {
  final Set<int> days;
  final List<(int, int)> spans;
  const _Rule(this.days, this.spans);
}

/// Dias: "Mo-Fr", "Sa,Su", "Mo-We,Fr". Null se não entender.
Set<int>? _parseDays(String s) {
  final out = <int>{};
  for (final part in s.split(',')) {
    final p = part.trim();
    if (p.isEmpty) return null;
    final r = p.split('-');
    if (r.length == 1) {
      final i = _days.indexOf(r[0]);
      if (i < 0) return null;
      out.add(i);
    } else if (r.length == 2) {
      final a = _days.indexOf(r[0]), b = _days.indexOf(r[1]);
      if (a < 0 || b < 0) return null;
      for (var i = a;; i = (i + 1) % 7) {
        out.add(i);
        if (i == b) break;
      }
    } else {
      return null;
    }
  }
  return out;
}

int? _min(String hhmm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), mi = int.parse(m[2]!);
  if (h > 48 || mi > 59) return null;
  return h * 60 + mi;
}

/// Faixas: "08:00-12:00,14:00-18:00", "off", "closed". Null se não entender.
List<(int, int)>? _parseSpans(String s) {
  final t = s.trim().toLowerCase();
  if (t == 'off' || t == 'closed') return const [];
  final out = <(int, int)>[];
  for (final part in t.split(',')) {
    final r = part.trim().replaceAll('+', '').split('-');
    if (r.length != 2) return null;
    final a = _min(r[0]), b0 = _min(r[1]);
    if (a == null || b0 == null) return null;
    final b = b0 <= a ? b0 + 1440 : b0; // passa da meia-noite
    out.add((a, b));
  }
  return out;
}

/// Regras do texto, na ordem (a de baixo vale sobre a de cima para os
/// mesmos dias, como no OpenStreetMap). Null se alguma parte não entender.
List<_Rule>? _parse(String text) {
  final t = text.trim();
  if (t == '24/7' || t == 'Mo-Su 00:00-24:00') {
    return [_Rule({0, 1, 2, 3, 4, 5, 6}, const [(0, 1440)])];
  }
  final rules = <_Rule>[];
  for (var raw in t.split(';')) {
    raw = raw.trim();
    if (raw.isEmpty) continue;
    // Feriados: "PH off", "PH 08:00-12:00" (ignorados: não sabemos o dia).
    if (raw.startsWith('PH')) continue;
    // "Mo-Fr,PH 08:00-12:00": tira o PH da lista de dias.
    raw = raw.replaceAll(RegExp(r',\s*PH\b'), '');
    final sp = raw.indexOf(' ');
    final head = sp < 0 ? raw : raw.substring(0, sp);
    Set<int> days;
    String rest;
    if (RegExp(r'^\d').hasMatch(head)) {
      days = {0, 1, 2, 3, 4, 5, 6}; // só horário: todos os dias
      rest = raw;
    } else {
      final d = _parseDays(head);
      if (d == null) return null;
      days = d;
      rest = sp < 0 ? '' : raw.substring(sp + 1);
    }
    if (rest.trim().isEmpty) {
      if (sp < 0 && raw == head) return null; // só dias, sem horário
    }
    final spans = _parseSpans(rest.replaceAll(' ', ''));
    if (spans == null) return null;
    rules.add(_Rule(days, spans));
  }
  return rules.isEmpty ? null : rules;
}

/// Faixas de cada dia da semana (0 = segunda), já com a regra que vale.
List<List<(int, int)>>? _week(String text) {
  final rules = _parse(text);
  if (rules == null) return null;
  final week = List<List<(int, int)>?>.filled(7, null);
  for (final r in rules) {
    for (final d in r.days) {
      week[d] = r.spans;
    }
  }
  return [for (final w in week) w ?? const []];
}

/// Aberto agora? E quando muda (fecha ou abre), olhando até 8 dias.
/// [OpenStatus.unknown] se não entender o texto.
OpenStatus osmOpenStatus(String text, {DateTime? now}) {
  final week = _week(text);
  if (week == null) return OpenStatus.unknown;
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  // Intervalos reais de ontem até daqui a 8 dias.
  final spans = <(DateTime, DateTime)>[];
  for (var k = -1; k <= 8; k++) {
    final day = DateTime(today.year, today.month, today.day + k);
    for (final (a, b) in week[day.weekday - 1]) {
      spans.add((day.add(Duration(minutes: a)), day.add(Duration(minutes: b))));
    }
  }
  if (spans.isEmpty) return const OpenStatus(false);
  spans.sort((x, y) => x.$1.compareTo(y.$1));
  // Junta os que se encostam (ex.: 18:00-24:00 e 00:00-02:00).
  final merged = <(DateTime, DateTime)>[];
  for (final s in spans) {
    if (merged.isNotEmpty && !s.$1.isAfter(merged.last.$2)) {
      final l = merged.removeLast();
      merged.add((l.$1, s.$2.isAfter(l.$2) ? s.$2 : l.$2));
    } else {
      merged.add(s);
    }
  }
  for (final (a, b) in merged) {
    if (!n.isBefore(a) && n.isBefore(b)) {
      // Aberto: sem fim nos próximos dias = 24 horas.
      return OpenStatus(true, b.difference(n).inDays >= 7 ? null : b);
    }
  }
  for (final (a, _) in merged) {
    if (a.isAfter(n)) return OpenStatus(false, a);
  }
  return const OpenStatus(false);
}
