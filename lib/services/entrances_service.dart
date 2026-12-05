// Base de lugares grandes com entradas (shoppings, hospitais...), gerada na
// VPS (vps-helpaitech/pois/gerar_entradas.py). Usada pelo celular
// (widgets/arrival_picker.dart) e pelo carro (car_service.dart).

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../logic/entrances.dart';
import 'route_engine_service.dart';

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
