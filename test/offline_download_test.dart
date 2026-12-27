import 'package:comboio/screens/offline_screen.dart';
import 'package:comboio/services/offline_download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String lista(String nome) =>
      '{"v":"2026-12-19","ufs":{"SP":{"rotas":{"u":"$nome","b":10,"s":"x"},'
      '"mapa":{"u":"mapa-SP.pmtiles","b":5,"s":"y"}},'
      '"AC":{"rotas":{"u":"r.tar","b":1,"s":"x"},"mapa":{"u":"m.pmtiles","b":2,"s":"y"}}}}';

  test('lista do servidor: ordem e tamanho somado', () {
    final p = OfflinePack.parseAll(lista('rotas-SP.tar'));
    expect(p.map((x) => x.uf), ['AC', 'SP']);
    expect(p.last.bytes, 15);
  });

  test('nome com caminho é recusado', () {
    expect(() => OfflinePack.parseAll(lista('../../x')), throwsFormatException);
  });

  test('tamanho para a pessoa', () {
    expect(offlineSize(431 * 1024 * 1024), '431 MB');
    expect(offlineSize(1536 * 1024 * 1024), '1,5 GB');
  });
}
