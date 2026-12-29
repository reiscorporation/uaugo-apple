// ============================================================================
// companion_service.dart — Quem recebe a viagem compartilhada
//
// O que faz: Dois tipos de contato:
//   - com o UauGo: aceitou o convite e recebe um aviso (functions/share.js);
//   - por telefone: fica SÓ neste celular; a mensagem sai pronta para o
//     WhatsApp ou SMS e a pessoa toca em Enviar.
//   Guarda também a mensagem pronta à espera ([pending]).
// Quem usa: ShareTripScreen (cadastro) e MapScreen (compartilhar).
// ============================================================================

import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pessoa com o UauGo.
typedef Companion = ({String uid, String name});

/// Contato por telefone; [phone] internacional, só dígitos.
typedef PhoneContact = ({String name, String phone});

/// Mensagem pronta para enviar pelo celular.
typedef PendingShare = ({String text, List<PhoneContact> to});

class CompanionService {
  CompanionService._();
  static final instance = CompanionService._();

  static const _kPeople = 'sharePeople', _kPhones = 'sharePhones';

  final people = ValueNotifier<List<Companion>>(const []);
  final following = ValueNotifier<List<Companion>>(const []);
  final phones = ValueNotifier<List<PhoneContact>>(const []);
  final pending = ValueNotifier<PendingShare?>(null);

  HttpsCallable _fn(String name) =>
      FirebaseFunctions.instanceFor(region: 'southamerica-east1').httpsCallable(name,
          options: HttpsCallableOptions(timeout: const Duration(seconds: 15)));

  static List<Companion> _list(Object? v) => [
        for (final m in (v as List? ?? const []))
          (uid: '${(m as Map)['uid']}', name: '${m['name'] ?? ''}'),
      ];

  /// O que o celular já sabe (na hora, também sem internet).
  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    try {
      people.value = _list(jsonDecode(p.getString(_kPeople) ?? '[]'));
      phones.value = [
        for (final m in jsonDecode(p.getString(_kPhones) ?? '[]') as List)
          (name: '${m['name']}', phone: '${m['phone']}'),
      ];
    } catch (e) {
      debugPrint('Acompanhantes: $e');
    }
  }

  /// Confere no servidor quem aceitou ou saiu.
  Future<void> refresh() async {
    final r = (await _fn('companionList').call()).data as Map;
    people.value = _list(r['people']);
    following.value = _list(r['following']);
    (await SharedPreferences.getInstance()).setString(_kPeople,
        jsonEncode([for (final c in people.value) {'uid': c.uid, 'name': c.name}]));
  }

  Future<String> invite(String name) async =>
      '${((await _fn('companionInvite').call({'name': name})).data as Map)['code']}';

  /// Aceita acompanhar; devolve o nome de quem convidou.
  Future<String> accept(String code, String name) async {
    final r = (await _fn('companionAccept').call({'code': code, 'name': name})).data as Map;
    await refresh().catchError((_) {});
    return '${r['name']}';
  }

  Future<void> remove(String uid) async {
    await _fn('companionRemove').call({'uid': uid});
    await refresh();
  }

  Future<void> setPhones(List<PhoneContact> l) async {
    phones.value = l;
    (await SharedPreferences.getInstance()).setString(_kPhones,
        jsonEncode([for (final c in l) {'name': c.name, 'phone': c.phone}]));
  }

  /// Avisa quem tem o UauGo. [kind]: 'live' (token) ou 'join' (código).
  Future<({List<String> sent, List<String> failed})> notify(
      String kind, String id, List<Companion> to) async {
    if (to.isEmpty) return (sent: const <String>[], failed: const <String>[]);
    try {
      final r = (await _fn('shareTripNotify')
              .call({'kind': kind, 'id': id, 'to': [for (final c in to) c.uid]}))
          .data as Map;
      return (sent: List<String>.from(r['sent']), failed: List<String>.from(r['failed']));
    } catch (e) {
      debugPrint('Compartilhar viagem: $e');
      return (sent: const <String>[], failed: [for (final c in to) c.name]);
    }
  }
}
