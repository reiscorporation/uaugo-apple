// ============================================================================
// offline_search.dart — Busca por nome sem internet (27/12)
//
// O que faz: Procura cidade, bairro, rua e lugar (posto, hospital...) no
//   arquivo de busca de um estado baixado. Sem acento, sem maiúscula, com
//   palavras pela metade ("ribeirao pre"). O nome da cidade também vale
//   ("rua sete de setembro sao carlos").
// Quem usa: services/offline_search_service.dart (numa tarefa à parte).
// Onde mexer: arquivo feito na VPS por /opt/helpaitech/offline/gerar_busca.py:
//   Latin-1; "#v1", linhas "M<tab>cidade" e
//   "tipo<tab>nome<tab>nº da cidade<tab>lat*1e5<tab>lon*1e5".
// ============================================================================

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

class OfflineHit {
  const OfflineHit(this.kind, this.name, this.city, this.uf, this.lat, this.lng,
      this.meters, this.score);

  /// C cidade, B bairro ou povoado, R rua, P:posto, P:hospital...
  final String kind;
  final String name, city, uf;
  final double lat, lng;
  final int? meters;

  /// Menor = melhor.
  final double score;
}

/// Troca letra por letra (mesmo tamanho), para a posição no texto simples
/// ser a mesma do texto original.
final Uint8List _plain = () {
  final t = Uint8List.fromList(List.generate(256, (i) => i));
  for (var i = 65; i <= 90; i++) {
    t[i] = i + 32;
  }
  void put(String from, String to) {
    for (final c in from.codeUnits) {
      t[c] = to.codeUnitAt(0);
    }
  }

  put('ÀÁÂÃÄÅàáâãäå', 'a');
  put('ÈÉÊËèéêë', 'e');
  put('ÌÍÎÏìíîï', 'i');
  put('ÒÓÔÕÖòóôõö', 'o');
  put('ÙÚÛÜùúûü', 'u');
  put('Çç', 'c');
  put('Ññ', 'n');
  put(".,;/-'\"()ºª°´`", ' ');
  return t;
}();

String plainText(String s) => String.fromCharCodes(
    [for (final c in s.codeUnits) c < 256 ? _plain[c] : 32]);

const _skip = {'de', 'da', 'do', 'das', 'dos', 'e', 'em', 'na', 'no', 'a', 'o'};
const _common = {
  'rua', 'avenida', 'rodovia', 'estrada', 'travessa', 'praca', 'alameda',
  'jardim', 'vila', 'parque', 'posto', 'igreja', 'escola', 'sao', 'santa',
};

/// Palavras da pessoa → categoria do arquivo.
const _kinds = {
  'gasolina': 'posto', 'combustivel': 'posto', 'etanol': 'posto',
  'supermercado': 'mercado', 'pronto': 'hospital', 'upa': 'hospital',
  'delegacia': 'policia', 'mecanico': 'oficina', 'pneu': 'borracharia',
};

class OfflineSearchIndex {
  OfflineSearchIndex(this.uf, this._raw)
      : _text = String.fromCharCodes(
            Uint8List.fromList([for (final b in _raw) _plain[b]])) {
    if (_raw.length < 4 || latin1.decode(_raw.sublist(0, 4)) != '#v1\n') {
      throw const FormatException('busca');
    }
    var p = 4;
    while (p + 1 < _raw.length && _raw[p] == 77 && _raw[p + 1] == 9) {
      final e = _text.indexOf('\n', p);
      _cities.add((latin1.decode(_raw.sublist(p + 2, e)), _text.substring(p + 2, e)));
      p = e + 1;
    }
    _start = p;
  }

  final String uf;
  final Uint8List _raw;
  final String _text;
  final _cities = <(String, String)>[];
  late final int _start;

  static bool _letter(int c) =>
      (c >= 97 && c <= 122) || (c >= 48 && c <= 57);

  /// [t] começa uma palavra de [s]? 2 = palavra inteira, 1 = começo, 0 = não.
  static int _has(String s, String t) {
    var best = 0;
    for (var i = s.indexOf(t); i >= 0; i = s.indexOf(t, i + 1)) {
      if (i > 0 && _letter(s.codeUnitAt(i - 1))) continue;
      final e = i + t.length;
      if (e == s.length || !_letter(s.codeUnitAt(e))) return 2;
      best = 1;
    }
    return best;
  }

  /// [nearest] = só pela distância ("procurar posto").
  List<OfflineHit> search(String query,
      {double? lat, double? lng, int max = 20, bool nearest = false}) {
    final all = [
      for (final w in plainText(query).split(' '))
        if (w.isNotEmpty) w
    ];
    var words = [for (final w in all) if (!_skip.contains(w)) w];
    if (words.isEmpty) words = all;
    if (words.isEmpty) return const [];
    final r = _find(words, lat, lng, max, nearest);
    if (r.isNotEmpty) return r;
    // "rua tal, 123": o arquivo não tem número; vai ao meio da rua.
    final noNumber = [
      for (final w in words)
        if (!RegExp(r'^\d+$').hasMatch(w)) w
    ];
    return noNumber.isEmpty || noNumber.length == words.length
        ? const []
        : _find(noNumber, lat, lng, max, nearest);
  }

  List<OfflineHit> _find(
      List<String> words, double? lat, double? lng, int max, bool nearest) {
    // Cidades que têm cada palavra (para "posto ribeirao preto").
    final inCity = [
      for (final w in words)
        [for (final c in _cities) _has(c.$2, w) > 0]
    ];
    final hits = <OfflineHit>[];
    final seen = <int>{};
    // Procura pelas palavras menos comuns; toda linha certa tem ao menos uma
    // palavra no nome.
    var keys = [for (final w in words) if (!_common.contains(w) && w.length > 1) w];
    if (keys.isEmpty) keys = words;
    for (final key in {...keys, for (final w in words) if (_kinds[w] != null || w == 'posto') _kinds[w] ?? w}) {
      for (var i = _text.indexOf(key, _start); i >= 0; ) {
        final b = _text.lastIndexOf('\n', i) + 1;
        var e = _text.indexOf('\n', i);
        if (e < 0) e = _text.length;
        final wordStart = !_letter(_text.codeUnitAt(i - 1));
        if (wordStart && !seen.contains(b)) {
          seen.add(b);
          final h = _line(b, e, words, inCity, lat, lng);
          if (h != null && (!nearest || h.kind.startsWith('P'))) hits.add(h);
        }
        i = _text.indexOf(key, wordStart ? e : i + 1);
      }
    }
    hits.sort((a, b) => nearest
        ? (a.meters ?? 0).compareTo(b.meters ?? 0)
        : a.score.compareTo(b.score));
    // A mesma rua na cidade, ou o mesmo lugar a ~1 km (o mapa às vezes tem
    // o prédio e o ponto), aparece uma vez.
    final names = <String>{};
    return [
      for (final h in hits)
        if (names.add('${h.kind[0]}|${plainText(h.name)}|${h.city}|${h.kind[0] == 'P' ? '${h.lat.toStringAsFixed(2)},${h.lng.toStringAsFixed(2)}' : ''}')) h
    ].take(max).toList();
  }

  OfflineHit? _line(int b, int e, List<String> words, List<List<bool>> inCity,
      double? lat, double? lng) {
    final f = _text.substring(b, e).split('\t');
    if (f.length != 5) return null;
    final kind = f[0], name = f[1], ci = int.tryParse(f[2]) ?? -1;
    if (ci < 0 || ci >= _cities.length) return null;
    var score = 0.0, inName = 0;
    for (var k = 0; k < words.length; k++) {
      final n = _has(name, words[k]);
      if (n > 0) {
        inName++;
        score += n == 2 ? 0 : .4;
      } else if (kind.startsWith('p:') &&
          (_has(kind, words[k]) > 0 || kind == 'p:${_kinds[words[k]]}')) {
        inName++;
        score += .3;
      } else if (inCity[k][ci]) {
        score += .2;
      } else {
        return null;
      }
    }
    if (inName == 0) return null;
    // Nome com muita coisa além do que foi pedido vai para baixo.
    final extra = name.split(' ').where((w) => w.isNotEmpty && !_skip.contains(w)).length - inName;
    score += max(0, extra) * .5;
    // Cidade com o nome pedido vem primeiro.
    score += switch (kind[0]) { 'c' => -3, 'b' => .6, 'r' => .3, _ => .3 };
    final la = (double.tryParse(f[3].replaceFirst(' ', '-')) ?? 0) / 1e5;
    final lo = (double.tryParse(f[4].replaceFirst(' ', '-')) ?? 0) / 1e5;
    int? meters;
    if (lat != null && lng != null) {
      final dx = (lo - lng) * cos(lat * pi / 180) * 111320, dy = (la - lat) * 110540;
      meters = sqrt(dx * dx + dy * dy).round();
      // Perto vale mais; de 1 km a 1000 km = +1,5.
      score += log(1 + meters / 1000) / ln10 * .5 * (kind[0] == 'c' ? .3 : 1);
    }
    final t = b + f[0].length + 1;
    return OfflineHit(
        latin1.decode(_raw.sublist(b, b + f[0].length)),
        latin1.decode(_raw.sublist(t, t + name.length)),
        _cities[ci].$1, uf, la, lo, meters, score);
  }
}
