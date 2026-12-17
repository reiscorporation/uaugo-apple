// ============================================================================
// brand_service.dart — Marca do UauGo decidida no servidor
//
// O que faz: o config.json do mapa (MapSource) traz o bloco "marca":
//   {"nome": "UauGo", "simbolo": "™", "v": 1,
//    "logos": {"uaugo_marca": "https://…png", "comboio_logo": "https://…png"}}
//   Nome, símbolo (™ agora; ® quando o INPI conceder) e imagens vêm de lá e
//   ficam guardados no aparelho. Sem internet ou sem resposta, vale o último
//   guardado; sem nada guardado, os arquivos de assets/branding.
// Quem usa: BrandName / BrandLogo (telas) e trip_share (imagem da viagem).
// Onde mexer na VPS: /opt/helpaitech/mapa/publico/config.json e a pasta
//   /opt/helpaitech/mapa/publico/marca (trocar a imagem = novo nome ou ?v=).
// ============================================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BrandService {
  BrandService._();

  static const _key = 'brand_config';

  /// Muda quando chega nome/símbolo/imagem nova (as telas se redesenham).
  static final changed = ValueNotifier<int>(0);

  static String name = 'UauGo';
  static String symbol = '';
  static final Map<String, File> _files = {};
  static Directory? _dir;

  /// Nome com o símbolo, para textos simples (títulos, compartilhar).
  static String get full => '$name$symbol';

  static Future<Directory> _folder() async {
    _dir ??= Directory('${(await getApplicationSupportDirectory()).path}/marca');
    if (!await _dir!.exists()) await _dir!.create(recursive: true);
    return _dir!;
  }

  static String _fileName(String id, String url) =>
      '${id}_${url.hashCode.toUnsigned(32).toRadixString(16)}.png';

  /// Rápido (sem rede): o último que o servidor mandou.
  static Future<void> load() async {
    try {
      final s = (await SharedPreferences.getInstance()).getString(_key);
      if (s == null) return;
      final m = jsonDecode(s);
      if (m is Map) await _use(m, download: false);
    } catch (_) {}
  }

  /// Chamado pelo MapSource com o bloco "marca" do config.json.
  static Future<void> apply(Object? m) async {
    if (m is! Map) return;
    try {
      await _use(m, download: true);
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(m));
    } catch (_) {}
  }

  static Future<void> _use(Map m, {required bool download}) async {
    var dirty = false;
    final n = m['nome'];
    if (n is String && n.trim().isNotEmpty && n.length <= 30 && n != name) {
      name = n.trim();
      dirty = true;
    }
    final sy = m['simbolo'];
    if (sy is String && sy.length <= 3 && sy != symbol) {
      symbol = sy;
      dirty = true;
    }
    final logos = m['logos'];
    if (logos is Map) {
      final dir = await _folder();
      for (final e in logos.entries) {
        final id = e.key, url = e.value;
        if (id is! String || url is! String) continue;
        final u = Uri.tryParse(url);
        if (u == null || u.scheme != 'https') continue;
        final f = File('${dir.path}/${_fileName(id, url)}');
        if (!await f.exists()) {
          if (!download) continue;
          final r = await http.get(u).timeout(const Duration(seconds: 15));
          final ct = r.headers['content-type'] ?? '';
          // Só imagem de verdade e de tamanho razoável (até 2 MB).
          if (r.statusCode != 200 || !ct.startsWith('image/') ||
              r.bodyBytes.isEmpty || r.bodyBytes.length > 2 << 20) {
            continue;
          }
          await f.writeAsBytes(r.bodyBytes, flush: true);
        }
        if (_files[id]?.path != f.path) {
          _files[id] = f;
          dirty = true;
        }
      }
    }
    if (dirty) changed.value++;
  }

  /// Arquivo baixado do servidor para a imagem [id] (ou null: usar o asset).
  static File? file(String id) => _files[id];

  /// Bytes da imagem (servidor ou, sem ele, o asset do app).
  static Future<List<int>> bytes(String id) async {
    final f = _files[id];
    if (f != null) {
      try {
        return await f.readAsBytes();
      } catch (_) {}
    }
    return (await rootBundle.load('assets/branding/$id.png')).buffer.asUint8List();
  }
}

/// Logo da marca: a imagem do servidor quando já baixada; senão a do app.
class BrandLogo extends StatelessWidget {
  const BrandLogo(this.id, {super.key, this.width, this.height});

  /// Nome do arquivo em assets/branding, sem ".png" (ex.: uaugo_marca).
  final String id;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: BrandService.changed,
      builder: (context, _, __) {
        final f = BrandService.file(id);
        final asset = Image.asset('assets/branding/$id.png', width: width, height: height);
        if (f == null) return asset;
        return Image.file(f, width: width, height: height,
            errorBuilder: (_, __, ___) => asset);
      },
    );
  }
}

/// "UauGo" com o símbolo da marca (™/®) pequeno e no alto, como se escreve.
class BrandName extends StatelessWidget {
  const BrandName({super.key, this.style, this.textAlign});

  final TextStyle? style;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: BrandService.changed,
      builder: (context, _, __) {
        final base = DefaultTextStyle.of(context).style.merge(style);
        final size = base.fontSize ?? 14;
        return Text.rich(
          TextSpan(text: BrandService.name, children: [
            if (BrandService.symbol.isNotEmpty)
              WidgetSpan(
                alignment: PlaceholderAlignment.top,
                child: Text(BrandService.symbol,
                    style: base.copyWith(fontSize: size * 0.42, height: 1)),
              ),
          ]),
          style: base,
          textAlign: textAlign,
        );
      },
    );
  }
}
