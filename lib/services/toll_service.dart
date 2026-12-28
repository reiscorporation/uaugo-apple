// ============================================================================
// toll_service.dart — Tabela de pedágios
//
// O que faz: Baixa (quando a versão muda) e guarda no celular a tabela de
//   praças de pedágio com preço (custo da viagem na prévia da rota).
// Quem usa: TripPreviewSheet.
// Onde mexer: Arquivo gerado por functions/tolls.js (todo dia 5).
// ============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logic/tolls.dart';
import 'keep_trying.dart';

/// Praças de pedágio do Brasil (~poucas dezenas de KB). Fica no celular e só
/// é baixada de novo quando a versão em meta/tolls muda.
class TollService {
  TollService._();
  static final instance = TollService._();

  static const _kVersion = 'tollsVersion';
  static const _file = 'pedagios.json.gz';

  TollTable? _table;

  /// Tabela já carregada (sem esperar); null se ainda não chegou.
  TollTable? get cached => _table;

  /// Valores que este piloto informou (carro, moto em R\$), pela chave da
  /// praça. 16/12 (Ricardo: "confirmo o pedágio e no outro dia continua
  /// errado"): antes ficavam só na memória e sumiam ao fechar o app; o valor
  /// só mudava para ele quando o servidor aceitava (2 pilotos ou a
  /// administração). Agora ficam gravados no celular (180 dias) e valem
  /// para ele na hora, em cima da tabela.
  final Map<String, (double?, double?)> mine = {};
  static const _kMine = 'tollMine';
  static const _mineDays = 180;

  Future<void> _loadMine() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_kMine);
      if (raw == null) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
      for (final e in j.entries) {
        final v = e.value as List;
        final at = (v.length > 2 ? v[2] as num? : null)?.toInt() ?? now;
        if (now - at > _mineDays * 86400000) continue;
        mine.putIfAbsent(e.key, () => ((v[0] as num?)?.toDouble(), (v[1] as num?)?.toDouble()));
      }
    } catch (e) {
      debugPrint('Pedágios informados: $e');
    }
  }

  Future<void> _saveMine(String key, double? car, double? moto) async {
    final p = await SharedPreferences.getInstance();
    Map<String, dynamic> j = {};
    try {
      j = (jsonDecode(p.getString(_kMine) ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {}
    j[key] = [car, moto, DateTime.now().millisecondsSinceEpoch];
    await p.setString(_kMine, jsonEncode(j));
  }

  /// A tabela com os valores informados por este piloto por cima.
  TollTable _withMine(TollTable t) {
    if (mine.isEmpty) return t;
    return TollTable([
      for (final p in t.plazas)
        if (mine[p.key] case (final c, final m)?)
          TollPlaza(p.pts, c ?? p.car,
              m == null ? p.moto : (m == 0 ? 0.0 : ((c ?? p.car) ?? 0) > 0 ? m / (c ?? p.car)! : p.moto),
              p.radius, source: TollSource.users, name: p.name)
        else
          p,
    ], t.month);
  }
  Future<TollTable?>? _loading;

  /// Última conferência da versão da tabela.
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Tabela pronta (lê do celular e confere versão nova); null se indisponível.
  Future<TollTable?> table() {
    if (_table != null) {
      // Os preços são atualizados ao longo do dia (rotina do n8n): confere a
      // versão de novo a cada 30 min, sem segurar quem pediu a tabela.
      if (DateTime.now().difference(_checkedAt) > const Duration(minutes: 30)) {
        _checkedAt = DateTime.now();
        unawaited(keepTrying('Pedágios', _refreshNow));
      }
      return Future.value(_table);
    }
    _checkedAt = DateTime.now();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<TollTable?> _load() async {
    try {
      // Cartão aceito por praça (estaduais); as federais seguem a ANTT.
      try {
        final j = jsonDecode(await rootBundle.loadString('assets/data/pedagio_cartao.json'));
        TollCards.byKey = ((j as Map)['k'] as Map).cast<String, String>();
      } catch (e) {
        debugPrint('Cartão nos pedágios: $e');
      }
      await _loadMine();
      final dir = await getApplicationSupportDirectory();
      final cache = File('${dir.path}/$_file');
      try {
        if (await cache.exists()) {
          _table = _withMine(await compute(_parse, await cache.readAsBytes()));
        }
      } catch (e) {
        debugPrint('Pedágios guardados ilegíveis: $e');
      }
      // 28/12: sem tabela baixada, vale a que vem dentro do app.
      if (_table == null) {
        final b = await rootBundle.load('assets/data/$_file');
        _table = _withMine(await compute(
            _parse, b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes)));
        _bundled = true;
      }
    } catch (e) {
      debugPrint('Pedágios indisponíveis: $e');
    }
    // A versão nova chega depois: a rota não espera a internet (com sinal
    // ruim o pedágio da rota demorava minutos ou nem saía).
    unawaited(keepTrying('Pedágios', _refreshNow));
    return _table;
  }

  /// Usando a tabela que vem dentro do app (nenhuma baixada ainda).
  bool _bundled = false;

  Future<bool> _refreshNow() async =>
      _refresh(File('${(await getApplicationSupportDirectory()).path}/$_file'));

  /// Baixa a tabela nova (se a versão mudou).
  Future<bool> _refresh(File cache) async {
    final meta = await FirebaseFirestore.instance
        .doc('meta/tolls')
        .get()
        .timeout(const Duration(seconds: 20));
    final version = (meta.data()?['version'] as num?)?.toInt();
    if (version == null) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getInt(_kVersion) == version && _table != null && !_bundled) return true;
    final bytes = await FirebaseStorage.instance
        .ref('public/$_file')
        .getData(5 * 1024 * 1024)
        .timeout(const Duration(seconds: 60));
    if (bytes == null) return false;
    final parsed = await compute(_parse, bytes);
    await cache.writeAsBytes(bytes, flush: true);
    await prefs.setInt(_kVersion, version);
    _table = _withMine(parsed);
    _bundled = false;
    return true;
  }

  /// O piloto informa (ou confirma) o valor de uma praça: carro e moto em
  /// R\$ (moto 0 = isenta; null = não sabe). Um relato por pessoa e praça;
  /// vale para todos quando outro piloto informar valor parecido
  /// (functions: onTollReport). Precisa de conta (não anônima).
  Future<void> report(String key, {double? car, double? moto}) async {
    // Vale para este piloto na hora, mesmo sem internet ou sem conta.
    mine[key] = (car, moto);
    await _saveMine(key, car, moto);
    if (_table case final t?) _table = _withMine(t);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('sem login');
    await FirebaseFirestore.instance
        .doc('tollReports/$key/reports/$uid')
        .set({
      'car': car,
      'moto': moto,
      'at': FieldValue.serverTimestamp(),
    });
    // A função refaz a tabela em segundos: busca a nova logo em seguida.
    Future.delayed(const Duration(seconds: 6), () async {
      _checkedAt = DateTime.now();
      final d = await getApplicationSupportDirectory();
      await _refresh(File('${d.path}/$_file'));
    }).catchError((_) {});
  }
}

TollTable _parse(Uint8List bytes) => TollTable.fromJson(
    jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>);
