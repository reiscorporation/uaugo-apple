// ============================================================================
// live_trip.dart — Viagem compartilhada ao vivo
//
// O que faz: Com "Acompanhar ao vivo" ligado, grava a última posição, o
//   destino e a chegada prevista a cada 15 s em liveTrips/{token}. Quem tem o
//   link vê em public/viagem.html, sem login (função tripLive). Para ao
//   chegar, encerrar, sair do mapa ou tocar em "Parar"; no máximo 24 h.
//   Não guarda o caminho, só a última posição.
// Quem usa: MapScreen (celular, Android Auto e CarPlay).
// Onde mexer: Intervalo e duração: as constantes abaixo. O irmão do SOS é o
//   live_sos.dart (separado: "Estou bem" não encerra a viagem e vice-versa).
// ============================================================================

import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'car_service.dart';
import 'minimized_trip.dart';

/// Destino e chegada mostrados a quem acompanha.
typedef LiveInfo = ({String dest, double? lat, double? lng, DateTime? eta});

class LiveTrip {
  LiveTrip._();

  static const _every = Duration(seconds: 15);
  static const _limit = Duration(hours: 24);
  static const _kToken = 'liveTripToken';

  /// Token da viagem compartilhada agora; null = nada compartilhado.
  static final active = ValueNotifier<String?>(null);

  static DateTime _end = DateTime(0);
  static DateTime? _sent;
  static LiveInfo? _info;
  static Timer? _timer;

  static DocumentReference<Map<String, dynamic>> _doc(String token) =>
      FirebaseFirestore.instance.collection('liveTrips').doc(token);

  static String link(String token) =>
      'https://helpaitechcomboio.web.app/viagem?t=$token';

  static Map<String, Object?> _fields(Position p) => {
        'lat': p.latitude,
        'lng': p.longitude,
        if (_info case final i?) ...{
          'dest': i.dest.length > 120 ? i.dest.substring(0, 120) : i.dest,
          if (i.lat != null && i.lng != null) ...{'destLat': i.lat, 'destLng': i.lng},
          'eta': i.eta == null ? null : Timestamp.fromDate(i.eta!),
        },
        'updatedAt': FieldValue.serverTimestamp(),
      };

  /// Liga (ou segue o que já está ligado) e devolve o token. null = não deu
  /// (sem internet): aí nada fica compartilhado.
  static Future<String?> start(String uid, String name, Position p, LiveInfo info) async {
    final now = active.value;
    _info = info;
    if (now != null) return now;
    final r = Random.secure();
    final token = List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
    final end = DateTime.now().add(_limit);
    try {
      await _doc(token).set({
        ..._fields(p),
        'uid': uid,
        'name': name.length > 60 ? name.substring(0, 60) : name,
        'active': true,
        'expiresAt': Timestamp.fromDate(end),
      }).timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('Viagem ao vivo: $e');
      // O Firestore guarda a gravação e enviaria quando a internet voltasse:
      // desliga junto, para nada ser compartilhado sem a pessoa saber.
      _close(token, false);
      return null;
    }
    _end = end;
    _sent = DateTime.now();
    _timer?.cancel();
    _timer = Timer.periodic(_every, (_) => _tick());
    active.value = token;
    SharedPreferences.getInstance().then((x) => x.setString(_kToken, token));
    return token;
  }

  /// Nova leitura do GPS; grava no máximo uma a cada 15 s.
  static void push(Position p, LiveInfo Function() info) {
    final token = active.value;
    if (token == null) return;
    final now = DateTime.now();
    if (now.isAfter(_end)) return stop();
    final sent = _sent;
    if (sent != null && now.difference(sent) < _every) return;
    _sent = now;
    _info = info();
    _write(token, p);
  }

  static void _write(String token, Position p) => _doc(token)
      .update(_fields(p))
      .catchError((Object e) => debugPrint('Viagem ao vivo: $e'));

  /// Mapa fechado (viagem minimizada): pede a posição ao GPS.
  static Future<void> _tick() async {
    final token = active.value;
    if (token == null) return;
    if (DateTime.now().isAfter(_end)) return stop();
    final sent = _sent;
    if (sent != null && DateTime.now().difference(sent) < _every * 2) return;
    try {
      final p = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 10));
      if (active.value != token) return;
      _sent = DateTime.now();
      _write(token, p);
    } catch (_) {}
  }

  /// O mapa fechou sem encerrar. Na troca para o comboio outro mapa abre em
  /// seguida, e a viagem minimizada continua; fora disso, para sozinho.
  static void mapClosed() {
    if (active.value == null) return;
    Timer(const Duration(seconds: 30), () {
      if (!CarService.instance.mapOpen && MinimizedTrip.trip.value == null) stop();
    });
  }

  /// Chegou ([arrived]), encerrou ou tocou em "Parar".
  static void stop({bool arrived = false}) {
    final token = active.value;
    if (token == null) return;
    _timer?.cancel();
    _timer = null;
    _info = null;
    active.value = null;
    _close(token, arrived);
  }

  static void _close(String token, bool arrived) {
    _doc(token).update({
      'active': false,
      if (arrived) 'arrived': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }).catchError((Object e) => debugPrint('Viagem ao vivo: $e'));
    SharedPreferences.getInstance().then((x) => x.remove(_kToken));
  }

  /// Ao abrir o app: encerra a que ficou ligada quando o celular fechou o app.
  static Future<void> closeOrphan() async {
    final token = (await SharedPreferences.getInstance()).getString(_kToken);
    if (token != null && active.value == null) _close(token, false);
  }
}
