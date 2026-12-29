// ============================================================================
// share_trip_screen.dart — Quem recebe a viagem compartilhada
//
// O que faz: Cadastro feito uma vez, parado: convidar quem tem o UauGo,
//   aceitar um convite, contatos por telefone e parar de acompanhar alguém.
// Quem usa: Configurações → "Compartilhar viagem" e o link do convite
//   (uaugo://acompanhar?c=CODIGO, HomeScreen).
// ============================================================================

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/i18n.dart';
import '../services/auth_service.dart';
import '../services/companion_service.dart';
import '../services/emergency_service.dart';
import '../services/notification_service.dart';
import 'login_screen.dart' show requireAccount;

class ShareTripScreen extends StatefulWidget {
  const ShareTripScreen({super.key, this.inviteCode});

  /// Convite recebido por link: já abre a confirmação.
  final String? inviteCode;

  @override
  State<ShareTripScreen> createState() => _ShareTripScreenState();
}

class _ShareTripScreenState extends State<ShareTripScreen> {
  final _svc = CompanionService.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _svc.load();
      if (!AuthService.isAnonymous) await _svc.refresh().catchError((_) {});
      final c = widget.inviteCode;
      if (c != null && mounted) await _accept(c);
    });
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// Conta e nome (o que a outra pessoa vê); null = desistiu.
  Future<String?> _ready() async {
    if (!await requireAccount(context,
        tr('Para avisar ou acompanhar pessoas no UauGo, entre com sua conta.'))) {
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    final saved = (prefs.getString('userName') ?? '').trim();
    if (saved.isNotEmpty) return saved;
    if (!mounted) return null;
    final name = await _ask(tr('Seu nome'), tr('Como a outra pessoa vai ver você'));
    if (name == null) return null;
    await prefs.setString('userName', name);
    return name;
  }

  Future<String?> _ask(String title, String hint, {String text = '', bool code = false}) async {
    final c = TextEditingController(text: text);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: code ? 9 : 60,
          textCapitalization:
              code ? TextCapitalization.characters : TextCapitalization.words,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('Continuar'))),
        ],
      ),
    );
    return r == null || r.isEmpty ? null : r;
  }

  Future<void> _run(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } on FirebaseFunctionsException catch (e) {
      // Sem internet o Firebase responde "internal"/"unavailable", sem texto útil.
      const semTexto = {'internal', 'unavailable', 'deadline-exceeded', 'unknown'};
      _snack(semTexto.contains(e.code)
          ? tr('Não deu certo. Confira a internet e tente de novo.')
          : tr(e.message ?? 'Não deu certo. Confira a internet e tente de novo.'));
    } catch (_) {
      _snack(tr('Não deu certo. Confira a internet e tente de novo.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invite() async {
    final name = await _ready();
    if (name == null) return;
    await _run(() async {
      final code = await _svc.invite(name);
      await SharePlus.instance.share(ShareParams(
          text: tr('{0} quer avisar você quando sair de viagem. Abra no UauGo para aceitar: {1}',
              [name, 'https://helpaitechcomboio.web.app/acompanhar?c=$code'])));
    });
  }

  Future<void> _typeCode() async {
    final c = await _ask(tr('Código do convite'), 'ABCD-2345', code: true);
    if (c != null) await _accept(c);
  }

  Future<void> _accept(String code) async {
    final name = await _ready();
    if (name == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Aceitar o convite?')),
        content: Text(tr('Você vai receber um aviso quando essa pessoa compartilhar uma viagem. Dá para parar quando quiser. Ela não vê a sua localização.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Não'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Aceitar'))),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      final who = await _svc.accept(code, name);
      final uid = await AuthService.ensureSignedIn();
      await NotificationService.saveToken(uid); // sem isso o aviso não chega
      _snack(tr('Pronto! Você vai ser avisado das viagens de {0}.', [who]));
    });
  }

  Future<void> _remove(Companion c, String text) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c.name),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Remover'))),
        ],
      ),
    );
    if (ok == true) await _run(() => _svc.remove(c.uid));
  }

  Future<void> _addPhone() async {
    final name = TextEditingController(), phone = TextEditingController();
    final em = EmergencyService.instance;
    final country = em.contactCountry;
    final ddi = em.ddi(country);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(tr('Contato por telefone')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: tr('Nome (ex.: Ana)'))),
          TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                  labelText: tr('Celular com DDD'),
                  helperMaxLines: 2,
                  helperText: ddi.isEmpty
                      ? null
                      : tr('Sem o +, vale o código +{0}. De outro país: comece com +.', [ddi]))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Salvar'))),
        ],
      ),
    );
    if (ok != true) return;
    if (name.text.trim().isEmpty || !em.validPhone(phone.text, country)) {
      _snack(tr('Contato não salvo: informe o nome e o celular com DDD.'));
      return;
    }
    await _svc.setPhones([
      ..._svc.phones.value,
      (name: name.text.trim(), phone: em.international(phone.text, country)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(String t, String sub) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary)),
            Text(sub, style: theme.textTheme.bodySmall),
          ]),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Compartilhar viagem')),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4), child: LinearProgressIndicator())
            : null,
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_svc.people, _svc.following, _svc.phones]),
          builder: (_, __) => ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(tr('Cadastre aqui, parado, quem recebe suas viagens. Depois, no celular, no Android Auto ou no CarPlay, basta tocar em "Compartilhar viagem".')),
            ),
            section(tr('Com o UauGo'), tr('Recebem um aviso na hora, sem você mexer no celular.')),
            for (final c in _svc.people.value)
              ListTile(
                leading: const Icon(Icons.person),
                title: Text(c.name),
                trailing: IconButton(
                    tooltip: tr('Remover'),
                    icon: const Icon(Icons.close),
                    onPressed: () => _remove(c,
                        tr('Esta pessoa deixa de ser avisada das suas viagens, e você das dela.'))),
              ),
            ListTile(
                leading: const Icon(Icons.person_add_alt),
                title: Text(tr('Convidar pessoa')),
                subtitle: Text(tr('Envia um link; vale 7 dias e para uma pessoa')),
                onTap: _busy ? null : _invite),
            section(tr('Por telefone'),
                tr('A mensagem fica pronta no celular (WhatsApp ou SMS) e falta tocar em Enviar. Ficam só neste celular.')),
            for (final c in _svc.phones.value)
              ListTile(
                leading: const Icon(Icons.phone),
                title: Text(c.name),
                subtitle: Text('+${c.phone}'),
                trailing: IconButton(
                    tooltip: tr('Remover'),
                    icon: const Icon(Icons.close),
                    onPressed: () => _svc.setPhones(
                        [for (final x in _svc.phones.value) if (x != c) x])),
              ),
            ListTile(
                leading: const Icon(Icons.add),
                title: Text(tr('Adicionar telefone')),
                onTap: _addPhone),
            section(tr('Quem eu acompanho'), tr('Pessoas que avisam você quando viajam.')),
            for (final c in _svc.following.value)
              ListTile(
                leading: const Icon(Icons.visibility),
                title: Text(c.name),
                trailing: IconButton(
                    tooltip: tr('Remover'),
                    icon: const Icon(Icons.close),
                    onPressed: () => _remove(c,
                        tr('Você deixa de ser avisado das viagens desta pessoa, e ela das suas.'))),
              ),
            ListTile(
                leading: const Icon(Icons.pin),
                title: Text(tr('Tenho um código de convite')),
                onTap: _busy ? null : _typeCode),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}
