// ============================================================================
// uau_map_style.dart — Visual do mapa próprio do UauGo (MapLibre)
//
// O que faz: Monta o estilo (JSON do MapLibre) do mapa do UauGo sobre os
//   vetores OpenStreetMap (esquema OpenMapTiles) servidos pela VPS em
//   arquivo .pmtiles. Dia claro e limpo; noite escura com brilho nas vias.
// Quem usa: UauMap (lib/map/uau_map.dart).
// Onde mexer: cores em [_day]/[_night]; o arquivo do mapa vem do servidor
//   (MapSource, lib/map/map_source.dart).
//   Protótipo com as mesmas cores: uaugo-v2-prototipo/mapa/index.html.
// ============================================================================

import 'dart:convert';

import 'map_source.dart';
import 'offline_map.dart';

/// Letras dos nomes de ruas e cidades (fonte livre do OpenFreeMap).
const _glyphs = 'https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf';

const _day = {
  'bg': '#F4F5F7', 'water': '#D5E3EE', 'park': '#E7EEE8', 'urban': '#F4F5F7',
  'bldg': '#E6E8EC', 'casing': '#DCDFE4', 'minor': '#FFFFFF', 'sec': '#FFFFFF',
  'prim': '#FFF4C8', 'primCase': '#E6C766', 'mway': '#FFD8A8',
  'mwayCase': '#F0A35E', 'rail': '#E0E3E8', 'halo': '#FFFFFF',
  'roadLabel': '#6B7584', 'place': '#3A4556',
};

const _night = {
  'bg': '#0D1522', 'water': '#0F2134', 'park': '#101B27', 'urban': '#0D1522',
  'bldg': '#162131', 'casing': '#0A111B', 'minor': '#1A2534', 'sec': '#202D3F',
  'prim': '#26354A', 'primCase': '#0A111B', 'mway': '#7A4A22',
  'mwayCase': '#0A111B', 'rail': '#1A2534', 'halo': '#0D1522',
  'roadLabel': '#8C9AB0', 'place': '#C9D3E2',
};

List<Object> _w(List<num> stops) =>
    ['interpolate', ['exponential', 1.6], ['zoom'], ...stops];

List<Object> _cls(List<String> c) => ['in', ['get', 'class'], ['literal', c]];

/// Estilo do mapa. [dark] = noite; [buildings] = prédios em 3D baixos.
/// [offline] = arquivos do celular; null = mapa da internet.
String uauMapStyle(
    {required bool dark, bool buildings = true, OfflineMapFiles? offline}) {
  final t = dark ? _night : _day;
  const notTunnel = ['!=', ['get', 'brunnel'], 'tunnel'];
  Map<String, Object> road(String id, Object filter, String color, Object w,
          [Map<String, Object> extra = const {}]) =>
      {
        'id': id, 'type': 'line', 'source': 'omt',
        'source-layer': 'transportation', 'filter': filter,
        'layout': {'line-cap': 'round', 'line-join': 'round'},
        'paint': {'line-color': color, 'line-width': w, ...extra},
      };
  final name = ['coalesce', ['get', 'name:pt'], ['get', 'name']];
  final layers = <Map<String, Object>>[
    {'id': 'bg', 'type': 'background', 'paint': {'background-color': t['bg']!}},
    {
      'id': 'urban', 'type': 'fill', 'source': 'omt', 'source-layer': 'landuse',
      'filter': _cls(['residential', 'commercial', 'industrial', 'retail']),
      'paint': {'fill-color': t['urban']!},
    },
    {'id': 'park', 'type': 'fill', 'source': 'omt', 'source-layer': 'park',
      'paint': {'fill-color': t['park']!}},
    {'id': 'water', 'type': 'fill', 'source': 'omt', 'source-layer': 'water',
      'paint': {'fill-color': t['water']!}},
    {
      'id': 'waterway', 'type': 'line', 'source': 'omt', 'source-layer': 'waterway',
      'paint': {'line-color': t['water']!, 'line-width': _w([10, 0.5, 16, 3])},
    },
    road('minor-case', ['all', _cls(['minor', 'service']), notTunnel], t['casing']!,
        _w([12, 0.5, 14, 4, 18, 26])),
    road('sec-case', ['all', _cls(['secondary', 'tertiary']), notTunnel], t['casing']!,
        _w([8, 0.8, 12, 3, 14, 7, 18, 36])),
    road('prim-case', ['all', _cls(['primary', 'trunk']), notTunnel], t['primCase']!,
        _w([6, 1, 10, 3, 14, 10, 18, 44])),
    road('mway-case', ['all', _cls(['motorway']), notTunnel], t['mwayCase']!,
        _w([5, 1.2, 10, 4, 14, 12, 18, 50])),
    if (dark) ...[
      // Noite: brilho suave nas vias principais (cara de painel).
      road('mway-glow', _cls(['motorway', 'trunk']), '#FF7A1A',
          _w([5, 4, 10, 10, 14, 26, 18, 90]),
          {'line-blur': _w([5, 4, 10, 8, 14, 18, 18, 60]), 'line-opacity': 0.22}),
    ],
    road('rail', _cls(['rail']), t['rail']!, _w([10, 0.5, 16, 2]),
        {'line-dasharray': [3, 3]}),
    road('minor', ['all', _cls(['minor', 'service']), notTunnel], t['minor']!,
        _w([12, 0.3, 14, 2.6, 18, 22])),
    road('sec', ['all', _cls(['secondary', 'tertiary']), notTunnel], t['sec']!,
        _w([8, 0.5, 12, 2, 14, 5, 18, 30])),
    road('prim', ['all', _cls(['primary', 'trunk']), notTunnel], t['prim']!,
        _w([6, 0.6, 10, 2, 14, 7.5, 18, 38])),
    road('mway', ['all', _cls(['motorway']), notTunnel], t['mway']!,
        _w([5, 0.8, 10, 3, 14, 9, 18, 44])),
    if (buildings)
      {
        'id': 'bldg', 'type': 'fill-extrusion', 'source': 'omt',
        'source-layer': 'building', 'minzoom': 15,
        'paint': {
          'fill-extrusion-color': t['bldg']!,
          'fill-extrusion-height': ['coalesce', ['get', 'render_height'], 6],
          'fill-extrusion-base': ['coalesce', ['get', 'render_min_height'], 0],
          'fill-extrusion-opacity': 0.85,
        },
      },
    {
      'id': 'road-label', 'type': 'symbol', 'source': 'omt',
      'source-layer': 'transportation_name', 'minzoom': 13,
      'layout': {
        'symbol-placement': 'line', 'text-field': name,
        'text-font': ['Noto Sans Bold'], 'text-size': _w([13, 10, 18, 16]),
        'text-max-angle': 30,
      },
      'paint': {'text-color': t['roadLabel']!, 'text-halo-color': t['halo']!,
        'text-halo-width': 2},
    },
    {
      'id': 'place', 'type': 'symbol', 'source': 'omt', 'source-layer': 'place',
      'filter': _cls(['city', 'town', 'suburb', 'neighbourhood']),
      'layout': {
        'text-field': name, 'text-font': ['Noto Sans Bold'],
        'text-size': ['match', ['get', 'class'], 'city', 20, 'town', 16, 13],
      },
      'paint': {'text-color': t['place']!, 'text-halo-color': t['halo']!,
        'text-halo-width': 2.2},
    },
  ];
  return jsonEncode({
    'version': 8,
    'glyphs': offline?.glyphs ?? _glyphs,
    'sources': {
      for (final (i, u)
          in (offline?.maps ?? ['pmtiles://${MapSource.url}']).indexed)
        i == 0 ? 'omt' : 'omt$i': {
          'type': 'vector',
          'url': u,
          'attribution': '© OpenMapTiles © OpenStreetMap',
        },
    },
    'layers': [
      // Perto da divisa: as mesmas camadas para cada estado baixado. Camada
      // por camada (e não estado por estado), para os nomes ficarem em cima.
      for (final l in layers) ...[
        l,
        if (l['source'] != null)
          for (var i = 1; i < (offline?.maps.length ?? 1); i++)
            {...l, 'id': '${l['id']}-$i', 'source': 'omt$i'},
      ],
    ],
  });
}
