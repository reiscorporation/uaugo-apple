// ============================================================================
// offline_screen.dart — "Usar sem internet": baixar e apagar estados
//
// O que faz: Mostra os estados com o tamanho de cada um; a pessoa decide quais
//   baixar (mapa, rotas, limites, lombadas e postos) e apaga quando quiser.
// Quem usa: Configurações → Usar sem internet.
// Onde mexer: downloads em services/offline_download_service.dart.
// ============================================================================

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/i18n.dart';
import '../logic/offline_coverage.dart' show offlineStateName;
import '../services/offline_download_service.dart';
import '../services/offline_map_store.dart';

String offlineSize(int bytes) {
  final mb = bytes / (1024 * 1024);
  return mb >= 1024
      ? '${(mb / 1024).toStringAsFixed(1).replaceAll('.', I18n.isEn ? '.' : ',')} GB'
      : '${mb.ceil()} MB';
}

class OfflineScreen extends StatefulWidget {
  const OfflineScreen({super.key});

  @override
  State<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends State<OfflineScreen> {
  final _dl = OfflineDownloadService.instance;
  OfflineMapStore? _store;
  List<OfflinePack> _packs = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _dl.error.addListener(_showError);
    _init();
  }

  @override
  void dispose() {
    _dl.error.removeListener(_showError);
    super.dispose();
  }

  /// O aviso no topo pode estar fora da vista: mostra embaixo também.
  void _showError() {
    final e = _dl.error.value;
    if (e == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(_errorText(e)), duration: const Duration(seconds: 8)));
  }

  Future<void> _init() async {
    setState(() => _loading = true);
    final store = await OfflineMapStore.instance();
    var packs = const <OfflinePack>[];
    try {
      packs = await _dl.available();
    } catch (e) {
      debugPrint('Offline: sem a lista ($e)');
    }
    if (!mounted) return;
    setState(() {
      _store = store;
      _packs = packs;
      _loading = false;
    });
    if (packs.isNotEmpty) unawaited(_dl.topUpSearch());
  }

  Future<bool> _ask(String title, String text, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancelar'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _download(OfflinePack p) async {
    // Mapas de datas diferentes não se emendam na divisa: os estados já
    // baixados e desatualizados vão junto.
    final old = [
      for (final o in _packs)
        if (o.uf != p.uf &&
            (_store?.states[o.uf]?.version ?? o.version) != o.version) o
    ];
    final bytes = [p, ...old].fold(0, (a, o) => a + o.bytes);
    final text = tr('Vai ocupar {0} do seu aparelho. De preferência, use o Wi-Fi e deixe o app aberto até terminar.',
        [offlineSize(bytes)]);
    final also = old.isEmpty
        ? ''
        : '\n\n${tr('Também serão atualizados: {0}. Assim a rota passa de um estado para o outro.', [
                old.map((o) => offlineStateName(o.uf)).join(', ')
              ])}';
    if (await _ask(tr('Baixar {0}?', [offlineStateName(p.uf)]), '$text$also',
        tr('Baixar'))) {
      _dl.download([p.uf, ...old.map((o) => o.uf)]);
    }
  }

  Future<void> _remove(String uf) async {
    if (await _ask(
        tr('Apagar {0}?', [offlineStateName(uf)]),
        tr('Sem internet, o app deixa de mostrar o mapa e calcular rotas neste estado. Você pode baixar de novo quando quiser.'),
        tr('Apagar'))) {
      await _dl.remove(uf);
    }
  }

  String _errorText((String, OfflineError) e) => switch (e.$2) {
        OfflineError.network => tr(
            'A conexão caiu ao baixar {0}. Toque de novo para continuar de onde parou.',
            [offlineStateName(e.$1)]),
        OfflineError.space => tr(
            'Não foi possível gravar {0}. Confira se há espaço livre no aparelho.',
            [offlineStateName(e.$1)]),
        OfflineError.damaged => tr(
            'O arquivo de {0} veio com defeito. Tente baixar de novo.',
            [offlineStateName(e.$1)]),
      };

  @override
  Widget build(BuildContext context) {
    final store = _store;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Usar sem internet'))),
      body: SafeArea(
        top: false,
        child: _loading || store == null
            ? const Center(child: CircularProgressIndicator())
            : ListenableBuilder(
                listenable: Listenable.merge(
                    [store.changed, _dl.current, _dl.queue, _dl.error]),
                builder: (context, _) => _list(store)),
      ),
    );
  }

  Widget _list(OfflineMapStore store) {
    final mine = store.states;
    final byUf = {for (final p in _packs) p.uf: p};
    final used = mine.values.fold(0, (a, s) => a + s.bytes);
    final err = _dl.error.value;
    Widget title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium));
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(tr(
            'Baixe os estados por onde vai passar. Sem internet, o app mostra o mapa e calcula a rota no próprio aparelho, dentro dos estados baixados. Com internet, nada muda.\n\nSem internet não há trânsito nem busca de endereços: use os favoritos, os recentes ou toque no mapa.')),
      ),
      if (err != null)
        ListTile(
          leading: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
          title: Text(_errorText(err)),
        ),
      if (mine.isNotEmpty) ...[
        title(tr('No aparelho: {0}', [offlineSize(used)])),
        for (final s in mine.values.toList()..sort((a, b) => a.uf.compareTo(b.uf)))
          _tile(s.uf, byUf[s.uf], s),
      ],
      title(tr('Estados disponíveis')),
      if (_packs.isEmpty)
        ListTile(
          leading: const Icon(Icons.cloud_off),
          title: Text(tr('Sem internet para ver a lista de estados.')),
          trailing: TextButton(onPressed: _init, child: Text(tr('Tentar de novo'))),
        ),
      for (final p in _packs)
        if (!mine.containsKey(p.uf)) _tile(p.uf, p, null),
    ]);
  }

  Widget _tile(String uf, OfflinePack? p, OfflineState? s) {
    final name = Text(offlineStateName(uf));
    if (_dl.current.value == uf) {
      return ListTile(
        title: name,
        subtitle: ValueListenableBuilder(
          valueListenable: _dl.progress,
          builder: (_, v, __) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 6),
            LinearProgressIndicator(value: v >= 1 ? null : v),
            const SizedBox(height: 4),
            Text(v >= 1
                ? tr('Preparando...')
                : tr('Baixando: {0}%', [(v * 100).floor()])),
          ]),
        ),
        trailing: IconButton(
            icon: const Icon(Icons.close),
            tooltip: tr('Cancelar'),
            onPressed: _dl.cancel),
      );
    }
    if (_dl.queue.value.contains(uf)) {
      return ListTile(
          title: name,
          subtitle: Text(tr('Na fila')),
          trailing: const Icon(Icons.schedule));
    }
    final old = s != null && p != null && p.version != s.version;
    return ListTile(
      title: name,
      subtitle: Text(old
          ? tr('Há um mapa mais novo ({0})', [offlineSize(p.bytes)])
          : offlineSize(s?.bytes ?? p!.bytes)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (p != null && (s == null || old))
          IconButton(
              icon: Icon(old ? Icons.update : Icons.download),
              tooltip: old ? tr('Atualizar') : tr('Baixar'),
              onPressed: () => _download(p)),
        if (s != null)
          IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: tr('Apagar'),
              onPressed: () => _remove(uf)),
      ]),
    );
  }
}
