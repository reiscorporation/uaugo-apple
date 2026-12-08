// Minimapa da expedição (08/12, pedido do Ricardo): a rota inteira, como no
// mapa de corrida dos jogos, com um pontinho para cada piloto. Tocar num
// pontinho mostra o nome do piloto por alguns segundos.
//
// Onde mexer: cores e tamanhos em _MiniPainter; o toque em _onTap.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// Um piloto no minimapa.
class MiniRider {
  const MiniRider(this.id, this.name, this.lat, this.lng, this.color,
      {this.me = false, this.stale = false});
  final String id;
  final String name;
  final double lat, lng;
  final Color color;
  final bool me;
  final bool stale;
}

class ExpeditionMiniMap extends StatefulWidget {
  const ExpeditionMiniMap({
    super.key,
    required this.route,
    required this.riders,
    this.width = 140,
    this.height = 104,
    this.onClose,
    this.meLabel = 'Você',
  });

  final List<(double, double)> route;
  final List<MiniRider> riders;
  final double width, height;
  final VoidCallback? onClose;
  final String meLabel;

  @override
  State<ExpeditionMiniMap> createState() => _ExpeditionMiniMapState();
}

class _ExpeditionMiniMapState extends State<ExpeditionMiniMap> {
  String? _shownId;
  Timer? _hide;
  List<(double, double)>? _routeOf;
  List<(double, double)> _simple = const [];

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  /// Rota com no máximo ~300 pontos (desenhar 10 mil pontos a cada 2 s
  /// pesaria à toa num quadradinho).
  List<(double, double)> get _route {
    if (!identical(_routeOf, widget.route)) {
      _routeOf = widget.route;
      final r = widget.route;
      final step = max(1, r.length ~/ 300);
      _simple = [for (var i = 0; i < r.length; i += step) r[i], if (r.isNotEmpty) r.last];
    }
    return _simple;
  }

  void _onTap(TapUpDetails d, _Frame f) {
    MiniRider? best;
    var bestD = 22.0;
    for (final r in widget.riders) {
      final p = f.toPx(r.lat, r.lng);
      final dd = (p - d.localPosition).distance;
      if (dd < bestD) {
        bestD = dd;
        best = r;
      }
    }
    setState(() => _shownId = best?.id);
    _hide?.cancel();
    if (best != null) {
      _hide = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _shownId = null);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _Frame.of(_route, widget.riders, Size(widget.width, widget.height));
    return Semantics(
      label: 'Minimapa da expedição',
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
            child: GestureDetector(
              onTapUp: (d) => _onTap(d, f),
              child: CustomPaint(
                painter: _MiniPainter(
                  route: _route,
                  riders: widget.riders,
                  frame: f,
                  shownId: _shownId,
                  meLabel: widget.meLabel,
                ),
              ),
            ),
          ),
          if (widget.onClose != null)
            Positioned(
              right: -8,
              top: -8,
              child: GestureDetector(
                onTap: widget.onClose,
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F1B2D),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: const Icon(Icons.close, size: 15, color: Colors.white),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Conversão lat/lng -> pixels do quadradinho (mesma escala nos dois eixos).
class _Frame {
  _Frame(this.minLat, this.minLng, this.scale, this.ox, this.oy, this.k);
  final double minLat, minLng, scale, ox, oy, k;

  static _Frame of(List<(double, double)> route, List<MiniRider> riders, Size size) {
    var s = 90.0, n = -90.0, w = 180.0, e = -180.0;
    void add(double la, double lo) {
      s = min(s, la); n = max(n, la); w = min(w, lo); e = max(e, lo);
    }
    for (final p in route) {
      add(p.$1, p.$2);
    }
    for (final r in riders) {
      add(r.lat, r.lng);
    }
    if (s > n) {
      s = n = 0;
      w = e = 0;
    }
    final k = cos((s + n) / 2 * pi / 180);
    const pad = 12.0;
    final spanX = max((e - w) * k, 1e-5);
    final spanY = max(n - s, 1e-5);
    final scale = min((size.width - 2 * pad) / spanX, (size.height - 2 * pad) / spanY);
    final ox = (size.width - spanX * scale) / 2;
    final oy = (size.height - spanY * scale) / 2;
    return _Frame(s, w, scale, ox, oy + spanY * scale, k);
  }

  Offset toPx(double lat, double lng) =>
      Offset(ox + (lng - minLng) * k * scale, oy - (lat - minLat) * scale);
}

class _MiniPainter extends CustomPainter {
  _MiniPainter({
    required this.route,
    required this.riders,
    required this.frame,
    required this.shownId,
    required this.meLabel,
  });

  final List<(double, double)> route;
  final List<MiniRider> riders;
  final _Frame frame;
  final String? shownId;
  final String meLabel;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12));
    canvas.drawRRect(bg, Paint()..color = const Color(0xD90F1B2D));
    canvas.drawRRect(
        bg,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withAlpha(150));
    if (route.length >= 2) {
      final path = Path();
      final p0 = frame.toPx(route.first.$1, route.first.$2);
      path.moveTo(p0.dx, p0.dy);
      for (final p in route.skip(1)) {
        final q = frame.toPx(p.$1, p.$2);
        path.lineTo(q.dx, q.dy);
      }
      // Contorno escuro e a pista amarela por cima (como no jogo).
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = const Color(0xFF3A2A00));
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = const Color(0xFFFFD400));
      // Chegada: quadradinho quadriculado no fim.
      final end = frame.toPx(route.last.$1, route.last.$2);
      canvas.drawRect(Rect.fromCenter(center: end, width: 6, height: 6),
          Paint()..color = Colors.white);
      canvas.drawRect(Rect.fromLTWH(end.dx - 3, end.dy - 3, 3, 3), Paint()..color = Colors.black);
      canvas.drawRect(Rect.fromLTWH(end.dx, end.dy, 3, 3), Paint()..color = Colors.black);
    }
    // Os outros primeiro; você por cima, maior.
    final ordered = [...riders.where((r) => !r.me), ...riders.where((r) => r.me)];
    for (final r in ordered) {
      final c = frame.toPx(r.lat, r.lng);
      final rad = r.me ? 4.5 : 3.5; // 08/12: menores (pedido do Ricardo)
      canvas.drawCircle(c, rad + 1.2, Paint()..color = Colors.white);
      canvas.drawCircle(
          c, rad, Paint()..color = r.stale ? Colors.grey : (r.me ? const Color(0xFFFF7A1A) : r.color));
    }
    // Nome de quem foi tocado.
    for (final r in ordered) {
      if (r.id != shownId) continue;
      final c = frame.toPx(r.lat, r.lng);
      final tp = TextPainter(
        text: TextSpan(
            text: r.me ? meLabel : r.name,
            style: const TextStyle(
                color: Colors.black, fontSize: 12, fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: size.width - 8);
      var x = c.dx - tp.width / 2 - 5;
      x = x.clamp(2.0, size.width - tp.width - 12);
      var y = c.dy - 12 - tp.height - 4;
      if (y < 2) y = c.dy + 12;
      final box = RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, tp.width + 10, tp.height + 4), const Radius.circular(6));
      canvas.drawRRect(box, Paint()..color = Colors.white);
      tp.paint(canvas, Offset(x + 5, y + 2));
    }
  }

  @override
  bool shouldRepaint(_MiniPainter o) =>
      !identical(o.route, route) || o.riders != riders || o.shownId != shownId;
}
