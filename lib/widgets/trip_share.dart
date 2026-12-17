// ============================================================================
// trip_share.dart — Compartilhar a viagem
//
// O que faz: Gera a imagem para redes sociais (mapa + números), salva na
//   galeria e o arquivo GPX (Strava etc.), e abre o compartilhar do celular.
//   Também o GIF da rota acelerada (buildRouteGif) e o JPEG para a comunidade.
// Quem usa: HistoryScreen e CommunityPostSheet.
// Onde mexer: Layout da imagem: buildShareImage (1080x1350); GIF: buildRouteGif
//   (velocidade em logic/route_gif.dart).
// ============================================================================

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as im;
import '../map/uau_map.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:google_maps_flutter/google_maps_flutter.dart'
    show CameraUpdate, LatLng, LatLngBounds;

import '../logic/geo.dart';
import '../services/brand_service.dart';
import '../logic/itinerary.dart';
import '../logic/route_gif.dart';
import '../services/profile_service.dart';
import 'bike_marker.dart' show bikeBadgePng;
import '../models/trip_record.dart';
import '../l10n/i18n.dart';

/// Data para a imagem: "05/10/2026".
String _date(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

/// Imagem para redes sociais (1080 x 1350): mapa com o caminho feito em
/// cima e, embaixo, o título, a data e os números da viagem.
/// Fundo do mapa e o caminho feito em pixels dessa imagem.
typedef MapShot = ({ui.Image image, List<(double, double)> path});

/// Foto do mapa da tela com o caminho projetado nela. No iPhone a foto do
/// MapLibre vem do "snapshotter" (só o estilo, sem a linha da viagem) e às
/// vezes falha: aí o app desenha um fundo próprio com o caminho (10/12).
Future<MapShot?> _mapShot(TripRecord t, UauMapController? map,
    {double devicePixelRatio = 1}) async {
  final track = [
    for (final p in removeGpsSpikes(
        [for (final p in decodePolyline(t.trackPolyline)) (p.latitude, p.longitude)]))
      LatLng(p.$1, p.$2)
  ];
  if (track.length < 2) return null;
  final step = (track.length / 150).ceil().clamp(1, 1 << 30);
  final sample = [for (var i = 0; i < track.length; i += step) track[i], track.last];
  if (map != null) {
    try {
      // Enquadra o caminho feito e espera as ruas carregarem antes da foto.
      var s = sample.first.latitude, n = s, w = sample.first.longitude, e = w;
      for (final p in sample) {
        s = min(s, p.latitude); n = max(n, p.latitude);
        w = min(w, p.longitude); e = max(e, p.longitude);
      }
      await map.moveCamera(CameraUpdate.newLatLngBounds(
          LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)), 60));
      await Future.delayed(const Duration(milliseconds: 1500));
      final png = await map.takeSnapshot();
      if (png != null) {
        final full = (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;
        if (await _blank(full)) throw StateError('foto do mapa vazia');
        // Corta a faixa do crédito do MapLibre embaixo (tampava o mapa); o
        // crédito vai pequeno na imagem/GIF.
        final cut = (full.height * 0.1).round();
        final rec = ui.PictureRecorder();
        Canvas(rec).drawImageRect(
            full,
            Rect.fromLTWH(0, 0, full.width.toDouble(), (full.height - cut).toDouble()),
            Rect.fromLTWH(0, 0, full.width.toDouble(), (full.height - cut).toDouble()),
            Paint());
        final snap = await rec.endRecording().toImage(full.width, full.height - cut);
        final pts = <(double, double)>[];
        for (final p in sample) {
          final c = await map.getScreenCoordinate(p);
          pts.add((c.x.toDouble(), c.y.toDouble()));
        }
        // Android dá pixels de verdade (como o snapshot); iOS, pontos: ajusta.
        final maxX = pts.map((p) => p.$1).reduce((a, b) => a > b ? a : b);
        final maxY = pts.map((p) => p.$2).reduce((a, b) => a > b ? a : b);
        final dpr = devicePixelRatio > 1 &&
                maxX <= snap.width / devicePixelRatio * 1.02 &&
                maxY <= snap.height / devicePixelRatio * 1.02
            ? devicePixelRatio
            : 1.0;
        final minX = pts.map((p) => p.$1).reduce(min), minY = pts.map((p) => p.$2).reduce(min);
        final cam = await map.getVisibleRegion();
        debugPrint('Compartilhar: foto ${snap.width}x${snap.height} dpr=$dpr '
            'pts x $minX..$maxX y $minY..$maxY visivel $cam');
        return (image: snap, path: [for (final p in pts) (p.$1 * dpr, p.$2 * dpr)]);
      }
    } catch (e) {
      debugPrint('Compartilhar: foto do mapa falhou ($e), usando fundo próprio');
    }
  }
  return _ownBackground(sample);
}

/// A foto veio vazia (transparente ou de uma cor só: mapa ainda sem
/// ruas desenhadas)? Olha uma amostra de ~2.500 pontos.
Future<bool> _blank(ui.Image img) async {
  final d = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (d == null) return true;
  final n = img.width * img.height;
  if (n == 0) return true;
  final step = max(1, n ~/ 2500);
  int? first;
  var transparent = 0, same = 0, total = 0;
  for (var i = 0; i < n; i += step) {
    final px = d.getUint32(i * 4);
    total++;
    if ((px & 0xFF) < 16) transparent++;
    first ??= px;
    if (px == first) same++;
  }
  return transparent > total * 0.9 || same > total * 0.97;
}

/// Fundo próprio (marinho com quadriculado) com o caminho centralizado,
/// projeção de Mercator. 1080 x 1000.
Future<MapShot> _ownBackground(List<LatLng> pts) async {
  const w = 1080.0, h = 1000.0, pad = 110.0;
  double my(double lat) {
    final r = lat * pi / 180;
    return log(tan(pi / 4 + r / 2)) * 180 / pi;
  }
  final xs = [for (final p in pts) p.longitude];
  final ys = [for (final p in pts) my(p.latitude)];
  final x0 = xs.reduce(min), x1 = xs.reduce(max);
  final y0 = ys.reduce(min), y1 = ys.reduce(max);
  final span = max(max(x1 - x0, y1 - y0), 1e-4);
  final k = min((w - 2 * pad) / max(x1 - x0, span * 0.01),
      (h - 2 * pad) / max(y1 - y0, span * 0.01));
  final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
  final path = [
    for (var i = 0; i < pts.length; i++)
      (w / 2 + (xs[i] - cx) * k, h / 2 - (ys[i] - cy) * k)
  ];
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, const Rect.fromLTWH(0, 0, w, h));
  c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF0F1B2D));
  final grid = Paint()
    ..color = const Color(0x1AFFFFFF)
    ..strokeWidth = 1;
  for (var x = 0.0; x <= w; x += 60) {
    c.drawLine(Offset(x, 0), Offset(x, h), grid);
  }
  for (var y = 0.0; y <= h; y += 60) {
    c.drawLine(Offset(0, y), Offset(w, y), grid);
  }
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  return (image: img, path: path);
}

/// Linha do caminho feito (contorno claro + azul), início e fim.
void _drawPath(Canvas c, List<Offset> p) {
  if (p.length < 2) return;
  final path = Path()..moveTo(p.first.dx, p.first.dy);
  for (final o in p.skip(1)) {
    path.lineTo(o.dx, o.dy);
  }
  Paint line(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  c.drawPath(path, line(Colors.white, 16));
  c.drawPath(path, line(const Color(0xFF1A4FD6), 9));
  c.drawCircle(p.first, 14, Paint()..color = Colors.white);
  c.drawCircle(p.first, 9, Paint()..color = const Color(0xFF2E7D32));
  c.drawCircle(p.last, 14, Paint()..color = Colors.white);
  c.drawCircle(p.last, 9, Paint()..color = const Color(0xFFFF7A1A));
}

/// Imagem da viagem a partir do mapa da tela (ou do fundo próprio).
Future<Uint8List> buildTripImage(TripRecord t, UauMapController? map,
        {double devicePixelRatio = 1}) async =>
    buildShareImage(t, await _mapShot(t, map, devicePixelRatio: devicePixelRatio));

Future<Uint8List> buildShareImage(TripRecord t, MapShot? shot) async {
  const w = 1080.0, h = 1350.0, mapH = 1000.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, const Rect.fromLTWH(0, 0, w, h));
  c.drawRect(const Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFF1B120E));

  // Mapa (recorte "cover" no topo) e o caminho por cima.
  if (shot != null) {
    final img = shot.image;
    final s = (w / img.width) > (mapH / img.height)
        ? w / img.width
        : mapH / img.height;
    final sw = w / s, sh = mapH / s;
    final ox = (img.width - sw) / 2, oy = (img.height - sh) / 2;
    c.save();
    c.clipRect(const Rect.fromLTWH(0, 0, w, mapH));
    c.drawImageRect(
        img,
        Rect.fromLTWH(ox, oy, sw, sh),
        const Rect.fromLTWH(0, 0, w, mapH),
        Paint()..filterQuality = FilterQuality.high);
    _drawPath(c, [for (final p in shot.path) Offset((p.$1 - ox) * s, (p.$2 - oy) * s)]);
    c.restore();
  }

  // Logo do app no canto do mapa.
  try {
    final logo = Uint8List.fromList(await BrandService.bytes('comboio_logo'));
    final li = (await (await ui.instantiateImageCodec(logo,
                targetWidth: 150))
            .getNextFrame())
        .image;
    c.drawImage(li, const Offset(30, 30), Paint());
  } catch (_) {}

  /// Escreve um texto na imagem (uma linha, com "…" se não couber).
  void text(String s, double x, double y, double size,
      {Color color = Colors.white, FontWeight weight = FontWeight.w600,
      double maxW = w - 120}) {
    final tp = TextPainter(
      text: TextSpan(
          text: s,
          style: TextStyle(
              color: color, fontSize: size, fontWeight: weight)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxW);
    tp.paint(c, Offset(x, y));
  }

  if (shot != null) {
      text('© OpenStreetMap', w - 230, mapH - 36, 20,
          color: Colors.white70, weight: FontWeight.w500, maxW: 220);
  }
  text(t.title, 60, mapH + 30, 52, weight: FontWeight.w800);
  text('${_date(t.startedAt)} · ${formatTime(t.startedAt)}–${formatTime(t.endedAt)}',
      60, mapH + 98, 32, color: const Color(0xFFFFCC80));
  final stats = [
    (formatDistance(t.distanceM.round()), 'percorridos'),
    (formatDuration(t.movingS), tr('em movimento')),
    ('${t.avgKmh.round()} km/h', tr('média')),
    ('${t.maxKmh.round()} km/h', tr('máxima')),
  ];
  for (var i = 0; i < stats.length; i++) {
    final x = 60 + i * (w - 120) / 4;
    text(stats[i].$1, x, mapH + 175, 40,
        weight: FontWeight.w900, maxW: (w - 120) / 4 - 10);
    text(stats[i].$2, x, mapH + 228, 26,
        color: Colors.white70, maxW: (w - 120) / 4 - 10);
  }
  text(tr('UauGo · HelpAITech'), 60, h - 60, 24, color: Colors.white54);

  final pic = rec.endRecording();
  final out = await pic.toImage(w.toInt(), h.toInt());
  final bytes = await out.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// Arquivo GPX (aceito por Strava, Google Earth, Wikiloc...).
String buildGpx(TripRecord t) {
  final pts = decodePolyline(t.trackPolyline);
  /// Escapa caracteres especiais do XML (GPX).
  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="UauGo" '
        'xmlns="http://www.topografix.com/GPX/1/1">')
    ..writeln('  <metadata><name>${esc(t.title)}</name>'
        '<time>${t.startedAt.toUtc().toIso8601String()}</time></metadata>')
    ..writeln('  <trk><name>${esc(t.title)}</name><trkseg>');
  for (final p in pts) {
    b.writeln('    <trkpt lat="${p.latitude.toStringAsFixed(6)}" lon="${p.longitude.toStringAsFixed(6)}"/>');
  }
  b
    ..writeln('  </trkseg></trk>')
    ..writeln('</gpx>');
  return b.toString();
}

/// Gera a imagem, salva na galeria e abre o compartilhar.
Future<void> shareTrip(BuildContext context, TripRecord t,
    UauMapController? map) async {
  final messenger = ScaffoldMessenger.of(context);
  final img = await buildTripImage(t, map,
      devicePixelRatio: MediaQuery.of(context).devicePixelRatio);
  final dir = await getTemporaryDirectory();
  final name = 'comboio_${t.startedAt.millisecondsSinceEpoch}';
  final imgFile = File('${dir.path}/$name.png');
  await imgFile.writeAsBytes(img, flush: true);
  final gpxFile = File('${dir.path}/$name.gpx');
  await gpxFile.writeAsString(buildGpx(t), flush: true);
  try {
    await Gal.putImage(imgFile.path, album: 'UauGo');
    messenger.showSnackBar(SnackBar(
        content: Text(tr('Imagem salva na galeria (álbum UauGo)'))));
  } catch (e) {
    messenger.showSnackBar(
        SnackBar(content: Text(tr('Não foi possível salvar na galeria: {0}', [e]))));
  }
  await SharePlus.instance.share(ShareParams(
    files: [
      XFile(imgFile.path, mimeType: 'image/png'),
      XFile(gpxFile.path, mimeType: 'application/gpx+xml'),
    ],
    text: tr('{0} · {1} percorridos com o UauGo', [t.title, formatDistance(t.distanceM.round())]),
  ));
}

/// Imagem da viagem (PNG) em JPEG, como a comunidade aceita (até ~600 KB).
Future<Uint8List> shareImageJpeg(Uint8List png) => compute(_toJpeg, png);

Uint8List _toJpeg(Uint8List png) {
  var image = im.decodePng(png)!;
  var q = 85;
  var out = im.encodeJpg(image, quality: q);
  while (out.length > 560 * 1024 && q > 50) {
    q -= 10;
    out = im.encodeJpg(image, quality: q);
  }
  if (out.length > 560 * 1024) {
    image = im.copyResize(image, width: 864);
    out = im.encodeJpg(image, quality: 75);
  }
  return out;
}

/// GIF da viagem: o caminho feito sendo percorrido bem acelerado (50x o
/// tempo em movimento, 3 a 12 s) sobre o mapa que está na tela, com o logo
/// e o nome da viagem embaixo. null se o mapa não estiver pronto.
Future<Uint8List?> buildRouteGif(TripRecord t, UauMapController? map,
    {double devicePixelRatio = 1}) async {
  final shot = await _mapShot(t, map, devicePixelRatio: devicePixelRatio);
  if (shot == null) return null;
  final snap = shot.image;

  // Fundo: o mapa (480 de largura) e uma faixa com o logo e o nome.
  const w = 480.0, band = 92.0;
  final k = w / snap.width;
  final mapH = (snap.height * k).clamp(200.0, 640.0);
  final h = mapH + band;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
  c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF0F1B2D));
  c.drawImageRect(snap, Rect.fromLTWH(0, 0, snap.width.toDouble(), mapH / k),
      Rect.fromLTWH(0, 0, w, mapH), Paint()..filterQuality = FilterQuality.medium);
  try {
    final logo = Uint8List.fromList(await BrandService.bytes('comboio_logo'));
    final li = (await (await ui.instantiateImageCodec(logo,
                targetWidth: 64))
            .getNextFrame())
        .image;
    c.drawImage(li, Offset(14, mapH + (band - li.height) / 2), Paint());
  } catch (_) {}
  void text(String s, double y, double size, Color color, {bool bold = false}) {
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(maxLines: 1, ellipsis: '…'))
      ..pushStyle(ui.TextStyle(
          color: color,
          fontSize: size,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500))
      ..addText(s);
    final para = pb.build()..layout(const ui.ParagraphConstraints(width: w - 100));
    c.drawParagraph(para, Offset(90, y));
  }
  text(t.title, mapH + 16, 22, Colors.white, bold: true);
  final credit = (ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: TextAlign.right))
        ..pushStyle(ui.TextStyle(color: Colors.white38, fontSize: 10))
        ..addText('© OpenStreetMap'))
      .build()
    ..layout(const ui.ParagraphConstraints(width: 120));
  c.drawParagraph(credit, Offset(w - 128, h - 16));
  text('${formatDistance(t.distanceM.round())} · ${formatDuration(t.movingS)} · ${_date(t.startedAt)}',
      mapH + 50, 16, Colors.white70);
  final bg = await rec.endRecording().toImage(w.round(), h.round());
  final raw = (await bg.toByteData(format: ui.ImageByteFormat.rawRgba))!;

  final path = [for (final p in shot.path) (p.$1 * k, p.$2 * k)];
  final plan = gifPlan(t.movingS);
  // O veículo escolhido pelo piloto (foto ou ícone, o mesmo do mapa e do
  // Android Auto) é quem percorre a rota no GIF.
  const iconSize = 56;
  Uint8List? icon;
  try {
    final badge = await bikeBadgePng(await ProfileService.load());
    final bi = (await (await ui.instantiateImageCodec(badge,
                targetWidth: iconSize, targetHeight: iconSize))
            .getNextFrame())
        .image;
    icon = (await bi.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
  } catch (_) {}
  return compute(
      encodeRouteGif,
      RouteGifInput(raw.buffer.asUint8List(), w.round(), h.round(), path,
          plan.frames, plan.delayCs,
          iconRgba: icon, iconSize: icon == null ? 0 : iconSize));
}

/// Gera o GIF, salva na galeria e abre o compartilhar.
Future<void> shareRouteGif(BuildContext context, TripRecord t,
    UauMapController? map) async {
  final messenger = ScaffoldMessenger.of(context);
  final dpr = MediaQuery.of(context).devicePixelRatio;
  messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 30),
      content: Text(tr('Criando o GIF da rota… pode levar alguns segundos'))));
  final gif = await buildRouteGif(t, map, devicePixelRatio: dpr);
  messenger.hideCurrentSnackBar();
  if (gif == null) {
    messenger.showSnackBar(SnackBar(
        content: Text(tr('Não foi possível criar o GIF (mapa ou caminho da viagem indisponível).'))));
    return;
  }
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/uaugo_rota_${t.startedAt.millisecondsSinceEpoch}.gif');
  await f.writeAsBytes(gif, flush: true);
  try {
    await Gal.putImage(f.path, album: 'UauGo');
    messenger.showSnackBar(
        SnackBar(content: Text(tr('GIF salvo na galeria (álbum UauGo)'))));
  } catch (_) {}
  await SharePlus.instance.share(ShareParams(
    files: [XFile(f.path, mimeType: 'image/gif')],
    text: tr('{0} · {1} percorridos com o UauGo', [t.title, formatDistance(t.distanceM.round())]),
  ));
}
