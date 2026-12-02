// ============================================================================
// app_icon_service.dart — Ícone do app (normal ou sazonal)
//
// O que faz: Troca o ícone do UauGo na tela inicial entre o normal e os de
//   Natal, Páscoa e Sexta-feira Santa, e sugere (uma vez por época) o ícone
//   da data. Nunca troca sozinho: a pessoa escolhe.
// Quem usa: Configurações (Ícone do app) e a tela inicial (sugestão).
// Onde mexer: desenhos em scripts/gerar-icones-sazonais.py; Android em
//   AndroidManifest.xml (activity-alias) + MainActivity.kt; iPhone em
//   AppDelegate.swift + Assets.xcassets (IconNatal...). Canal "uaugo/icon".
// ============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/i18n.dart';

/// Os ícones que o app tem (o nome nativo é o do alias/conjunto de ícones).
enum AppIconChoice {
  normal('IconNormal', 'Normal', 'assets/branding/sazonais/normal.png'),
  natal('IconNatal', 'Natal', 'assets/branding/sazonais/natal.png'),
  pascoa('IconPascoa', 'Páscoa', 'assets/branding/sazonais/pascoa.png'),
  sextaSanta('IconSextaSanta', 'Sexta-feira Santa', 'assets/branding/sazonais/sexta_santa.png');

  const AppIconChoice(this.native, this._label, this.preview);
  final String native;
  final String _label;
  final String preview;
  String get label => tr(_label);
}

/// Domingo de Páscoa do ano (cálculo gregoriano "anônimo").
DateTime easterSunday(int y) {
  final a = y % 19, b = y ~/ 100, c = y % 100, d = b ~/ 4, e = b % 4;
  final f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4, k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31;
  final day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime(y, month, day);
}

/// Ícone da época para o dia [now]: Natal de 1º a 26/12; Sexta-feira Santa
/// no próprio dia; Páscoa na Semana Santa (fora a sexta) até a segunda depois.
AppIconChoice seasonalIcon(DateTime now) {
  final day = DateTime(now.year, now.month, now.day);
  if (day.month == 12 && day.day <= 26) return AppIconChoice.natal;
  final easter = easterSunday(day.year);
  final diff = day.difference(easter).inDays;
  if (diff == -2) return AppIconChoice.sextaSanta;
  if (diff >= -7 && diff <= 1) return AppIconChoice.pascoa;
  return AppIconChoice.normal;
}

class AppIconService {
  AppIconService._();
  static const _ch = MethodChannel('uaugo/icon');

  static Future<AppIconChoice> current() async {
    try {
      final n = await _ch.invokeMethod<String>('get');
      return AppIconChoice.values.firstWhere((c) => c.native == n,
          orElse: () => AppIconChoice.normal);
    } catch (_) {
      return AppIconChoice.normal;
    }
  }

  static Future<bool> set(AppIconChoice c) async {
    try {
      return await _ch.invokeMethod<bool>('set', {'name': c.native}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Uma vez por época (e por ano): sugere o ícone da data, ou a volta ao
  /// normal quando a época acabou e o sazonal ainda está na tela inicial.
  static Future<void> maybeSuggest(BuildContext context) async {
    final want = seasonalIcon(DateTime.now());
    final now = await current();
    if (want == now) return;
    if (want == AppIconChoice.normal && now == AppIconChoice.normal) return;
    final key = '${DateTime.now().year}-${want.name}-${now.name}';
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString('iconSuggested') == key) return;
    await prefs.setString('iconSuggested', key);
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Image.asset(want.preview, width: 96, height: 96)),
          const SizedBox(height: 16),
          Text(
              want == AppIconChoice.normal
                  ? tr('A época acabou. Voltar ao ícone normal do UauGo?')
                  : tr('Que tal o ícone de {0} na sua tela inicial?', [want.label]),
              textAlign: TextAlign.center),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Agora não'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Trocar'))),
        ],
      ),
    );
    if (ok == true) await set(want);
  }

  /// Escolha do ícone (Configurações).
  static Future<void> pick(BuildContext context) async {
    final now = await current();
    if (!context.mounted) return;
    final c = await showModalBottomSheet<AppIconChoice>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Ícone do app'), style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 16),
            Wrap(spacing: 16, runSpacing: 16, alignment: WrapAlignment.center, children: [
              for (final c in AppIconChoice.values)
                InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.pop(ctx, c),
                  child: SizedBox(
                    width: 84,
                    child: Column(children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: c == now ? const Color(0xFFFF7A1A) : Colors.transparent,
                              width: 3),
                        ),
                        child: ClipRRect(
                            borderRadius: BorderRadius.circular(17),
                            child: Image.asset(c.preview, width: 64, height: 64)),
                      ),
                      const SizedBox(height: 6),
                      Text(c.label, textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12)),
                    ]),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (c == null || c == now) return;
    await set(c);
  }
}
