// "Onde você quer chegar?": entradas de shoppings, hospitais, aeroportos...
// (logic/entrances.dart) ou um ponto tocado no mapa. 04/12: no Novo Shopping
// a rota terminava na avenida, fora do shopping.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:http/http.dart' as http;

import '../l10n/i18n.dart';
import '../logic/address_street.dart';
import '../logic/entrances.dart';
import '../map/uau_map.dart';
import '../services/route_engine_service.dart';

/// Lugares grandes da base da VPS (arquivos de 0,1°), guardados na memória.
class EntrancesService {
  static final _tiles = <String, List<Venue>>{};

  /// O lugar grande no ponto (lat, lng) chamado [name], se a base tiver.
  static Future<Venue?> venueAt(double lat, double lng, String name) async {
    if (!RouteEngineService.enabled) return null;
    final all = <Venue>[];
    await Future.wait([
      for (final k in tileKeysFor(lat, lng))
        _tile(k).then((v) => all.addAll(v)),
    ]);
    return findVenue(all, lat, lng, name);
  }

  static Future<List<Venue>> _tile(String key) async {
    final hit = _tiles[key];
    if (hit != null) return hit;
    try {
      final r = await http
          .get(Uri.parse('${RouteEngineService.url}/entradas/$key.json'))
          .timeout(const Duration(seconds: 4));
      // 404 = quadrado sem lugar grande (normal no interior).
      final list = r.statusCode == 200
          ? [
              for (final j in jsonDecode(utf8.decode(r.bodyBytes)) as List)
                if (Venue.fromJson(j) case final v?) v
            ]
          : <Venue>[];
      if (r.statusCode == 200 || r.statusCode == 404) _tiles[key] = list;
      return list;
    } catch (_) {
      return const [];
    }
  }
}

/// Ponto de chegada escolhido.
typedef ArrivalPoint = ({double lat, double lng, String? label});

/// Se o lugar ([name] em lat, lng) for grande e tiver entradas no mapa,
/// pergunta onde chegar. Devolve o ponto escolhido, o próprio (lat, lng) se
/// não houver o que perguntar, ou null se a pessoa fechar sem escolher.
Future<ArrivalPoint?> chooseArrival(
    BuildContext context, String name, double lat, double lng) async {
  final v = await EntrancesService.venueAt(lat, lng, name)
      .timeout(const Duration(seconds: 5), onTimeout: () => null);
  if (v == null || !context.mounted) return (lat: lat, lng: lng, label: null);
  final opts = entranceOptions(v);
  if (opts.isEmpty) return (lat: lat, lng: lng, label: null);
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(tr('Onde você quer chegar?'),
                style: Theme.of(ctx).textTheme.titleMedium),
          ),
          if (name.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(name, style: Theme.of(ctx).textTheme.bodySmall),
            ),
          for (final e in opts)
            ListTile(
              leading: Icon(_icon(e.kind)),
              title: Text(e.label),
              onTap: () => Navigator.pop(ctx, e),
            ),
          ListTile(
            leading: const Icon(Icons.touch_app_outlined),
            title: Text(tr('Escolher no mapa')),
            subtitle: Text(tr('Toque no ponto exato onde quer chegar')),
            onTap: () => Navigator.pop(ctx, 'map'),
          ),
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: Text(tr('Endereço do lugar')),
            onTap: () => Navigator.pop(ctx, 'address'),
          ),
        ]),
      ),
    ),
  );
  if (choice == null || !context.mounted) return null;
  if (choice == 'address') return (lat: lat, lng: lng, label: null);
  if (choice is Entrance) {
    AddressHints.keepPoint(choice.lat, choice.lng);
    return (lat: choice.lat, lng: choice.lng, label: choice.label);
  }
  final p = await Navigator.of(context).push<g.LatLng>(MaterialPageRoute(
      builder: (_) => PickPointScreen(
          title: name, center: g.LatLng(v.centerLat, v.centerLng), start: g.LatLng(lat, lng))));
  if (p == null) return null;
  AddressHints.keepPoint(p.latitude, p.longitude);
  return (lat: p.latitude, lng: p.longitude, label: tr('Ponto escolhido no mapa'));
}

IconData _icon(String kind) => switch (kind) {
      'main' => Icons.door_front_door_outlined,
      'parking_entrance' || 'parking' => Icons.local_parking,
      'gate' => Icons.garage_outlined,
      _ => Icons.login,
    };

/// Mapa para tocar no ponto de chegada.
class PickPointScreen extends StatefulWidget {
  const PickPointScreen(
      {super.key, required this.title, required this.center, required this.start});
  final String title;
  final g.LatLng center;
  final g.LatLng start;

  @override
  State<PickPointScreen> createState() => _PickPointScreenState();
}

class _PickPointScreenState extends State<PickPointScreen> {
  late g.LatLng _p = widget.start;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title.isEmpty ? tr('Escolher no mapa') : widget.title)),
      body: Stack(children: [
        UauMap(
          initialCameraPosition: g.CameraPosition(target: widget.center, zoom: 17),
          markers: {g.Marker(markerId: const g.MarkerId('chegada'), position: _p)},
          onTap: (p) => setState(() => _p = p),
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
        ),
        Positioned(
          left: 16,
          right: 16,
          top: 12,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(tr('Toque no ponto exato onde quer chegar')),
            ),
          ),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            icon: const Icon(Icons.check),
            label: Text(tr('Chegar aqui')),
            onPressed: () => Navigator.pop(context, _p),
          ),
        ),
      ),
    );
  }
}
