// ============================================================================
// coordinates.dart — Coordenadas digitadas ou coladas
//
// O que faz: Entende coordenadas escritas de vários jeitos, para quem só tem
//   o ponto (trilha, sítio, ponto de encontro sem endereço):
//     -21.1775, -47.8103        (decimal, como o Google Maps copia)
//     -21,1775 -47,8103         (vírgula decimal)
//     21.1775 S 47.8103 W       (com hemisfério; O/L também valem)
//     21°10'39"S 47°48'37"W     (graus, minutos e segundos)
//     S 21° 10.65' W 47° 48.62' (graus e minutos decimais)
// Quem usa: busca de lugar (celular), busca do Android Auto e do CarPlay,
//   endereço recebido (Siri, Gemini, outros apps).
// ============================================================================

/// Coordenada válida (lat, lng) do texto, ou null se não for coordenada.
({double lat, double lng})? parseCoordinates(String input) {
  final t = input
      .trim()
      .replaceAll('º', '°')
      .replaceAll(RegExp('[’′‘`´]'), "'")
      .replaceAll(RegExp('[”″“]|\'\''), '"');
  if (t.isEmpty || t.length > 80) return null;
  return _decimal(t) ?? _dms(t);
}

double? _num(String s) => double.tryParse(s.replaceAll(',', '.'));

({double lat, double lng})? _ok(double? lat, double? lng) {
  if (lat == null || lng == null) return null;
  if (lat.abs() > 90 || lng.abs() > 180 || (lat == 0 && lng == 0)) return null;
  return (lat: lat, lng: lng);
}

// "-21.17, -47.81" | "-21.17 -47.81" | "-21.17;-47.81"
final _dotPair = RegExp(r'^\(?\s*([+-]?\d{1,2}(?:\.\d+)?)\s*[,;\s]\s*([+-]?\d{1,3}(?:\.\d+)?)\s*\)?$');
// "-21,17 -47,81" | "-21,17; -47,81" (vírgula decimal: separa por espaço/;)
final _commaPair = RegExp(r'^([+-]?\d{1,2},\d+)\s*[;\s]\s*([+-]?\d{1,3},\d+)$');

({double lat, double lng})? _decimal(String t) {
  final m = _dotPair.firstMatch(t) ?? _commaPair.firstMatch(t);
  if (m == null) return null;
  return _ok(_num(m.group(1)!), _num(m.group(2)!));
}

/// Um valor com hemisfério e graus [minutos [segundos]]; a letra pode vir
/// antes ou depois, mas solta (não pega o "e" de "Rua 12 e 13").
const _value =
    r'''([+-]?\d{1,3}(?:[.,]\d+)?)\s*(°)?\s*(?:(\d{1,2}(?:[.,]\d+)?)\s*'\s*)?(?:(\d{1,2}(?:[.,]\d+)?)\s*"\s*)?''';
// Letra antes ("S 21° 10'") ou depois ("21° 10' S"), nunca as duas.
final _part = RegExp(
    r'(?<![A-Za-z])([NSEWLO])\s*' + _value + '|' + _value + r'(?:([NSEWLO])(?![A-Za-z]))?',
    caseSensitive: false);

typedef _Part = ({double v, String? h, bool deg});

bool _isLat(String h) => h == 'N' || h == 'S';

({double lat, double lng})? _dms(String t) {
  final parts = <_Part>[];
  for (final m in _part.allMatches(t)) {
    final before = m.group(1) != null;
    String? g(int i) => m.group(before ? i + 1 : i + 5);
    final d = _num(g(1)!);
    if (d == null) continue;
    final mins = g(3) == null ? 0.0 : _num(g(3)!) ?? 0.0;
    final secs = g(4) == null ? 0.0 : _num(g(4)!) ?? 0.0;
    if (mins >= 60 || secs >= 60) return null;
    final v = d.abs() + mins / 60 + secs / 3600;
    parts.add((
      v: d < 0 ? -v : v,
      h: (before ? m.group(1) : m.group(10))?.toUpperCase(),
      deg: g(2) != null || g(3) != null,
    ));
  }
  if (parts.length != 2) return null;
  final a = parts[0], b = parts[1];
  final ha = a.h, hb = b.h;
  // Precisa de ° ou de uma letra de cada eixo (S e W, por exemplo).
  final letters = ha != null && hb != null && _isLat(ha) != _isLat(hb);
  if (!letters && !a.deg && !b.deg) return null;
  if ((ha != null && hb != null) && _isLat(ha) == _isLat(hb)) return null;
  double sign(_Part p) =>
      (p.h == 'S' || p.h == 'W' || p.h == 'O') ? -p.v.abs() : p.v;
  // Longitude primeiro ("W 47° ... S 21° ...").
  final lngFirst = (ha != null && !_isLat(ha)) || (hb != null && _isLat(hb));
  return lngFirst ? _ok(sign(b), sign(a)) : _ok(sign(a), sign(b));
}

/// Texto curto para mostrar a coordenada ("-21.17750, -47.81030").
String formatCoordinates(double lat, double lng) =>
    '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
