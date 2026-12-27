import 'dart:io';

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

  test('conexão cai no meio: guarda o que veio e continua dali', () async {
    final data = List<int>.generate(200000, (i) => i % 251);
    final pedidos = <String?>[];
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((s) => s.listen((q) async {
          final req = String.fromCharCodes(q);
          final from = int.parse(
              RegExp(r'bytes=(\d+)-', caseSensitive: false).firstMatch(req)?.group(1) ?? '0');
          pedidos.add('$from');
          s.write('HTTP/1.1 ${from > 0 ? '206 Partial Content' : '200 OK'}\r\n'
              'Content-Length: ${data.length - from}\r\nConnection: close\r\n\r\n');
          // 1º pedido: corta na metade.
          s.add(data.sublist(from, from == 0 ? 90000 : data.length));
          await s.flush();
          s.destroy();
        }, onError: (_) {}));
    final dir = await Directory.systemTemp.createTemp('uaugo');
    final part = File('${dir.path}/x.parte');
    final dl = OfflineDownloadService.instance..base = 'http://127.0.0.1:${srv.port}';
    final f = OfflineFile('x', data.length, '');
    await expectLater(dl.resume(f, part, 0, data.length),
        throwsA(isNot(isA<FileSystemException>())));
    final meio = await part.length();
    expect(meio, greaterThan(0));
    await dl.resume(f, part, 0, data.length);
    expect(await part.readAsBytes(), data);
    expect(pedidos, ['0', '$meio']);
    await srv.close();
    await dir.delete(recursive: true);
  });
}
