// ============================================================================
// place_search.dart — Busca de lugar
//
// O que faz: Tela de busca por nome (como no Google Maps), com opção de usar a
//   localização atual.
// Quem usa: Home ("Para onde?") e Roteiro (paradas).
// ============================================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../logic/coordinates.dart';
import '../logic/itinerary.dart' show formatDistance;
import '../logic/open_status.dart';
import 'open_status_text.dart';
import '../services/places_service.dart';
import '../services/osm_hours_service.dart';
import '../services/voice_command_service.dart';
import '../services/recent_places_service.dart';
import '../services/saved_places_service.dart';
import '../l10n/i18n.dart';
import 'arrival_picker.dart';

/// Busca de lugares por nome (como no Google Maps), com opção de usar a
/// localização atual. Devolve um [PickedPlace] ao fechar.
class PickedPlace {
  final String name;
  final String address;
  final double lat;
  final double lng;
  const PickedPlace(this.name, this.address, this.lat, this.lng);
}

/// Tela de busca de lugar; devolve um PickedPlace ao fechar.
class PlaceSearchPage extends StatefulWidget {
  const PlaceSearchPage(
      {super.key,
      required this.near,
      required this.title,
      this.initialText,
      this.listenFirst = false});
  final LatLng? near;
  final String title;

  /// Abre já ouvindo (comandos de voz ligados, 26/11): o que a pessoa fala
  /// vira a busca, como na tela de alertas.
  final bool listenFirst;

  /// Texto já preenchido e buscado (endereço recebido de outro app).
  final String? initialText;

  @override
  State<PlaceSearchPage> createState() => _PlaceSearchPageState();
}

/// Busca com espera de 350 ms entre letras (não consulta a cada tecla).
class _PlaceSearchPageState extends State<PlaceSearchPage> {
  final _places = PlacesService();
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<PlaceSuggestion> _results = [];
  bool _loading = false;
  int _seq = 0;

  /// Destinos escolhidos antes (aparecem primeiro; escolher não consulta o
  /// Google). E sugestões já buscadas nesta tela (apagar letras não repete
  /// a consulta).
  List<RecentPlace> _recents = [];
  final _cache = <String, List<PlaceSuggestion>>{};

  @override
  void initState() {
    super.initState();
    RecentPlacesService.instance.load().then((r) {
      if (mounted) setState(() => _recents = r);
    });
    final t = widget.initialText;
    if (t != null && t.trim().isNotEmpty) {
      _ctrl.text = t;
      WidgetsBinding.instance.addPostFrameCallback((_) => _search(t));
    } else if (widget.listenFirst && VoiceCommandService.canListen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _listen());
    }
  }

  final _voice = VoiceCommandService.instance;
  bool _listening = false;

  /// Ouve o nome do lugar e busca (o microfone da barra ouve de novo).
  Future<void> _listen() async {
    if (_listening) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _listening = true);
    final said = await _voice.listenFree(tr('Fale o lugar: posto, farmácia, um endereço...'));
    if (!mounted) return;
    setState(() => _listening = false);
    final t = said?.trim() ?? '';
    if (t.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_voice.lastDenied
              ? VoiceCommandService.deniedMessage
              : tr('Não ouvi. Toque no microfone para falar de novo ou digite.'))));
      return;
    }
    _ctrl.text = t;
    _debounce?.cancel();
    await _search(t);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_listening) _voice.cancelDestination();
    super.dispose();
  }

  /// Texto mudou: agenda a busca.
  void _onChanged(String text) {
    _debounce?.cancel();
    setState(() {}); // recentes filtram na hora, sem consulta
    // Espera parar de digitar para economizar buscas.
    _debounce = Timer(const Duration(milliseconds: 500), () => _search(text));
  }

  /// Consulta as sugestões ao Google.
  Future<void> _search(String text) async {
    // Coordenada digitada: não consulta o Google (o item aparece no topo).
    if (parseCoordinates(text) != null) {
      setState(() => _results = []);
      return;
    }
    final key = text.trim().toLowerCase();
    final cached = _cache[key];
    if (cached != null) {
      setState(() => _results = cached);
      _loadOpen(cached);
      return;
    }
    final seq = ++_seq;
    setState(() => _loading = true);
    final r = await _places.search(text,
        nearLat: widget.near?.latitude, nearLng: widget.near?.longitude);
    if (!mounted || seq != _seq) return;
    if (r.isNotEmpty) _cache[key] = r;
    setState(() {
      _results = r;
      _loading = false;
    });
    _loadOpen(r);
  }

  /// "Aberto agora / Fechado" dos estabelecimentos da lista (28/11).
  final _open = <String, OpenStatus>{};

  /// Pede o horário dos estabelecimentos da lista (chega logo depois dela).
  Future<void> _loadOpen(List<PlaceSuggestion> list) async {
    final m = await OsmHoursService.instance
        .statusFor(list, lat: widget.near?.latitude, lng: widget.near?.longitude);
    if (!mounted || m.isEmpty) return;
    setState(() => _open.addAll(m));
  }

  /// Escolheu um destino recente: fecha sem consultar o Google.
  Future<void> _chooseRecent(RecentPlace p) async {
    RecentPlacesService.instance.add(p);
    await _finish(p.name, p.address, p.lat, p.lng);
  }

  /// Fecha com o lugar; em shopping, hospital, aeroporto... pergunta antes
  /// onde chegar (portaria, estacionamento, ponto no mapa).
  Future<void> _finish(String name, String address, double lat, double lng) async {
    setState(() => _loading = true);
    final a = await chooseArrival(context, name, lat, lng);
    if (!mounted) return;
    setState(() => _loading = false);
    if (a == null) return; // fechou sem escolher: continua na busca
    Navigator.pop(context,
        PickedPlace(a.label == null ? name : '$name · ${a.label}', address, a.lat, a.lng));
  }

  /// Escolheu uma sugestão: busca a posição e fecha a tela.
  Future<void> _choose(PlaceSuggestion s) async {
    setState(() => _loading = true);
    final d = await _places.details(s);
    if (!mounted) return;
    setState(() => _loading = false);
    if (d == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Não foi possível abrir este lugar'))));
      return;
    }
    RecentPlacesService.instance
        .add(RecentPlace(d.name, d.address, d.lat, d.lng));
    await _finish(d.name, d.address, d.lat, d.lng);
  }

  /// Coordenada (digitada ou colada): vira o lugar, com o nome da rua quando
  /// o celular souber.
  Future<void> _chooseCoords(double lat, double lng) async {
    setState(() => _loading = true);
    final coords = formatCoordinates(lat, lng);
    var name = tr('Coordenada {0}', [coords]);
    try {
      final pm = (await placemarkFromCoordinates(lat, lng)).firstOrNull;
      final where = [pm?.street, pm?.subAdministrativeArea ?? pm?.locality]
          .where((x) => x != null && x.trim().isNotEmpty)
          .join(', ');
      if (where.isNotEmpty) name = where;
    } catch (_) {}
    if (!mounted) return;
    setState(() => _loading = false);
    RecentPlacesService.instance.add(RecentPlace(name, coords, lat, lng));
    Navigator.pop(context, PickedPlace(name, coords, lat, lng));
  }

  /// "Digitar coordenadas": para quem só tem o ponto (sítio, trilha...).
  Future<void> _typeCoords() async {
    final ctrl = TextEditingController();
    String? error;
    final picked = await showDialog<({double lat, double lng})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          void ok() {
            final c = parseCoordinates(ctrl.text);
            if (c == null) {
              setD(() => error = tr('Não reconheci a coordenada. Veja os exemplos.'));
              return;
            }
            Navigator.pop(ctx, c);
          }

          return AlertDialog(
            title: Text(tr('Digitar coordenadas')),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => ok(),
                decoration: InputDecoration(
                  labelText: tr('Latitude, longitude'),
                  hintText: '-21.17750, -47.81030',
                  errorText: error,
                  errorMaxLines: 2,
                ),
              ),
              const SizedBox(height: 12),
              Text('${tr('Exemplos:')}\n-21.17750, -47.81030\n'
                  '21°10\'39"S 47°48\'37"W\nS 21° 10.65\' W 47° 48.62\'',
                  style: Theme.of(ctx).textTheme.bodySmall),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
              FilledButton(onPressed: ok, child: Text(tr('Ir para o ponto'))),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    if (picked == null || !mounted) return;
    await _chooseCoords(picked.lat, picked.lng);
  }

  /// Usa a localização atual do GPS como o lugar.
  Future<void> _useMyLocation() async {
    setState(() => _loading = true);
    try {
      final p = await Geolocator.getCurrentPosition();
      var name = tr('Minha localização');
      var address = '';
      try {
        final pm =
            (await placemarkFromCoordinates(p.latitude, p.longitude)).firstOrNull;
        if (pm != null) {
          address = [pm.subAdministrativeArea ?? pm.locality, pm.administrativeArea]
              .where((x) => x != null && x.trim().isNotEmpty)
              .join(' - ');
        }
      } catch (_) {}
      if (!mounted) return;
      Navigator.pop(context, PickedPlace(name, address, p.latitude, p.longitude));
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('GPS indisponível: {0}', [e]))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _listening
            ? ValueListenableBuilder<String>(
                valueListenable: _voice.destHeard,
                builder: (_, heard, __) => Text(
                    heard.isEmpty ? tr('Ouvindo… fale o lugar') : '“$heard”',
                    style: const TextStyle(fontSize: 17)),
              )
            : TextField(
          controller: _ctrl,
          autofocus: !widget.listenFirst,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          onSubmitted: _search,
          decoration: InputDecoration(
            hintText: tr('{0}: buscar lugar', [widget.title]),
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (VoiceCommandService.canListen)
            IconButton(
              tooltip: tr('Falar'),
              icon: Icon(_listening ? Icons.mic : Icons.mic_none,
                  color: _listening ? Theme.of(context).colorScheme.primary : null),
              onPressed: _listening ? null : _listen,
            ),
        ],
        bottom: _loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator())
            : null,
      ),
      body: ListView(children: [
        // Coordenada digitada/colada na busca: um toque e vai para o ponto.
        if (parseCoordinates(_ctrl.text) case final c?)
          ListTile(
            leading: const Icon(Icons.gps_fixed),
            title: Text(tr('Ir para a coordenada')),
            subtitle: Text(formatCoordinates(c.lat, c.lng)),
            onTap: _loading ? null : () => _chooseCoords(c.lat, c.lng),
          ),
        ListTile(
          leading: const Icon(Icons.my_location),
          title: Text(tr('Usar minha localização atual')),
          onTap: _loading ? null : _useMyLocation,
        ),
        ListTile(
          leading: const Icon(Icons.pin_drop_outlined),
          title: Text(tr('Digitar coordenadas')),
          subtitle: Text(tr('Para quem só tem o ponto (latitude e longitude)')),
          onTap: _loading ? null : _typeCoords,
        ),
        if (!PlacesService.available)
          ListTile(
            leading: Icon(Icons.info_outline),
            title: Text(tr('Busca indisponível nesta versão (sem chave de API). Toque e segure no mapa para escolher o ponto.')),
          ),
        // Casa e Trabalho (os salvos na tela inicial), também durante a
        // navegação: um toque e pronto.
        ValueListenableBuilder<List<SavedPlace>>(
          valueListenable: SavedPlacesService.instance.places,
          builder: (_, __, ___) {
            final fixed = [
              for (final (k, icon) in const [
                (savedHome, Icons.home),
                (savedWork, Icons.work),
              ])
                if (SavedPlacesService.instance.get(k) case final sp?) (sp, icon),
            ];
            if (fixed.isEmpty || _ctrl.text.trim().isNotEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (sp, icon) in fixed)
                  ActionChip(
                    avatar: Icon(icon, size: 18),
                    label: Text(sp.name),
                    onPressed: _loading
                        ? null
                        : () => Navigator.pop(context,
                            PickedPlace(sp.name, sp.address, sp.lat, sp.lng)),
                  ),
              ]),
            );
          },
        ),
        const Divider(height: 1),
        for (final p in RecentPlacesService.matching(_recents, _ctrl.text)
            .take(_ctrl.text.trim().isEmpty ? 8 : 3))
          ListTile(
            leading: Icon(Icons.history),
            title: Text(p.name),
            subtitle: p.address.isEmpty ? null : Text(p.address),
            onTap: _loading ? null : () => _chooseRecent(p),
          ),
        for (final r in _results)
          ListTile(
            leading: Icon(Icons.place_outlined),
            title: Text(r.title),
            subtitle: r.subtitle.isEmpty && r.meters == null &&
                    !(_open[r.placeId]?.known ?? false)
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (r.subtitle.isNotEmpty || r.meters != null)
                        Text([
                          if (r.meters != null) formatDistance(r.meters!),
                          if (r.subtitle.isNotEmpty) r.subtitle,
                        ].join(' · ')),
                      if (_open[r.placeId]?.known ?? false)
                        OpenStatusText(_open[r.placeId]!),
                    ]),
            onTap: _loading ? null : () => _choose(r),
          ),
        if (_results.isEmpty && _ctrl.text.trim().length >= 3 && !_loading &&
            parseCoordinates(_ctrl.text) == null)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(
                  _places.lastFailed
                      ? _places.failMessage()
                      : tr('Nenhum lugar encontrado'),
                  textAlign: TextAlign.center),
              if (_places.lastFailed) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('Tentar de novo')),
                  onPressed: () => _search(_ctrl.text),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}
