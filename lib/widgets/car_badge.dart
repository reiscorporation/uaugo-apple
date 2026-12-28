// ============================================================================
// car_badge.dart — Desenho do veículo para a tela do carro, sem placa de vídeo
//
// O que faz: Monta em PNG o mesmo desenho do mapa (veículo na cor escolhida ou
//   a foto num círculo) usando só o processador. 28/12 (fotos do Ricardo): o
//   desenho vinha da memória de vídeo e, depois do 3D e da tela dividida, saía
//   embaralhado ou com as metades trocadas no Android Auto.
// Quem usa: bike_marker.dart (carBadgePng).
// Onde mexer: o visual de referência é o _paintBadge do bike_marker.dart.
// ============================================================================

import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'vehicle_sprite.dart' show recolorPixels;

const _size = 132;
const _blue = (66, 133, 244);

img.Image _rgba(Uint8List file) {
  final i = img.decodeImage(file);
  if (i == null) throw const FormatException('imagem do veículo');
  return i.convert(format: img.Format.uint8, numChannels: 4);
}

/// Veículo do app ([sprite] e a [mask] da pintura) na cor [color] (ARGB).
Uint8List cpuSpriteBadge(({Uint8List sprite, Uint8List mask, int color}) a) {
  final s = _rgba(a.sprite);
  final m = _rgba(a.mask);
  final painted = img.Image.fromBytes(
      width: s.width,
      height: s.height,
      bytes: recolorPixels(s.getBytes(order: img.ChannelOrder.rgba),
              m.getBytes(order: img.ChannelOrder.rgba), a.color)
          .buffer,
      numChannels: 4,
      order: img.ChannelOrder.rgba);
  const box = 128;
  final k = min((box - 8) / s.width, (box - 10) / s.height);
  final w = (s.width * k).round(), h = (s.height * k).round();
  final small = img.copyResize(painted,
      width: w, height: h, interpolation: img.Interpolation.average);
  final left = (_size - w) ~/ 2, top = _size ~/ 2 - 6 + box ~/ 2 - h - 6;

  final out = img.Image(width: _size, height: _size, numChannels: 4);
  // Anel azul no chão.
  final cx = _size / 2, cy = top + h - 4.0;
  final rx = w * 0.95 / 2 + 3, ry = 14.0;
  for (final p in out) {
    final dx = (p.x + 0.5 - cx) / rx, dy = (p.y + 0.5 - cy) / ry;
    final d = sqrt(dx * dx + dy * dy);
    if (d <= 1) p.setRgba(_blue.$1, _blue.$2, _blue.$3, d > 0.86 ? 255 : 140);
  }
  // Contorno claro em volta do veículo.
  final halo = img.Image(width: _size, height: _size, numChannels: 4);
  img.compositeImage(halo, small, dstX: left, dstY: top);
  for (final p in halo) {
    p.setRgba(255, 255, 255, p.a);
  }
  final soft = img.gaussianBlur(halo, radius: 3);
  for (final p in soft) {
    p.setRgba(255, 255, 255, p.a * 0.9);
  }
  img.compositeImage(out, soft);
  img.compositeImage(out, small, dstX: left, dstY: top);
  return img.encodePng(out);
}

/// Foto do veículo num círculo com borda azul.
Uint8List cpuPhotoBadge(Uint8List file) {
  final photo = img.bakeOrientation(_rgba(file));
  const r = 58.0;
  final sq = img.copyResizeCropSquare(photo,
      size: (r * 2).toInt(), interpolation: img.Interpolation.average);
  final out = img.Image(width: _size, height: _size, numChannels: 4);
  const c = _size / 2;
  for (final p in out) {
    final d = sqrt(pow(p.x + 0.5 - c, 2) + pow(p.y + 0.5 - c, 2));
    if (d < r) {
      final q = sq.getPixel((p.x - (c - r)).toInt().clamp(0, sq.width - 1),
          (p.y - (c - r)).toInt().clamp(0, sq.height - 1));
      p.setRgba(q.r, q.g, q.b, 255);
    } else if (d < r + 7) {
      p.setRgba(_blue.$1, _blue.$2, _blue.$3,
          (255 * (r + 7 - d).clamp(0.0, 1.0)).round());
    }
  }
  return img.encodePng(out);
}
