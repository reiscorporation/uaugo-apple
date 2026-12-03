// ============================================================================
// na_rota_screen.dart — "Na rota": turismo, hospedagem, postos e restaurantes perto de um
// ponto (parada, destino ou onde o piloto está)
//
// O que faz: Três abas. Turismo: atrações no raio que o piloto escolhe (10 a 200 km), toque abre os
//   detalhes (foto e o básico) com "Ver mais". Hospedagem: hotéis da noite
//   escolhida, mais barato primeiro (página de hotéis do Google, que junta
//   Booking, Decolar, Hoteis.com...). Postos: famosos entre motociclistas
//   primeiro, com o preço da ANP quando acha.
// 30/11: Hospedagem passa a ser a lista da comunidade (hotéis, pousadas e
//   campings do OpenStreetMap) com o preço do Google quando acha o mesmo
//   hotel, mais atalho para o Airbnb; nova aba Restaurantes (mesma base, com
//   aberto/fechado pelo horário do mapa).
// Quem usa: MapScreen (opções da parada) e PlanScreen (roteiro).
// Mapa integrado (16/11), como na definição de rota: mapa em cima com os
//   lugares da aba aberta e a lista embaixo; tocar num lugar leva o mapa
//   até ele; tocar no nome do marcador abre as opções. A lista se
//   arrasta pela alça; o mapa mostra só o lugar escolhido ("ver todos os
//   pontos" mostra todos), para não poluir.
// ============================================================================

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/i18n.dart';
import '../logic/costs.dart';
import '../logic/na_rota.dart';
import '../logic/open_status.dart';
import '../logic/osm_hours.dart';
import '../models/expedition.dart';
import '../services/na_rota_service.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../map/uau_map.dart';

import '../widgets/emoji_marker.dart';
import '../widgets/open_status_text.dart';
import '../widgets/safe_sheet.dart';

/// Inclui um lugar como parada (nome, posição, tipo).
typedef AddStop = Future<void> Function(String name, double lat, double lng, StopType type);

class NaRotaScreen extends StatefulWidget {
  final double lat, lng;

  /// Nome do ponto (ex.: nome da parada), para o título.
  final String lugar;

  /// Aba inicial: 0 turismo, 1 hospedagem, 2 postos, 3 restaurantes.
  final int aba;

  /// Noite da hospedagem (pernoite planejado); sem ela, hoje.
  final DateTime? noite;

  /// Rota traçada (se houver): aparece no mapa, como na navegação.
  final List<LatLng> rota;

  /// Sem [onAddStop], não mostra "Adicionar como parada".
  final AddStop? onAddStop;

  const NaRotaScreen({
    super.key,
    required this.lat,
    required this.lng,
    required this.lugar,
    this.aba = 0,
    this.noite,
    this.onAddStop,
    this.rota = const [],
  });

  @override
  State<NaRotaScreen> createState() => _NaRotaScreenState();
}

class _NaRotaScreenState extends State<NaRotaScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
      length: 4, vsync: this, initialIndex: widget.aba.clamp(0, 3))
    ..addListener(() {
      if (!_tabs.indexIsChanging && mounted) setState(() {});
    });

  // ---- mapa integrado
  UauMapController? _map;
  Set<Marker> _marcas = {};
  List<Object> _itensMapa = const [];
  Object? _mapaFuture;
  int _mapaAba = -1;
  /// Altura do mapa (fração da área): a lista é arrastada pela alça.
  double _fracMapa = 0.34;

  /// false (padrão): no mapa só o ponto de referência e o lugar escolhido,
  /// para não poluir; true: todos os lugares da aba.
  bool _todos = false;

  /// Lugar escolhido na lista (aparece no mapa mesmo sem "ver todos").
  Object? _escolhido;

  /// Todos os marcadores da aba (por lugar), montados uma vez.
  final _marcasDe = <Object, Marker>{};
  Marker? _marcaCentro;
  final _icones = <String, BitmapDescriptor>{};

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  final _svc = NaRotaService.instance;
  late Future<List<Atracao>> _atracoes;
  late Future<List<PostoRota>> _postos;
  late Future<List<PrecoAnp>> _precosCidade;
  Future<List<LugarPerto>>? _hosp;
  late Future<List<LugarPerto>> _restaurantes;

  /// Restaurantes: raio (km) e só os abertos agora.
  int _raioRest = 10;
  bool _soAbertos = false;
  late DateTime _noite;
  String? _cidade;

  /// Raio do turismo (km), escolhido pelo piloto; lembra a última escolha.
  int _raio = 50;

  /// Ordem do turismo: false = mais perto, true = mais conhecidas primeiro.
  bool _conhecidas = false;

  @override
  void initState() {
    super.initState();
    _svc.turismoPorConhecidas().then((v) {
      if (mounted && v != _conhecidas) setState(() => _conhecidas = v);
    });
    final n = widget.noite ?? DateTime.now();
    _noite = DateTime(n.year, n.month, n.day);
    _atracoes = _svc.raioTurismo().then((km) {
      if (mounted && km != _raio) setState(() => _raio = km);
      return _svc.atracoes(widget.lat, widget.lng, km: km.toDouble());
    });
    _postos = _svc.postos(widget.lat, widget.lng);
    _precosCidade = _svc.precosCidade(widget.lat, widget.lng);
    _svc.cidadeDe(widget.lat, widget.lng).then((c) {
      if (mounted) setState(() => _cidade = c);
    });
    _buscaHoteis();
    _buscaRestaurantes();
  }

  void _buscaHoteis() => _hosp = _svc.hospedagens(widget.lat, widget.lng);

  String _km(double m) =>
      m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0).replaceAll('.', ',')} km';

  Future<void> _abre(Uri u) => launchUrl(u, mode: LaunchMode.inAppBrowserView);

  Future<void> _navegar(double lat, double lng) => launchUrl(
      Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving'),
      mode: LaunchMode.externalApplication);

  /// Esta tela na pilha: "Adicionar como parada" fecha as janelas e o
  /// mapa dos pontos abertos por cima dela, e depois ela mesma.
  ModalRoute<dynamic>? _rota;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rota ??= ModalRoute.of(context);
  }

  Future<void> _adicionar(String nome, double lat, double lng, StopType t) async {
    final add = widget.onAddStop;
    if (add == null) return;
    final rota = _rota;
    Navigator.of(context).popUntil((r) => rota == null ? r is! PopupRoute : r == rota);
    Navigator.of(context).pop();
    await add(nome, lat, lng, t);
  }

  /// A lista da aba [aba] (0 turismo, 1 hospedagem, 2 postos, 3 restaurantes) que está
  /// carregando agora (troca quando muda o raio, a noite...).
  Future<List<Object>>? _futureDaAba(int aba) => switch (aba) {
        0 => _atracoes,
        1 => _hosp,
        2 => _postos,
        _ => _restaurantes,
      };

  /// Mantém o mapa com os lugares da aba aberta (chamado no build: percebe
  /// troca de aba e lista nova sem mexer em cada lugar que busca de novo).
  void _sincronizaMapa() {
    final aba = _tabs.index;
    final f = _futureDaAba(aba);
    if (aba == _mapaAba && identical(f, _mapaFuture)) return;
    if (aba != _mapaAba) _escolhido = null;
    _mapaAba = aba;
    _mapaFuture = f;
    _carregaMarcas(aba, f);
  }

  Future<void> _carregaMarcas(int aba, Future<List<Object>>? f) async {
    // Sem catchError aqui: a lista é de Atracao/LugarPerto/PostoRota e devolver
    // List<Object> dentro dela quebra em tempo de execução.
    List<Object> l = const [];
    if (f != null) {
      try {
        l = await f;
      } catch (_) {}
    }
    if (!mounted || aba != _mapaAba || !identical(f, _mapaFuture)) return;
    final cor = switch (aba) {
      0 => const Color(0xFF7B1FA2),
      1 => const Color(0xFF1565C0),
      2 => const Color(0xFFE65100),
      _ => const Color(0xFFC62828),
    };
    final centro = Marker(
      markerId: const MarkerId('centro'),
      position: LatLng(widget.lat, widget.lng),
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
      infoWindow: InfoWindow(title: _cidade ?? widget.lugar),
      zIndexInt: 2,
    );
    final porLugar = <Object, Marker>{};
    for (var i = 0; i < l.length; i++) {
      final (nome, lat, lng, emoji, detalhe, abrir) = _infoDe(l[i]);
      final k = '$aba$emoji';
      _icones[k] ??= await emojiMarker(emoji, cor);
      if (!mounted || aba != _mapaAba) return;
      porLugar[l[i]] = Marker(
        markerId: MarkerId('p$i'),
        position: LatLng(lat, lng),
        icon: _icones[k]!,
        infoWindow: InfoWindow(
            title: nome, snippet: '$detalhe · ${tr('toque para opções')}', onTap: abrir),
      );
    }
    setState(() {
      _marcaCentro = centro;
      _marcasDe
        ..clear()
        ..addAll(porLugar);
      _itensMapa = l;
      _montaMarcas();
    });
    if (_todos) _enquadra();
  }

  /// Marcadores à vista: referência + (todos ou só o escolhido).
  void _montaMarcas() {
    final c = _marcaCentro;
    final esc = _escolhido == null ? null : _marcasDe[_escolhido];
    _marcas = {
      if (c != null) c,
      if (_todos) ..._marcasDe.values else if (esc != null) esc,
    };
  }

  /// Botão do mapa: todos os pontos <-> só o escolhido.
  void _alternaTodos() {
    setState(() {
      _todos = !_todos;
      _montaMarcas();
    });
    if (_todos) {
      _enquadra();
    } else {
      final e = _escolhido;
      if (e != null) {
        _verNoMapa(_tabs.index, item: e);
      } else {
        _map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(widget.lat, widget.lng), 12));
      }
    }
  }

  /// Nome, posição, emoji, detalhe e "abrir opções" de um lugar da lista.
  (String, double, double, String, String, VoidCallback) _infoDe(Object o) => switch (o) {
        Atracao a => (a.nome, a.lat, a.lng, a.emoji, [tr(a.tipoNome), _km(a.distM)].join(' · '),
            () => _detalhesTurismo(a)),
        LugarPerto h when h.hospedagem => (h.nome, h.lat, h.lng, h.emoji, [
            if (h.preco != null) formatMoney(h.preco!.toDouble()).replaceAll(',00', ''),
            _km(h.distM),
          ].join(' · '), () => _opcoesHotel(h)),
        LugarPerto r => (r.nome, r.lat, r.lng, '🍽️', [
            if (r.descricao != null) r.descricao!,
            _km(r.distM),
          ].join(' · '), () => _opcoesRestaurante(r)),
        PostoRota p => (p.nome, p.lat, p.lng, p.famoso ? '🏍️' : '⛽', [
            if (p.preco?.gasolina != null) 'G ${_preco(p.preco!.gasolina!)}',
            _km(p.distM),
          ].join(' · '), () => _opcoesPosto(p)),
        _ => ('', widget.lat, widget.lng, '📍', '', () {}),
      };

  /// Enquadra todos os lugares da aba e o ponto de referência.
  void _enquadra() {
    final m = _map;
    if (m == null) return;
    var s = widget.lat, n = s, w = widget.lng, e = w;
    for (final o in _itensMapa) {
      final (_, la, lo, _, _, _) = _infoDe(o);
      s = min(s, la);
      n = max(n, la);
      w = min(w, lo);
      e = max(e, lo);
    }
    if (n - s < 1e-4 && e - w < 1e-4) {
      m.animateCamera(CameraUpdate.newLatLngZoom(LatLng(widget.lat, widget.lng), 13));
      return;
    }
    m.animateCamera(CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)), 40));
  }

  /// Leva o mapa até um lugar da lista (na aba [aba]) e mostra o nome.
  Future<void> _verNoMapa(int aba, {Object? item}) async {
    if (_tabs.index != aba) _tabs.animateTo(aba);
    if (item != null) {
      setState(() {
        _escolhido = item;
        _montaMarcas();
      });
    }
    final m = _map;
    if (m == null || item == null) return;
    final (_, la, lo, _, _, _) = _infoDe(item);
    await m.animateCamera(CameraUpdate.newLatLngZoom(LatLng(la, lo), 15));
    final i = _itensMapa.indexOf(item);
    if (i >= 0) m.showMarkerInfoWindow(MarkerId('p$i'));
  }

  @override
  Widget build(BuildContext context) {
    _sincronizaMapa();
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Na rota')),
          Text(_cidade ?? widget.lugar,
              style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
        ]),
      ),
      body: LayoutBuilder(builder: (context, box) {
        final area = box.maxHeight;
        return Column(children: [
        // Mapa integrado: os lugares da aba aberta (como na definição de rota).
        SizedBox(
          height: area * _fracMapa,
          child: Stack(children: [
            UauMap(
              initialCameraPosition:
                  CameraPosition(target: LatLng(widget.lat, widget.lng), zoom: 11),
              markers: _marcas,
              // Rota traçada (azul com borda, igual à do mapa principal).
              polylines: widget.rota.length < 2
                  ? const {}
                  : {
                      Polyline(
                          polylineId: const PolylineId('rota_borda'),
                          points: widget.rota,
                          width: 8,
                          color: const Color(0xFF0D47A1),
                          zIndex: 1),
                      Polyline(
                          polylineId: const PolylineId('rota'),
                          points: widget.rota,
                          width: 5,
                          color: const Color(0xFF1A73E8),
                          zIndex: 2),
                    },
              onMapCreated: (c) {
                _map = c;
              },
              myLocationButtonEnabled: false,
              mapToolbarEnabled: false,
              zoomControlsEnabled: false,
              // Arrastar o mapa não rola a lista nem troca de aba.
              gestureRecognizers: {
                Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
              },
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: FloatingActionButton.extended(
                heroTag: 'naRotaTodos',
                onPressed: _alternaTodos,
                icon: Icon(_todos ? Icons.layers_clear : Icons.layers),
                label: Text(_todos ? tr('Só o escolhido') : tr('Ver todos os pontos')),
              ),
            ),
          ]),
        ),
        // A lista se arrasta para cima e para baixo pela alça (e pela faixa
        // das abas): o mapa cresce ou diminui.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (d) => setState(() =>
              _fracMapa = (_fracMapa + d.delta.dy / area).clamp(0.08, 0.82)),
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 4,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                      color: Colors.grey, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              // 4 abas: rolável para o nome caber inteiro (letra grande do
              // celular cortava "Hospedagem", "Restaurantes").
              TabBar(controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.center, tabs: [
                Tab(icon: const Icon(Icons.photo_camera_outlined), text: tr('Turismo')),
                Tab(icon: const Icon(Icons.hotel_outlined), text: tr('Hospedagem')),
                Tab(icon: const Icon(Icons.local_gas_station_outlined), text: tr('Postos')),
                Tab(icon: const Icon(Icons.restaurant_outlined), text: tr('Restaurantes')),
              ]),
            ]),
          ),
        ),
        Expanded(
          child: TabBarView(
              controller: _tabs, children: [_turismo(), _hospedagem(), _postosTab(), _restaurantesTab()]),
        ),
      ]);
      }),
    );
  }

  Widget _carregando() => const Center(child: CircularProgressIndicator());

  Widget _vazio(IconData i, String txt, {VoidCallback? retry, Widget? acao}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(i, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(txt, textAlign: TextAlign.center),
            if (acao != null) ...[const SizedBox(height: 16), acao],
            if (retry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: retry, child: Text(tr('Tentar de novo'))),
            ],
          ]),
        ),
      );

  // ------------------------------- Turismo -------------------------------

  void _trocaRaio(int km) {
    if (km == _raio) return;
    _svc.salvaRaioTurismo(km);
    setState(() {
      _raio = km;
      _atracoes = _svc.atracoes(widget.lat, widget.lng, km: km.toDouble());
    });
  }

  /// Escolha do raio (10 a 200 km), no topo da aba Turismo.
  Widget _raios() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        child: Row(children: [
          Text(tr('Raio'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          for (final km in NaRotaService.raiosTurismo)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text('$km km'),
                selected: km == _raio,
                onSelected: (_) => _trocaRaio(km),
              ),
            ),
        ]),
      );

  /// Ordenar: mais perto ou mais conhecidas (lembra a última escolha).
  Widget _ordem() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
        child: Row(children: [
          Text(tr('Ordenar'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          for (final (v, nome) in [(false, tr('Mais perto')), (true, tr('Mais conhecidas'))])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(nome),
                selected: _conhecidas == v,
                onSelected: (_) {
                  if (_conhecidas == v) return;
                  _svc.salvaTurismoPorConhecidas(v);
                  setState(() => _conhecidas = v);
                },
              ),
            ),
        ]),
      );

  Widget _turismo() => FutureBuilder<List<Atracao>>(
        future: _atracoes,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) {
            return Column(children: [_raios(), Expanded(child: _carregando())]);
          }
          final l = ordenaAtracoes(s.data ?? const [], conhecidas: _conhecidas);
          if (l.isEmpty) {
            return Column(children: [
              _raios(),
              Expanded(
                child: _vazio(Icons.photo_camera_outlined,
                    tr('Nenhuma atração no mapa num raio de {0} km.', [_raio]),
                    retry: () => setState(
                        () => _atracoes = _svc.atracoes(widget.lat, widget.lng, km: _raio.toDouble()))),
              ),
            ]);
          }
          return ListView.separated(
            itemCount: l.length + 1,
            separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
            itemBuilder: (_, i) {
              if (i == 0) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _raios(),
                  _ordem(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(tr('{0} atrações num raio de {1} km', [l.length, _raio]),
                        style: Theme.of(context).textTheme.labelLarge),
                  ),
                ]);
              }
              final a = l[i - 1];
              return ListTile(
                leading: CircleAvatar(child: Text(a.emoji)),
                title: Text(a.nome),
                subtitle: Text([tr(a.tipoNome), _km(a.distM), if (a.cidade != null) a.cidade!].join(' · ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  _verNoMapa(0, item: a);
                  _detalhesTurismo(a);
                },
              );
            },
          );
        },
      );

  /// "Detalhes de turismo": foto, o básico e "Ver mais".
  void _detalhesTurismo(Atracao a) {
    final det = _svc.detalhes(a);
    showSafeSheet(
      context: context,
      builder: (ctx) => FutureBuilder<DetalheAtracao>(
          future: det,
          builder: (_, s) {
            final d = s.data;
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (s.connectionState != ConnectionState.done)
                const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
              else if (d?.foto != null)
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                  child: Image.network(d!.foto!,
                      height: 220,
                      fit: BoxFit.cover,
                      headers: const {'User-Agent': 'UauGo/1.2 (helpaitech.com.br)'},
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a.emoji} ${a.nome}', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text([tr(a.tipoNome), tr('a {0}', [_km(a.distM)]), if (a.cidade != null) a.cidade!].join(' · '),
                      style: Theme.of(ctx).textTheme.bodySmall),
                  if (a.horario != null) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      const Icon(Icons.schedule, size: 16),
                      const SizedBox(width: 6),
                      Expanded(child: Text(a.horario!)),
                    ]),
                  ],
                  if (d?.resumo != null && d!.resumo!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(d.resumo!, maxLines: 8, overflow: TextOverflow.ellipsis),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.read_more),
                    label: Text(tr('Ver mais')),
                    onPressed: () => _abre(d?.pagina != null ? Uri.parse(d!.pagina!) : _svc.buscaWeb(a, _cidade)),
                  ),
                  if (widget.onAddStop != null)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add_location_alt),
                      label: Text(tr('Adicionar como parada')),
                      onPressed: () => _adicionar(a.nome, a.lat, a.lng, StopType.sight),
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.navigation_outlined),
                    label: Text(tr('Navegar')),
                    onPressed: () => _navegar(a.lat, a.lng),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.place_outlined),
                    label: Text(tr('Ver no mapa')),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _verNoMapa(0, item: a);
                    },
                  ),
                  if (a.site != null)
                    TextButton.icon(
                      icon: const Icon(Icons.public),
                      label: Text(tr('Site')),
                      onPressed: () => _abre(Uri.parse(a.site!.startsWith('http') ? a.site! : 'https://${a.site}')),
                    ),
                ]),
              ),
            ]);
          },
        ),
    );
  }

  // ------------------------------ Hospedagem ------------------------------

  String _dia(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

  /// Atalho para casas e apartamentos (Airbnb), na cidade e na noite escolhidas.
  Widget _airbnb() => Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: ListTile(
          leading: const CircleAvatar(child: Text('🏠')),
          title: Text(tr('Casas e apartamentos no Airbnb')),
          subtitle: Text(tr('Na noite escolhida')),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => _abre(airbnbUri(_cidade ?? widget.lugar, _noite)),
        ),
      );

  Widget _hospedagem() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(children: [
          Expanded(
            child: Text(tr('Noite de {0} para {1}', [_dia(_noite), _dia(_noite.add(const Duration(days: 1)))]),
                style: Theme.of(context).textTheme.labelLarge),
          ),
          TextButton.icon(
            icon: const Icon(Icons.calendar_month),
            label: Text(tr('Trocar data')),
            onPressed: () async {
              final hoje = DateTime.now();
              final d = await showDatePicker(
                context: context,
                initialDate: _noite,
                firstDate: DateTime(hoje.year, hoje.month, hoje.day),
                lastDate: hoje.add(const Duration(days: 330)),
              );
              if (d == null) return;
              setState(() {
                _noite = d;
                _buscaHoteis();
              });
            },
          ),
        ]),
      ),
      Expanded(
        child: FutureBuilder<List<LugarPerto>>(
          future: _hosp,
          builder: (_, s) {
            if (s.connectionState != ConnectionState.done) return _carregando();
            if (s.hasError || (s.data ?? const []).isEmpty) {
              return ListView(children: [
                _airbnb(),
                _vazio(Icons.hotel_outlined,
                    tr('A lista de hotéis não carregou agora. Veja os hotéis da cidade no Google, com a data escolhida.'),
                    acao: FilledButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: Text(tr('Ver hotéis no Google')),
                      onPressed: () => _abre(googleHoteisUri(_cidade ?? widget.lugar, _noite)),
                    ),
                    retry: () => setState(_buscaHoteis)),
              ]);
            }
            final l = ordenaHospedagens(s.data!, barato: false);
            final menor = l.where((h) => h.preco != null).fold<int?>(
                null, (m, h) => m == null || h.preco! < m ? h.preco : m);
            return ListView.separated(
              itemCount: l.length + 2,
              separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _airbnb(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(tr('{0} hospedagens por perto', [l.length]),
                          style: Theme.of(context).textTheme.labelLarge),
                    ),
                  ]);
                }
                if (i == l.length + 1) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        tr('Hotéis, pousadas e campings do mapa (OpenStreetMap), os mesmos da comunidade UauGo. Para ver o preço da noite, toque no hotel e em "Comparar preços e reservar".'),
                        style: Theme.of(context).textTheme.bodySmall),
                  );
                }
                final h = l[i - 1];
                final barato = h.preco != null && h.preco == menor;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: barato ? Colors.green.shade100 : null,
                    child: Text(barato ? '💰' : h.emoji),
                  ),
                  title: Text(h.nome),
                  subtitle: Text([
                    tr(h.tipoNome),
                    if (h.estrelas != null) h.estrelas!,
                    if (h.nota != null) '★ ${h.nota!.toStringAsFixed(1).replaceAll('.', ',')}'
                        '${h.avaliacoes != null ? ' (${h.avaliacoes})' : ''}',
                    _km(h.distM),
                  ].join(' · ')),
                  trailing: h.preco == null
                      ? const Icon(Icons.chevron_right)
                      : Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(formatMoney(h.preco!.toDouble()).replaceAll(',00', ''),
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: barato ? Colors.green.shade700 : null)),
                          Text(tr('/noite'), style: Theme.of(context).textTheme.bodySmall),
                        ]),
                  onTap: () {
                    _verNoMapa(1, item: h);
                    _opcoesHotel(h);
                  },
                );
              },
            );
          },
        ),
      ),
    ]);
  }

  void _opcoesHotel(LugarPerto h) => showSafeSheet(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text(h.nome, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text([tr(h.tipoNome), if (h.endereco != null) h.endereco!, _km(h.distM)].join(' · ')),
            ),
            ListTile(
              leading: const Icon(Icons.compare_arrows),
              title: Text(tr('Comparar preços e reservar')),
              subtitle: Text(tr('Booking, Decolar, Hoteis.com e outras')),
              onTap: () {
                Navigator.pop(ctx);
                _abre(googleHoteisUri('${h.nome}, ${h.cidade ?? _cidade ?? widget.lugar}', _noite));
              },
            ),
            ListTile(
              leading: const Icon(Icons.star_outline),
              title: Text(tr('Avaliações e fotos no Google')),
              onTap: () {
                Navigator.pop(ctx);
                _abre(avaliacoesGoogleUri(h.nome, h.cidade ?? _cidade));
              },
            ),
            ..._opcoesComuns(ctx, h, 1, StopType.overnight),
          ]),
        ),
      );

  /// Site, "Adicionar como parada", "Navegar" e "Ver no mapa" (hospedagem e
  /// restaurante).
  List<Widget> _opcoesComuns(BuildContext ctx, LugarPerto l, int aba, StopType tipo) => [
        if (l.site != null)
          ListTile(
            leading: const Icon(Icons.public),
            title: Text(tr('Site')),
            onTap: () {
              Navigator.pop(ctx);
              _abre(Uri.parse(l.site!.startsWith('http') ? l.site! : 'https://${l.site}'));
            },
          ),
        if (widget.onAddStop != null)
          ListTile(
            leading: const Icon(Icons.add_location_alt),
            title: Text(tr('Adicionar como parada')),
            onTap: () => _adicionar(l.nome, l.lat, l.lng, tipo),
          ),
        ListTile(
          leading: const Icon(Icons.navigation_outlined),
          title: Text(tr('Navegar')),
          onTap: () {
            Navigator.pop(ctx);
            _navegar(l.lat, l.lng);
          },
        ),
        ListTile(
          leading: const Icon(Icons.place_outlined),
          title: Text(tr('Ver no mapa')),
          onTap: () {
            Navigator.pop(ctx);
            _verNoMapa(aba, item: l);
          },
        ),
      ];

  // ----------------------------- Restaurantes -----------------------------

  /// Raios da aba Restaurantes (km); a base da comunidade vai até 50 km.
  static const _raiosRest = [5, 10, 25, 50];

  void _buscaRestaurantes() => _restaurantes =
      _svc.perto(widget.lat, widget.lng, 'restaurante', km: _raioRest.toDouble());

  Widget _filtrosRest() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
        child: Row(children: [
          Text(tr('Raio'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 8),
          for (final km in _raiosRest)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text('$km km'),
                selected: km == _raioRest,
                onSelected: (_) {
                  if (km == _raioRest) return;
                  setState(() {
                    _raioRest = km;
                    _buscaRestaurantes();
                  });
                },
              ),
            ),
          const SizedBox(width: 4),
          FilterChip(
            label: Text(tr('Abertos agora')),
            selected: _soAbertos,
            onSelected: (v) => setState(() => _soAbertos = v),
          ),
        ]),
      );

  Widget _restaurantesTab() => FutureBuilder<List<LugarPerto>>(
        future: _restaurantes,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) {
            return Column(children: [_filtrosRest(), Expanded(child: _carregando())]);
          }
          final agora = DateTime.now();
          final todos = s.data ?? const <LugarPerto>[];
          final st = {
            for (final r in todos)
              r: r.horario == null ? OpenStatus.unknown : osmOpenStatus(r.horario!, now: agora)
          };
          // "Abertos agora": só os que o mapa diz que estão abertos.
          final l = [for (final r in todos) if (!_soAbertos || st[r]!.open == true) r].take(150).toList();
          if (l.isEmpty) {
            return Column(children: [
              _filtrosRest(),
              Expanded(
                child: _vazio(
                    Icons.restaurant_outlined,
                    s.hasError
                        ? tr('A lista de restaurantes não carregou agora.')
                        : _soAbertos
                            ? tr('Nenhum restaurante com horário de aberto agora num raio de {0} km.', [_raioRest])
                            : tr('Nenhum restaurante no mapa num raio de {0} km.', [_raioRest]),
                    acao: FilledButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: Text(tr('Ver restaurantes no Google')),
                      onPressed: () => _abre(avaliacoesGoogleUri(tr('restaurantes'), _cidade ?? widget.lugar)),
                    ),
                    retry: s.hasError ? () => setState(_buscaRestaurantes) : null),
              ),
            ]);
          }
          return ListView.separated(
            itemCount: l.length + 2,
            separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
            itemBuilder: (_, i) {
              if (i == 0) {
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _filtrosRest(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(tr('{0} restaurantes num raio de {1} km', [l.length, _raioRest]),
                        style: Theme.of(context).textTheme.labelLarge),
                  ),
                ]);
              }
              if (i == l.length + 1) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                      tr('Restaurantes do mapa (OpenStreetMap), os mesmos da comunidade UauGo. Aberto/fechado pelo horário cadastrado no mapa; nem todos têm.'),
                      style: Theme.of(context).textTheme.bodySmall),
                );
              }
              final r = l[i - 1];
              return ListTile(
                leading: const CircleAvatar(child: Text('🍽️')),
                title: Text(r.nome),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text([_km(r.distM), if (r.descricao != null) r.descricao!, if (r.cidade != null) r.cidade!].join(' · '),
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  OpenStatusText(st[r]!),
                ]),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  _verNoMapa(3, item: r);
                  _opcoesRestaurante(r);
                },
              );
            },
          );
        },
      );

  void _opcoesRestaurante(LugarPerto r) {
    final st = r.horario == null ? OpenStatus.unknown : osmOpenStatus(r.horario!);
    showSafeSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: Text('🍽️ ${r.nome}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([if (r.descricao != null) r.descricao!, _km(r.distM), if (r.cidade != null) r.cidade!].join(' · ')),
              OpenStatusText(st),
            ]),
          ),
          ListTile(
            leading: const Icon(Icons.star_outline),
            title: Text(tr('Avaliações, cardápio e fotos no Google')),
            onTap: () {
              Navigator.pop(ctx);
              _abre(avaliacoesGoogleUri(r.nome, r.cidade ?? _cidade));
            },
          ),
          ..._opcoesComuns(ctx, r, 3, StopType.food),
        ]),
      ),
    );
  }

  // -------------------------------- Postos --------------------------------

  String _preco(double v) => formatMoney(v);

  Widget _postosTab() => FutureBuilder<List<PostoRota>>(
        future: _postos,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) return _carregando();
          final l = (s.data ?? const <PostoRota>[]).take(80).toList();
          return FutureBuilder<List<PrecoAnp>>(
            future: _precosCidade,
            builder: (_, sp) {
              final anp = sp.data ?? const <PrecoAnp>[];
              if (l.isEmpty && anp.isEmpty) {
                return _vazio(Icons.local_gas_station_outlined, tr('Nenhum posto no mapa por aqui.'),
                    retry: () => setState(() {
                          _postos = _svc.postos(widget.lat, widget.lng);
                          _precosCidade = _svc.precosCidade(widget.lat, widget.lng);
                        }));
              }
              return ListView(children: [
                if (anp.isNotEmpty) _melhoresPrecos(anp),
                for (final p in l) _posto(p),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(tr('Preço da pesquisa semanal da ANP, quando o posto foi pesquisado. Pode ter mudado.'),
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ]);
            },
          );
        },
      );

  /// Combustíveis da pesquisa da ANP, na ordem em que aparecem.
  static const _combustiveis = [
    ('g', 'Gasolina comum'),
    ('ga', 'Gasolina aditivada'),
    ('e', 'Etanol'),
    ('d10', 'Diesel S10'),
    ('d', 'Diesel S500'),
    ('gnv', 'GNV'),
  ];

  /// Melhor preço de cada combustível na cidade; tocar mostra os mais
  /// baratos daquele combustível.
  Widget _melhoresPrecos(List<PrecoAnp> anp) {
    final linhas = <Widget>[];
    for (final (k, nome) in _combustiveis) {
      final l = [for (final a in anp) if (a.precos[k] != null) a]
        ..sort((x, y) => x.precos[k]!.compareTo(y.precos[k]!));
      if (l.isEmpty) continue;
      final m = l.first;
      linhas.add(ExpansionTile(
        dense: true,
        title: Text(tr(nome)),
        subtitle: Text(m.nome.isEmpty ? m.bandeira : m.nome, overflow: TextOverflow.ellipsis),
        trailing: Text(_preco(m.precos[k]!), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        children: [
          for (final a in l.take(10))
            ListTile(
              dense: true,
              title: Text(a.nome.isEmpty ? a.bandeira : a.nome),
              subtitle: Text('${a.rua}, ${a.numero} · ${a.bandeira}'),
              trailing: Text(_preco(a.precos[k]!), style: const TextStyle(fontWeight: FontWeight.bold)),
              // Todos os combustíveis desse posto na pesquisa da ANP.
              onTap: () => showSafeSheet(
                context: context,
                builder: (_) => SafeArea(
                  child: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      ListTile(
                        title: Text(a.nome.isEmpty ? a.bandeira : a.nome,
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text([a.rua, a.numero, a.bairro, a.cidade]
                            .where((x) => x.trim().isNotEmpty).join(', ')),
                      ),
                      ..._dadosAnp(a),
                      if (_svc.cadastroDe(a) case final c?) ..._dadosCadastro(c),
                    ]),
                  ),
                ),
              ),
            ),
        ],
      ));
    }
    if (linhas.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: const Icon(Icons.price_check),
          title: Text(tr('Melhor preço em {0}', [anp.first.cidade]),
              style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(tr('Pesquisa da ANP · {0}', [_svc.semanaAnp])),
        ),
        ...linhas,
      ]),
    );
  }

  /// "2026-11-28" -> "28/11/2026".
  static String _dataBr(String d) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(d);
    return m == null ? d : '${m[3]}/${m[2]}/${m[1]}';
  }

  /// Tudo o que a pesquisa da ANP traz do posto: preço de cada combustível,
  /// bandeira, endereço e a data da coleta (03/12, pedido do Ricardo).
  List<Widget> _dadosAnp(PrecoAnp a) {
    final t = Theme.of(context).textTheme;
    return [
      const Divider(height: 1),
      ListTile(
        dense: true,
        leading: const Icon(Icons.price_check),
        title: Text(tr('Preços da ANP'), style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text([
          if (a.data.isNotEmpty) tr('coletado em {0}', [_dataBr(a.data)]),
          if (_svc.semanaAnp.isNotEmpty) tr('pesquisa {0}', [_svc.semanaAnp]),
        ].join(' · ')),
      ),
      for (final (k, nome) in _combustiveis)
        if (a.precos[k] case final v?)
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            title: Text(tr(nome)),
            trailing: Text(_preco(v), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
      if (a.bandeira.trim().isNotEmpty)
        ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: const Icon(Icons.flag_outlined),
          title: Text(tr('Bandeira: {0}', [a.bandeira])),
        ),
      if ([a.rua, a.numero].any((x) => x.trim().isNotEmpty))
        ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: const Icon(Icons.place_outlined),
          title: Text([a.rua, a.numero, a.bairro].where((x) => x.trim().isNotEmpty).join(', ')),
          subtitle: a.cidade.isEmpty ? null : Text(a.cidade),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(tr('Preço da pesquisa semanal da ANP. Pode ter mudado.'), style: t.bodySmall),
      ),
    ];
  }

  /// Cadastro do posto na ANP: razão social, CNPJ, distribuidora e desde
  /// quando é autorizado.
  List<Widget> _dadosCadastro(CadastroAnp c) {
    Widget linha(IconData i, String t, [String? sub]) => ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          leading: Icon(i),
          title: Text(t),
          subtitle: sub == null ? null : Text(sub),
        );
    return [
      const Divider(height: 1),
      ListTile(
        dense: true,
        leading: const Icon(Icons.verified_outlined),
        title: Text(tr('Cadastro na ANP'), style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(tr('Posto autorizado pela ANP')),
      ),
      if (c.razao.isNotEmpty) linha(Icons.business_outlined, c.razao, 'CNPJ ${c.cnpjFormatado}'),
      if (c.bandeira.isNotEmpty) linha(Icons.local_shipping_outlined, tr('Distribuidora: {0}', [c.bandeira])),
      if (c.autorizacao.isNotEmpty)
        linha(Icons.badge_outlined, tr('Autorização {0}', [c.autorizacao]),
            c.desde.isEmpty ? null : tr('desde {0}', [c.desde])),
      if (c.rua.isNotEmpty)
        linha(Icons.place_outlined, [c.rua, c.numero, c.bairro].where((x) => x.isNotEmpty).join(', '),
            [c.cidade, if (c.cep.isNotEmpty) 'CEP ${c.cepFormatado}'].join(' · ')),
      const SizedBox(height: 8),
    ];
  }

  Widget _posto(PostoRota p) {
    final g = p.preco?.gasolina, e = p.preco?.precos['e'];
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: p.famoso ? Colors.orange.shade100 : null,
        child: Text(p.famoso ? '🏍️' : '⛽'),
      ),
      title: Text(p.nome),
      subtitle: Text([
        if (p.famoso) tr('Famoso entre motociclistas'),
        if (p.bandeira != null && p.bandeira != p.nome) p.bandeira!,
        _km(p.distM),
        if (p.restaurante) tr('restaurante'),
      ].join(' · ')),
      trailing: g == null && e == null
          ? null
          : Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (g != null) Text('G ${_preco(g)}', style: const TextStyle(fontWeight: FontWeight.bold)),
              if (e != null) Text('E ${_preco(e)}', style: Theme.of(context).textTheme.bodySmall),
            ]),
      onTap: () {
        _verNoMapa(2, item: p);
        _opcoesPosto(p);
      },
    );
  }

  void _opcoesPosto(PostoRota p) => showSafeSheet(
        context: context,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text(p.nome, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text([
                if (p.bandeira != null && p.bandeira != p.nome) p.bandeira!,
                if (p.rua != null) p.rua!,
                _km(p.distM),
              ].join(' · ')),
            ),
            if (widget.onAddStop != null)
              ListTile(
                leading: const Icon(Icons.add_location_alt),
                title: Text(tr('Adicionar como parada')),
                onTap: () => _adicionar(p.nome, p.lat, p.lng, StopType.fuel),
              ),
            ListTile(
              leading: const Icon(Icons.navigation_outlined),
              title: Text(tr('Navegar')),
              onTap: () {
                Navigator.pop(ctx);
                _navegar(p.lat, p.lng);
              },
            ),
            ListTile(
              leading: const Icon(Icons.place_outlined),
              title: Text(tr('Ver no mapa')),
              onTap: () {
                Navigator.pop(ctx);
                _verNoMapa(2, item: p);
              },
            ),
            // Dados da ANP quando o posto foi achado na pesquisa semanal.
            if (p.preco case final a?) ..._dadosAnp(a)
            else if (p.cadastro == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(tr('Este posto não aparece na pesquisa semanal da ANP.'),
                    style: Theme.of(ctx).textTheme.bodySmall),
              ),
            if (p.cadastro case final c?) ..._dadosCadastro(c),
          ]),
          ),
        ),
      );
}
