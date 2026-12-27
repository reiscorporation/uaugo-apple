// ============================================================================
// uau_map.dart — Mapa próprio do UauGo (MapLibre + mapa OSM da VPS)
//
// O que faz: Mostra o mapa do UauGo no lugar do Google Maps, recebendo os
//   mesmos marcadores (Marker) e linhas (Polyline) que as telas já montavam.
//   Os desenhos viram duas fontes GeoJSON (linhas e marcadores) atualizadas
//   de uma vez a cada mudança.
// Quem usa: mapa principal, prévia da viagem, planejar, "Na rota" e histórico.
// Onde mexer: visual em uau_map_style.dart. O zoom do MapLibre é 1 a menos
//   que o do Google para a mesma escala: a conversão fica toda aqui ([_zIn]
//   e [_zOut]); as telas continuam falando "zoom do Google".
// ============================================================================

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart' as g;
import 'package:maplibre_gl/maplibre_gl.dart' as ml;

import 'offline_map.dart';
import 'uau_map_style.dart';

double _zIn(double googleZoom) => googleZoom - 1;
double _zOut(double mlZoom) => mlZoom + 1;
ml.LatLng _ll(g.LatLng p) => ml.LatLng(p.latitude, p.longitude);

/// Controle do mapa com os mesmos métodos que as telas usavam no Google.
class UauMapController {
  UauMapController._(this._c, this._state);
  final ml.MapLibreMapController _c;
  final _UauMapState _state;

  ml.CameraUpdate _conv(g.CameraUpdate u) {
    if (u is g.CameraUpdateNewCameraPosition) {
      final p = u.cameraPosition;
      return ml.CameraUpdate.newCameraPosition(ml.CameraPosition(
          target: _ll(p.target),
          zoom: _zIn(p.zoom),
          bearing: p.bearing,
          tilt: p.tilt.clamp(0, 60).toDouble()));
    }
    if (u is g.CameraUpdateNewLatLngZoom) {
      return ml.CameraUpdate.newLatLngZoom(_ll(u.latLng), _zIn(u.zoom));
    }
    if (u is g.CameraUpdateNewLatLng) return ml.CameraUpdate.newLatLng(_ll(u.latLng));
    if (u is g.CameraUpdateNewLatLngBounds) {
      final b = u.bounds, p = u.padding;
      return ml.CameraUpdate.newLatLngBounds(
          ml.LatLngBounds(southwest: _ll(b.southwest), northeast: _ll(b.northeast)),
          left: p, top: p, right: p, bottom: p);
    }
    if (u is g.CameraUpdateZoomBy) return ml.CameraUpdate.zoomBy(u.amount);
    if (u is g.CameraUpdateZoomIn) return ml.CameraUpdate.zoomIn();
    if (u is g.CameraUpdateZoomOut) return ml.CameraUpdate.zoomOut();
    if (u is g.CameraUpdateZoomTo) return ml.CameraUpdate.zoomTo(_zIn(u.zoom));
    if (u is g.CameraUpdateScrollBy) return ml.CameraUpdate.scrollBy(u.dx, u.dy);
    throw ArgumentError('CameraUpdate sem conversão: $u');
  }

  Future<void> animateCamera(g.CameraUpdate u, {Duration? duration}) async {
    try {
      await _c.animateCamera(_conv(u), duration: duration);
    } catch (e) {
      debugPrint('UauMap animateCamera: $e');
    }
  }

  Future<void> moveCamera(g.CameraUpdate u) async {
    try {
      await _c.moveCamera(_conv(u));
    } catch (e) {
      debugPrint('UauMap moveCamera: $e');
    }
  }

  /// Ponto na tela como o Google dava: pixels de verdade no Android e pontos
  /// no iPhone (quem usa já trata os dois casos).
  Future<g.ScreenCoordinate> getScreenCoordinate(g.LatLng p) async {
    final s = await _c.toScreenLocation(_ll(p));
    final k = Platform.isAndroid ? _state._dpr : 1.0;
    return g.ScreenCoordinate(x: (s.x * k).round(), y: (s.y * k).round());
  }

  Future<g.LatLng> getLatLng(g.ScreenCoordinate s) async {
    final k = Platform.isAndroid ? _state._dpr : 1.0;
    final p = await _c.toLatLng(math.Point(s.x / k, s.y / k));
    return g.LatLng(p.latitude, p.longitude);
  }

  Future<double> getZoomLevel() async => _zOut(_c.cameraPosition?.zoom ?? 3);

  Future<g.LatLngBounds> getVisibleRegion() async {
    final b = await _c.getVisibleRegion();
    return g.LatLngBounds(
        southwest: g.LatLng(b.southwest.latitude, b.southwest.longitude),
        northeast: g.LatLng(b.northeast.latitude, b.northeast.longitude));
  }

  Future<Uint8List?> takeSnapshot() async {
    try {
      return await _c.takeSnapshot();
    } catch (e) {
      debugPrint('UauMap snapshot: $e');
      return null;
    }
  }

  /// Mostra o título do marcador (o "balão" do Google vira um aviso embaixo).
  Future<void> showMarkerInfoWindow(g.MarkerId id) async {
    for (final m in _state.widget.markers) {
      if (m.markerId == id) {
        _state._showInfo(m);
        return;
      }
    }
  }

  void dispose() {}
}

/// Mapa do UauGo. Os parâmetros seguem os do GoogleMap para a troca ser
/// direta; os que não existem aqui (botões do Google) são aceitos e ignorados.
class UauMap extends StatefulWidget {
  const UauMap({
    super.key,
    required this.initialCameraPosition,
    this.markers = const {},
    this.polylines = const {},
    this.onMapCreated,
    this.onLongPress,
    this.onTap,
    this.onCameraMove,
    this.onStyleReady,
    this.padding = EdgeInsets.zero,
    this.dark,
    this.buildingsEnabled = true,
    this.rotateGesturesEnabled = true,
    this.tiltGesturesEnabled = true,
    this.gestureRecognizers = const <Factory<OneSequenceGestureRecognizer>>{},
    // Aceitos só para a troca ser direta (sem efeito no mapa próprio).
    this.myLocationEnabled = false,
    this.myLocationButtonEnabled = false,
    this.zoomControlsEnabled = false,
    this.mapToolbarEnabled = false,
    this.compassEnabled = false,
    this.trafficEnabled = false,
    this.mapType,
    this.style,
  });

  final g.CameraPosition initialCameraPosition;
  final Set<g.Marker> markers;
  final Set<g.Polyline> polylines;
  final void Function(UauMapController)? onMapCreated;
  final void Function(g.LatLng)? onLongPress;
  final void Function(g.LatLng)? onTap;
  final void Function(g.CameraPosition)? onCameraMove;

  /// Estilo carregado e linhas desenhadas (câmera pedida antes disso pode
  /// ser desfeita pelo carregamento: enquadre de novo aqui).
  final VoidCallback? onStyleReady;
  final EdgeInsets padding;

  /// Noite (null = segue o horário: escuro das 18h às 6h).
  final bool? dark;
  final bool buildingsEnabled;
  final bool rotateGesturesEnabled;
  final bool tiltGesturesEnabled;
  final Set<Factory<OneSequenceGestureRecognizer>> gestureRecognizers;
  final bool myLocationEnabled;
  final bool myLocationButtonEnabled;
  final bool zoomControlsEnabled;
  final bool mapToolbarEnabled;
  final bool compassEnabled;
  final bool trafficEnabled;
  final g.MapType? mapType;
  final String? style;

  @override
  State<UauMap> createState() => _UauMapState();
}

class _UauMapState extends State<UauMap> {
  ml.MapLibreMapController? _c;
  UauMapController? _ctrl;
  bool _styleReady = false;
  double _dpr = 1;

  /// Imagens já entregues ao mapa neste estilo (chave → nome).
  final _images = <String>{};
  final _imgSize = <String, Size>{};
  final _markerById = <String, g.Marker>{};
  final _lineById = <String, g.Polyline>{};

  /// Marcador sendo arrastado (markerId → posição do dedo). O MapLibre só
  /// avisa o arrasto; quem move o desenho é o próprio UauMap.
  final _dragPos = <String, g.LatLng>{};
  final _markFeature = <String, Map<String, Object?>>{};

  bool _busy = false, _again = false;

  bool get _dark {
    final d = widget.dark;
    if (d != null) return d;
    final h = DateTime.now().hour;
    return h >= 18 || h < 6;
  }

  String _style() => uauMapStyle(
      dark: _dark,
      buildings: widget.buildingsEnabled,
      offline: OfflineMap.active.value);

  late String _styleJson = _style();

  /// Troca o estilo se mudou (dia/noite, internet caiu ou voltou).
  bool _restyle() {
    final s = _style();
    if (s == _styleJson) return false;
    _styleJson = s;
    _styleReady = false;
    _c?.setStyle(s);
    return true;
  }

  @override
  void initState() {
    super.initState();
    OfflineMap.active.addListener(_restyle);
  }

  @override
  void didUpdateWidget(UauMap old) {
    super.didUpdateWidget(old);
    // O estilo novo chama _onStyle, que redesenha tudo.
    if (_restyle()) return;
    if (old.padding != widget.padding) _applyPadding();
    if (!setEquals(old.markers, widget.markers) ||
        !setEquals(old.polylines, widget.polylines)) {
      _sync();
    }
  }

  void _applyPadding() {
    final c = _c;
    if (c == null) return;
    c.updateContentInsets(widget.padding).catchError((_) {});
  }

  Future<void> _onStyle() async {
    final c = _c;
    if (c == null) return;
    _images.clear();
    _imgSize.clear();
    try {
      await c.addGeoJsonSource('uau-lines', _empty);
      await c.addGeoJsonSource('uau-marks', _empty);
      const cap = 'round';
      // Linhas com toque (rota alternativa, trecho de radar) ficam em camadas
      // interativas; as outras não, para o toque no mapa continuar chegando
      // à tela. As tocáveis sólidas ficam por baixo da rota principal.
      for (final tap in [true, false]) {
        await c.addLineLayer(
            'uau-lines',
            tap ? 'uau-lines-tap' : 'uau-lines',
            const ml.LineLayerProperties(
              lineColor: ['get', 'color'],
              lineWidth: ['get', 'w'],
              lineOpacity: ['get', 'op'],
              lineCap: cap,
              lineJoin: 'round',
              lineSortKey: ['get', 'z'],
            ),
            filter: [
              'all',
              ['!=', ['get', 'dash'], true],
              ['==', ['get', 'tap'], tap],
            ],
            enableInteraction: tap);
      }
      for (final tap in [false, true]) {
        await c.addLineLayer(
            'uau-lines',
            tap ? 'uau-lines-dash-tap' : 'uau-lines-dash',
            const ml.LineLayerProperties(
              lineColor: ['get', 'color'],
              lineWidth: ['get', 'w'],
              lineOpacity: ['get', 'op'],
              lineDasharray: [2, 1.2],
              lineSortKey: ['get', 'z'],
            ),
            filter: [
              'all',
              ['==', ['get', 'dash'], true],
              ['==', ['get', 'tap'], tap],
            ],
            enableInteraction: tap);
      }
      for (final flat in [false, true]) {
        await c.addSymbolLayer(
            'uau-marks',
            flat ? 'uau-marks-flat' : 'uau-marks',
            ml.SymbolLayerProperties(
              iconImage: ['get', 'icon'],
              iconSize: ['get', 'size'],
              iconAnchor: 'top-left',
              iconOffset: ['get', 'off'],
              iconRotate: ['get', 'rot'],
              iconOpacity: ['get', 'op'],
              iconRotationAlignment: flat ? 'map' : 'viewport',
              iconPitchAlignment: flat ? 'map' : 'viewport',
              iconAllowOverlap: true,
              iconIgnorePlacement: true,
              symbolSortKey: ['get', 'z'],
            ),
            filter: ['==', ['get', 'flat'], flat]);
      }
      _styleReady = true;
      _applyPadding();
      await _sync();
      widget.onStyleReady?.call();
    } catch (e) {
      debugPrint('UauMap estilo: $e');
    }
  }

  static const _empty = {'type': 'FeatureCollection', 'features': <Object>[]};

  /// Redesenha linhas e marcadores (uma chamada por fonte). Se chegar
  /// mudança no meio, faz mais uma passada no fim.
  Future<void> _sync() async {
    final c = _c;
    if (c == null || !_styleReady) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final lines = <Object>[];
        _lineById.clear();
        for (final l in widget.polylines) {
          if (!l.visible || l.points.length < 2) continue;
          final lid = 'l|${l.polylineId.value}';
          _lineById[lid] = l;
          lines.add({
            'type': 'Feature',
            'id': lid,
            'properties': {
              'tap': l.onTap != null,
              'color': _hex(l.color),
              'op': l.color.a,
              'w': l.width.toDouble(),
              'z': l.zIndex,
              'dash': l.patterns.isNotEmpty,
            },
            'geometry': {
              'type': 'LineString',
              'coordinates': [for (final p in l.points) [p.longitude, p.latitude]],
            },
          });
        }
        final marks = <Object>[];
        _markerById.clear();
        _markFeature.clear();
        for (final m in widget.markers) {
          if (!m.visible) continue;
          final img = await _image(c, m.icon);
          if (img == null) continue;
          final size = _imgSize[img]!;
          final scale = _logical(m.icon, size) / size.width;
          final id = 'm|${m.markerId.value}';
          _markerById[id] = m;
          final pos = _dragPos[m.markerId.value] ?? m.position;
          final f = <String, Object?>{
            'type': 'Feature',
            'id': id,
            'properties': {
              'icon': img,
              'size': scale,
              // Âncora do Google (fração da imagem) → deslocamento em pixels
              // da imagem a partir do canto de cima à esquerda.
              'off': [-m.anchor.dx * size.width, -m.anchor.dy * size.height],
              'rot': m.rotation,
              'op': m.alpha,
              'z': m.zIndex,
              'flat': m.flat,
              'draggable': m.draggable,
            },
            'geometry': {
              'type': 'Point',
              'coordinates': [pos.longitude, pos.latitude],
            },
          };
          _markFeature[id] = f;
          marks.add(f);
        }
        if (!mounted || _c != c) return;
        await c.setGeoJsonSource(
            'uau-lines', {'type': 'FeatureCollection', 'features': lines});
        await c.setGeoJsonSource(
            'uau-marks', {'type': 'FeatureCollection', 'features': marks});
      } while (_again && mounted);
    } catch (e) {
      debugPrint('UauMap desenho: $e');
    } finally {
      _busy = false;
    }
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  /// Largura do ícone na tela (pontos), como o Google mostraria.
  double _logical(g.BitmapDescriptor d, Size px) {
    if (d is g.BytesMapBitmap) {
      if (d.width != null) return d.width!;
      if (d.height != null) return d.height! * px.width / px.height;
      return px.width / d.imagePixelRatio;
    }
    if (d is g.DefaultMarker) return _pinW;
    return px.width / _dpr;
  }

  static final _bytesKey = Expando<String>();

  /// Entrega a imagem do marcador ao mapa (uma vez por desenho diferente) e
  /// devolve o nome dela.
  Future<String?> _image(ml.MapLibreMapController c, g.BitmapDescriptor d) async {
    String key;
    Uint8List? bytes;
    if (d is g.BytesMapBitmap) {
      bytes = d.byteData;
      key = _bytesKey[bytes] ??= 'b${_quickHash(bytes)}';
    } else if (d is g.DefaultMarker) {
      key = 'pin${(d.hue ?? 0).round()}';
    } else {
      // Outros tipos não são usados no app: pino padrão.
      key = 'pin0';
      d = const g.DefaultMarker();
    }
    if (_images.contains(key)) return key;
    if (d is g.DefaultMarker) bytes = await _pinPng((d.hue ?? 0).toDouble());
    if (bytes == null) return null;
    final size = _pngSize(bytes);
    if (size == null) return null;
    await c.addImage(key, bytes, false, 1);
    _images.add(key);
    _imgSize[key] = size;
    // Limita a memória: marcadores que mudam a cada quadro (moto girando)
    // geram muitas imagens; o mapa guarda só as recentes.
    if (_images.length > 400) {
      _images.clear();
      _imgSize.clear();
      _images.add(key);
      _imgSize[key] = size;
    }
    return key;
  }

  static String _quickHash(Uint8List b) {
    var h = b.length;
    final step = math.max(1, b.length ~/ 512);
    for (var i = 0; i < b.length; i += step) {
      h = (h * 31 + b[i]) & 0x3fffffff;
    }
    // O fim do PNG costuma variar pouco; os últimos 64 bytes ajudam.
    for (var i = math.max(0, b.length - 64); i < b.length; i++) {
      h = (h * 31 + b[i]) & 0x3fffffff;
    }
    return h.toRadixString(36);
  }

  static Size? _pngSize(Uint8List b) {
    if (b.length < 24 || b[0] != 0x89 || b[1] != 0x50) return null;
    final d = ByteData.sublistView(b);
    return Size(d.getUint32(16).toDouble(), d.getUint32(20).toDouble());
  }

  static const _pinW = 28.0, _pinH = 40.0;

  /// Pino no formato do Google, na cor pedida (matiz 0–360).
  Future<Uint8List?> _pinPng(double hue) async {
    final k = _dpr.clamp(1, 4).toDouble();
    final w = _pinW * k, h = _pinH * k;
    final rec = ui.PictureRecorder();
    final cv = Canvas(rec);
    final color = HSVColor.fromAHSV(1, hue % 360, 0.85, 0.95).toColor();
    final r = w / 2;
    final path = Path()
      ..moveTo(w / 2, h)
      ..cubicTo(w * 0.35, h * 0.72, 0, h * 0.55, 0, r)
      ..arcToPoint(Offset(w, r), radius: Radius.circular(r))
      ..cubicTo(w, h * 0.55, w * 0.65, h * 0.72, w / 2, h)
      ..close();
    cv.drawPath(path.shift(Offset(0, k)), Paint()..color = Colors.black26);
    cv.drawPath(path, Paint()..color = color);
    cv.drawPath(
        path,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = k);
    cv.drawCircle(Offset(w / 2, r), r * 0.36, Paint()..color = Colors.black38);
    final img = await rec.endRecording().toImage(w.ceil(), (h + k).ceil());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  void _onFeatureTap(math.Point<double> pt, ml.LatLng ll, String id,
      String layerId, ml.Annotation? a) {
    final l = _lineById[id];
    if (l != null) {
      l.onTap?.call();
      return;
    }
    final m = _markerById[id];
    if (m == null) return;
    if (m.onTap != null) {
      m.onTap!();
    } else {
      _showInfo(m);
    }
  }

  /// Arrasto de um marcador `draggable` (bolinhas e paradas da prévia da
  /// rota): move o desenho junto com o dedo e repassa à tela.
  void _onFeatureDrag(math.Point<double> pt, ml.LatLng origin, ml.LatLng cur,
      ml.LatLng delta, String id, ml.Annotation? a, ml.DragEventType type) {
    final m = _markerById[id];
    if (m == null || !m.draggable) return;
    final q = g.LatLng(cur.latitude, cur.longitude);
    final key = m.markerId.value;
    if (type == ml.DragEventType.end) {
      _dragPos.remove(key);
    } else {
      if (type == ml.DragEventType.start) m.onDragStart?.call(q);
      _dragPos[key] = q;
    }
    final f = _markFeature[id];
    final c = _c;
    if (f != null && c != null) {
      f['geometry'] = {
        'type': 'Point',
        'coordinates': [q.longitude, q.latitude],
      };
      c.setGeoJsonFeature('uau-marks', f).catchError((_) {});
    }
    if (type == ml.DragEventType.end) {
      m.onDragEnd?.call(q);
    } else {
      m.onDrag?.call(q);
    }
  }

  void _showInfo(g.Marker m) {
    if (m.infoWindow.title == null || !mounted) return;
    final t = [m.infoWindow.title, m.infoWindow.snippet]
        .whereType<String>()
        .join('\n');
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 3)));
  }

  @override
  void dispose() {
    OfflineMap.active.removeListener(_restyle);
    _c?.onFeatureTapped.remove(_onFeatureTap);
    _c?.onFeatureDrag.remove(_onFeatureDrag);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _dpr = MediaQuery.devicePixelRatioOf(context);
    final p = widget.initialCameraPosition;
    return ml.MapLibreMap(
      styleString: _styleJson,
      initialCameraPosition: ml.CameraPosition(
          target: _ll(p.target),
          zoom: _zIn(p.zoom),
          bearing: p.bearing,
          tilt: p.tilt.clamp(0, 60).toDouble()),
      compassEnabled: false,
      logoEnabled: false,
      attributionButtonPosition: ml.AttributionButtonPosition.bottomLeft,
      rotateGesturesEnabled: widget.rotateGesturesEnabled,
      tiltGesturesEnabled: widget.tiltGesturesEnabled,
      gestureRecognizers: widget.gestureRecognizers,
      trackCameraPosition: widget.onCameraMove != null,
      onMapCreated: (c) {
        _c = c;
        c.onFeatureTapped.add(_onFeatureTap);
        c.onFeatureDrag.add(_onFeatureDrag);
        final u = UauMapController._(c, this);
        _ctrl = u;
        widget.onMapCreated?.call(u);
      },
      onStyleLoadedCallback: _onStyle,
      onMapLongClick: widget.onLongPress == null
          ? null
          : (_, ll) => widget.onLongPress!(g.LatLng(ll.latitude, ll.longitude)),
      onMapClick: widget.onTap == null
          ? null
          : (_, ll) => widget.onTap!(g.LatLng(ll.latitude, ll.longitude)),
      onCameraMove: widget.onCameraMove == null
          ? null
          : (c) => widget.onCameraMove!(g.CameraPosition(
              target: g.LatLng(c.target.latitude, c.target.longitude),
              zoom: _zOut(c.zoom),
              bearing: c.bearing,
              tilt: c.tilt)),
    );
  }

  // Mantém o controle vivo enquanto o mapa existe.
  UauMapController? get controller => _ctrl;
}
