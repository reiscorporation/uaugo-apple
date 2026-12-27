import 'dart:convert';

import 'package:comboio/logic/voice_commands.dart';
import 'package:comboio/models/hazard.dart';
import 'package:comboio/logic/find_places.dart';
import 'package:comboio/logic/group_requests.dart';
import 'package:flutter_test/flutter_test.dart';

/// Monta um resultado no formato do Vosk.
String vosk(String text, [double conf = 1]) => jsonEncode({
      'text': text,
      'result': [
        for (final w in text.split(' ')) {'word': w, 'conf': conf}
      ],
    });

void main() {
  test('parada por voz: "parar no posto" e "adicionar parada"', () {
    String j(String t) =>
        '{"text":"$t","result":[${t.split(' ').map((w) => '{"word":"$w","conf":0.95}').join(',')}]}';
    final a = parseVoiceResult(j('uau go parar no posto'));
    expect((a as FindCommand).category, FindCategory.fuel);
    final b = parseVoiceResult(j('uau go parada restaurante'));
    expect((b as FindCommand).category, FindCategory.food);
    final c = parseVoiceResult(j('uau go adicionar parada'));
    expect((c as WakeCommand).find, isTrue);
    expect(parseVoiceResult(j('uau go cancelar parada')), isA<CancelStopCommand>());
    expect(parseVoiceResult(j('uau go cancelar')), isA<CancelCommand>());
    // "parada banheiro" continua sendo pedido ao grupo.
    expect(parseVoiceResult(j('uau go parada banheiro')), isA<GroupRequestCommand>());
  });

  test('pedidos ao grupo por voz', () {
    String j(String t) =>
        '{"text":"$t","result":[${t.split(' ').map((w) => '{"word":"$w","conf":0.95}').join(',')}]}';
    final a = parseVoiceResult(j('uau go preciso abastecer'));
    expect(a, isA<GroupRequestCommand>());
    expect((a as GroupRequestCommand).request, GroupRequest.fuel);
    final b = parseVoiceResult(j('banheiro'), context: VoiceContext.wake);
    expect((b as GroupRequestCommand).request, GroupRequest.restroom);
    expect(voiceGrammar(), contains('uau go fiquei para trás'));
    expect(groupRequestSpeech('Ricardo', GroupRequest.fuel),
        'Ricardo precisa abastecer');
  });

  group('Comandos de voz (UauGo)', () {
    test('"UauGo, radar" (reconhecido como "uau go radar") marca radar', () {
      final c = parseVoiceResult(vosk('uau go radar'));
      expect(c, isA<ReportCommand>());
      expect((c as ReportCommand).type, HazardType.radar);
    });

    test('todos os alertas da lista são reconhecidos', () {
      voiceAlertWords.forEach((word, type) {
        final c = parseVoiceResult(vosk('uau go $word'));
        expect((c as ReportCommand).type, type, reason: word);
      });
    });

    test('cancelar', () {
      expect(parseVoiceResult(vosk('uau go cancelar')), isA<CancelCommand>());
    });

    test('"UauGo, ir para" (com ou sem o destino logo depois)', () {
      expect(parseVoiceResult(vosk('uau go ir para')), isA<GoToCommand>());
      expect(parseVoiceResult(vosk('uau go ir para [unk]')), isA<GoToCommand>());
      expect(parseVoiceResult(vosk('[unk] uau go ir para')), isA<GoToCommand>());
      expect(parseVoiceResult(vosk('uau go ir para', 0.4)), isNull);
      expect(voiceGrammar(), contains('uau go ir para'));
    });

    test('"UauGo, ir para casa" / "... para o trabalho": local salvo', () {
      expect((parseVoiceResult(vosk('uau go ir para casa')) as GoToCommand).saved, 'casa');
      expect((parseVoiceResult(vosk('uau go ir para o trabalho')) as GoToCommand).saved,
          'trabalho');
      expect((parseVoiceResult(vosk('uau go ir para')) as GoToCommand).saved, isNull);
      expect(voiceGrammar(), contains('uau go ir para casa'));
    });

    test('destino falado: tira as palavras de comando do começo', () {
      expect(cleanDestination('ir para São João da Boa Vista'), 'São João da Boa Vista');
      expect(cleanDestination('Ir pra Curitiba'), 'Curitiba');
      expect(cleanDestination('me leva para o Mercado Público'), 'Mercado Público');
      expect(cleanDestination('quero ir para a Praia Mole'), 'Praia Mole');
      expect(cleanDestination('rota para Urubici'), 'Urubici');
      expect(cleanDestination('Posto Shell em Urubici'), 'Posto Shell em Urubici');
      expect(cleanDestination('para'), 'para'); // nada além do comando: mantém
    });

    test('[unk] no começo (silêncio antes de falar) é ignorado', () {
      final c = parseVoiceResult(vosk('[unk] uau go lombada'));
      expect((c as ReportCommand).type, HazardType.bump);
    });

    test('exclamações com "uau" não disparam nada', () {
      for (final t in [
        'uau radar', // sem o "go"
        'uau [unk]', // "uau, que paisagem linda"
        'uau que [unk]',
        'uau olha [unk]',
        'uau go [unk]',
        'radar',
      ]) {
        expect(parseVoiceResult(vosk(t)), isNull, reason: t);
      }
    });

    test('pedaço de conversa ([unk] no meio) é ignorado', () {
      expect(parseVoiceResult(vosk('uau go [unk] radar')), isNull);
      expect(parseVoiceResult(vosk('')), isNull);
    });

    test('confiança baixa é ignorada', () {
      expect(parseVoiceResult(vosk('uau go radar', 0.4)), isNull);
    });

    test('sim/não exigem confiança alta', () {
      expect((parseVoiceResult(vosk('sim', 0.97)) as AnswerCommand).yes, isTrue);
      expect((parseVoiceResult(vosk('não', 0.9)) as AnswerCommand).yes, isFalse);
      // Caso real do teste com ruído: conversa virou "não" com 0,74.
      expect(parseVoiceResult(vosk('não', 0.74)), isNull);
    });

    test('a gramática tem os comandos, as exclamações e o [unk]', () {
      final g = (jsonDecode(voiceGrammar()) as List).cast<String>();
      expect(g, containsAll(['uau go radar', 'uau go área de risco',
          'uau go cancelar', 'uau [unk]', 'sim', 'não', '[unk]']));
    });

    test('JSON inválido não quebra', () {
      expect(parseVoiceResult('isto não é json'), isNull);
    });
  });

  group('nome dito "uá-go" (27/12)', () {
    String vosk(List<(String, double, double, double)> w) => jsonEncode({
          'text': w.map((x) => x.$1).join(' '),
          'result': [
            for (final x in w)
              {'word': x.$1, 'conf': x.$2, 'start': x.$3, 'end': x.$4}
          ],
        });
    test('"go ir para" (engoliu o "uau") pergunta o destino', () {
      final c = parseVoiceResult(vosk([
        ('go', 1.0, .94, 1.17), ('ir', .97, 1.17, 1.3), ('para', .96, 1.3, 1.6),
        ('[unk]', .6, 1.6, 2.2),
      ]));
      expect(c, isA<GoToCommand>());
      expect((c as GoToCommand).saved, isNull);
    });
    test('conversa parecida não conta', () {
      // "amigo, ir para casa" (go curto) e "logo vamos ir para casa" (vão).
      expect(parseVoiceResult(vosk([
        ('go', .89, 1.05, 1.14), ('ir', .97, 1.14, 1.3), ('para', .96, 1.3, 1.6),
        ('casa', .99, 1.6, 2.0),
      ])), isNull);
      expect(parseVoiceResult(vosk([
        ('go', .99, .77, 1.05), ('ir', .97, 1.26, 1.3), ('para', .96, 1.3, 1.6),
        ('casa', .99, 1.6, 2.0),
      ])), isNull);
    });
    test('"go radar" não marca alerta', () {
      expect(parseVoiceResult(vosk([('go', 1.0, .9, 1.2), ('radar', 1.0, 1.2, 1.7)])), isNull);
    });
    test('nome em 50% com comando claro vale; comando duvidoso não', () {
      expect(parseVoiceResult(vosk([
        ('uau', .5, .8, .95), ('go', 1.0, .95, 1.17), ('ir', .97, 1.17, 1.3),
        ('para', .96, 1.3, 1.6), ('[unk]', .6, 1.6, 2.2),
      ])), isA<GoToCommand>());
      expect(parseVoiceResult(vosk([
        ('uau', 1.0, .8, .95), ('go', 1.0, .95, 1.17), ('radar', .4, 1.17, 1.6),
      ])), isNull);
    });
  });
}
