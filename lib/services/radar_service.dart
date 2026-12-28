// ============================================================================
// radar_service.dart — Base de radares
//
// O que faz: Baixa (quando a versão muda) e guarda no celular a base nacional
//   de radares e trechos da PRF.
// Quem usa: MapScreen.
// Onde mexer: Arquivo gerado por functions/radars.js.
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logic/radars.dart';
import 'keep_trying.dart';

/// Radares fixos do Brasil + trechos de radar portátil da PRF.
///
/// O arquivo (~0,5 MB) é conferido todo dia pela Cloud Function
/// `updateRadars`. O app guarda uma cópia no celular e só baixa de novo
/// quando a versão em meta/radars muda: funciona sem sinal na estrada.
class RadarService {
  RadarService._();
  static final instance = RadarService._();

  final index = ValueNotifier<RadarIndex?>(null);
  bool _started = false;

  static const _kVersion = 'radarsVersion';
  static const _file = 'radares.json.gz';

  /// Usando a lista que vem dentro do app (nenhuma baixada ainda).
  bool _bundled = false;

  /// Lê a base do celular (ou a que vem dentro do app) e confere, tentando
  /// até conseguir, se há versão nova no servidor.
  Future<void> init() async {
    if (_started) return;
    _started = true;
    File? cache;
    try {
      cache = File('${(await getApplicationSupportDirectory()).path}/$_file');
      if (await cache.exists()) {
        index.value = await compute(_parse, await cache.readAsBytes());
      }
    } catch (e) {
      debugPrint('Radares guardados ilegíveis: $e');
    }
    // 28/12: sem lista baixada, os radares nunca ficam vazios.
    if (index.value == null) {
      try {
        final b = await rootBundle.load('assets/data/$_file');
        index.value = await compute(_parse, b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
        _bundled = true;
      } catch (e) {
        debugPrint('Radares do app: $e');
      }
    }
    final c = cache;
    if (c == null) {
      _started = false;
      return;
    }
    unawaited(keepTrying('Radares', () => _refresh(c)));
  }

  /// Baixa a base nova (se a versão mudou) e troca a que está em uso.
  Future<bool> _refresh(File cache) async {
    final meta = await FirebaseFirestore.instance
        .doc('meta/radars')
        .get()
        .timeout(const Duration(seconds: 20));
    final version = (meta.data()?['version'] as num?)?.toInt();
    if (version == null) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getInt(_kVersion) == version && index.value != null && !_bundled) return true;
    final bytes = await FirebaseStorage.instance
        .ref('public/$_file')
        .getData(20 * 1024 * 1024)
        .timeout(const Duration(seconds: 90));
    if (bytes == null) return false;
    final parsed = await compute(_parse, bytes);
    await cache.writeAsBytes(bytes, flush: true);
    await prefs.setInt(_kVersion, version);
    index.value = parsed;
    _bundled = false;
    debugPrint('Radares atualizados: ${parsed.radarCount} fixos, '
        '${parsed.stretchCount} trechos PRF');
    return true;
  }
}

/// Descompacta e monta o índice (roda fora da tela, em compute).
RadarIndex _parse(Uint8List bytes) => RadarIndex.fromJson(
    jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>);
