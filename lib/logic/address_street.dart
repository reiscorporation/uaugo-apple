// Rua do endereço do destino (funções puras, para os testes).
//
// 04/12: o motor encaixava o destino na rua mais próxima do ponto do Google.
// Na esquina (Arkeus: R. São José, 2141, esquina com a Av. Itatiaia) a rota
// terminava na outra rua e o app dizia "você chegou" uma rua antes. Agora o
// destino é encaixado na rua do endereço (RouteEngineService.route).

/// Tipos de via que abrem o nome da rua num endereço.
const _streetTypes = {
  'rua', 'r', 'avenida', 'av', 'ave', 'alameda', 'al', 'travessa', 'tv',
  'trav', 'rodovia', 'rod', 'estrada', 'estr', 'est', 'praca', 'pca', 'pc',
  'largo', 'lgo', 'viela', 'via', 'marginal', 'viaduto', 'ladeira',
  'servidao', 'beco', 'rotatoria', 'acesso', 'contorno',
};

/// Abreviações comuns nos endereços do Google e do OSM.
const _abbr = {
  'dr': 'doutor', 'dra': 'doutora', 'prof': 'professor', 'profa': 'professora',
  'eng': 'engenheiro', 'cel': 'coronel', 'mal': 'marechal', 'gen': 'general',
  'gov': 'governador', 'pres': 'presidente', 'sen': 'senador', 'dep': 'deputado',
  'cap': 'capitao', 'ten': 'tenente', 'sgt': 'sargento', 'cmte': 'comandante',
  'com': 'comendador', 'des': 'desembargador', 'min': 'ministro',
  'pe': 'padre', 'fr': 'frei', 'd': 'dom', 'sta': 'santa', 'sto': 'santo',
  'n': 'nossa', 'sra': 'senhora', 'vte': 'visconde', 'bar': 'barao',
};

const _stop = {'de', 'da', 'do', 'das', 'dos', 'e', 'a', 'o'};

String _plain(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

List<String> _words(String s) => _plain(s)
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .split(' ')
    .where((w) => w.isNotEmpty)
    .toList();

// 27/12: "Av. 13 de Maio" (Google) e "Avenida Treze de Maio" (mapa) são a
// mesma rua: o número por extenso vira algarismo.
const _numbers = {
  'um': 1, 'uma': 1, 'primeiro': 1, 'primeira': 1, '1o': 1, '1a': 1, 'dois': 2,
  'duas': 2, 'tres': 3, 'quatro': 4, 'cinco': 5, 'seis': 6, 'sete': 7,
  'oito': 8, 'nove': 9, 'dez': 10, 'onze': 11, 'doze': 12, 'treze': 13,
  'catorze': 14, 'quatorze': 14, 'quinze': 15, 'xv': 15, 'dezesseis': 16,
  'dezessete': 17, 'dezoito': 18, 'dezenove': 19, 'vinte': 20, 'trinta': 30,
};

List<String> _digits(List<String> w) {
  final out = <String>[];
  for (var i = 0; i < w.length; i++) {
    var n = _numbers[w[i]];
    if (n == null) {
      out.add(w[i]);
      continue;
    }
    // "vinte (e) cinco" -> 25.
    final next = i + 1 < w.length ? _numbers[w[i + 1]] : null;
    if ((n == 20 || n == 30) && next != null && next < 10) {
      n += next;
      i++;
    }
    out.add('$n');
  }
  return out;
}

/// "Rodovia SP 344", "SP-344", "Rod. Anhanguera", "BR 153".
bool _isHighway(List<String> w) =>
    w.first == 'rodovia' ||
    w.first == 'rod' ||
    (w.first.length == 2 &&
        RegExp(r'^\d{3}$').hasMatch(w[1]) &&
        !_streetTypes.contains(w.first) &&
        !_abbr.containsKey(w.first));

/// Nome da rua de um endereço ("R. São José, 2141 - Jardim Sumaré, Ribeirão
/// Preto - SP" -> "R. São José"). Null se não der para saber (só cidade,
/// rodovia sem nome...).
String? streetOf(String address) {
  final parts = address
      .split(RegExp(r',| - '))
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  for (var i = 0; i < parts.length; i++) {
    final w = _words(parts[i]);
    if (w.length < 2) continue;
    // 27/12: rodovia não encaixa. O ponto era puxado para cima da pista
    // (Casa Rocca, SP-344) e a rota terminava onde não há acesso; com o
    // ponto original o motor leva pela rua de acesso.
    if (_isHighway(w)) return null;
    final typed = _streetTypes.contains(w.first);
    // "Rua X, 123": o número logo depois confirma que é rua.
    final numbered = i + 1 < parts.length &&
        RegExp(r'^(n[ºo°.]*\s*)?\d+[a-zA-Z]?$').hasMatch(parts[i + 1]);
    if (typed || (i == 0 && numbered)) return parts[i];
  }
  return null;
}

/// Forma comparável do nome da rua: sem tipo de via, acentos, abreviações e
/// "de/da/do" ("Av. Dr. Fulano da Silva" == "Avenida Doutor Fulano Silva").
String normStreet(String s) {
  var w = _words(s);
  if (w.isNotEmpty && _streetTypes.contains(w.first)) w = w.sublist(1);
  return _digits(w
          .map((x) => _abbr[x] ?? x)
          .where((x) => !_stop.contains(x))
          .toList())
      .join(' ');
}

/// O nome [a] (do endereço) e [b] (da via no motor) são a mesma rua?
bool sameStreet(String a, String b) {
  final x = normStreet(a), y = normStreet(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x == y) return true;
  // Um nome contém o outro inteiro ("Sao Jose" x "Sao Jose Bonifacio" não;
  // "Joao Fiusa" x "Professor Joao Fiusa" sim).
  final xs = x.split(' '), ys = y.split(' ');
  final (small, big) = xs.length <= ys.length ? (xs, ys) : (ys, xs);
  if (small.length < 2 && small.first.length < 5) return false;
  for (var i = 0; i + small.length <= big.length; i++) {
    var ok = true;
    for (var j = 0; j < small.length; j++) {
      if (big[i + j] != small[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return big.length - small.length <= 1;
  }
  return false;
}

/// Rua do endereço de cada destino conhecido, pela posição (para o pedido de
/// rota, que só recebe pontos).
class AddressHints {
  static final _byPos = <String, String>{};

  static String _key(double lat, double lng) =>
      '${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';

  /// Guarda a rua do [address] no ponto (lat, lng). Não troca o que já foi
  /// dito para o ponto (ex.: [keepPoint] da entrada escolhida).
  static void remember(double lat, double lng, String address) {
    final k = _key(lat, lng);
    if (_byPos.containsKey(k)) return;
    final s = streetOf(address);
    if (s == null) return;
    _byPos[k] = s;
    if (_byPos.length > 200) _byPos.remove(_byPos.keys.first);
  }

  /// Ponto escolhido a dedo (entrada do shopping, toque no mapa): a rota vai
  /// até ele, sem encaixar na rua do endereço.
  static void keepPoint(double lat, double lng) {
    _byPos[_key(lat, lng)] = '';
    if (_byPos.length > 200) _byPos.remove(_byPos.keys.first);
  }

  /// Já se sabe algo desse ponto (rua do endereço ou ponto escolhido a dedo)?
  static bool isKnown(double lat, double lng) => _byPos.containsKey(_key(lat, lng));

  /// Rua do endereço nesse ponto, se conhecida.
  static String? streetAt(double lat, double lng) {
    final s = _byPos[_key(lat, lng)];
    return s == null || s.isEmpty ? null : s;
  }
}
