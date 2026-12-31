import 'package:comboio/logic/shared_place.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pedidos do Assistente/Gemini (formatos do Google)', () {
    expect(parseSharedPlace('geo:0,0?q=Googleplex')!.query, 'Googleplex');
    final a = parseSharedPlace('assistente:geo:0,0?q=1600+Amphitheatre+parkway&mode=d&intent=navigation')!;
    expect(a.query, '1600 Amphitheatre parkway');
    final b = parseSharedPlace('geo:1.1,2.2?q=Starbucks+on+Main+Street&mode=d')!;
    expect((b.lat, b.lng, b.label), (1.1, 2.2, 'Starbucks on Main Street'));
    expect(parseSharedPlace('geo:1.1,2.2?mode=d&intent=navigation')!.hasCoords, isTrue);
    expect(isAddStop('geo:0,0?q=posto&intent=add_a_stop'), isTrue);
    expect(isAddStop('navigate:geo:0,0?q=posto&intent=navigation'), isFalse);
    expect(isAddStop('geo:1.1,2.2'), isFalse);
  });

  test('geo com coordenada', () {
    final p = parseSharedPlace('geo:-25.4284,-49.2733')!;
    expect(p.lat, -25.4284);
    expect(p.lng, -49.2733);
  });

  test('geo 0,0 com coordenada e nome no q', () {
    final p = parseSharedPlace('geo:0,0?q=-27.59,-48.55(Ponte%20Herc%C3%ADlio%20Luz)')!;
    expect(p.lat, -27.59);
    expect(p.label, 'Ponte Hercílio Luz');
  });

  test('geo 0,0 com endereço escrito', () {
    final p = parseSharedPlace('geo:0,0?q=Rua+XV+de+Novembro,+100,+Curitiba')!;
    expect(p.hasCoords, isFalse);
    expect(p.query, 'Rua XV de Novembro, 100, Curitiba');
  });

  test('google.navigation', () {
    final p = parseSharedPlace('google.navigation:q=-23.55,-46.63')!;
    expect(p.lng, -46.63);
  });

  test('link do Maps com q=lat,lng (localização do WhatsApp)', () {
    final p = parseSharedPlace('https://maps.google.com/?q=-22.9068,-43.1729')!;
    expect(p.lat, -22.9068);
  });

  test('link de lugar usa o alfinete, não o centro da tela', () {
    final p = parseSharedPlace('https://www.google.com/maps/place/Madalosso/'
        '@-25.39,-49.27,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d-25.3911!4d-49.2702')!;
    expect(p.lat, -25.3911);
    expect(p.lng, -49.2702);
    expect(p.label, 'Madalosso');
  });

  test('link de busca', () {
    final p = parseSharedPlace('https://www.google.com/maps/search/Serra+do+Rio+do+Rastro')!;
    expect(p.query, 'Serra do Rio do Rastro');
  });

  test('link de rota usa o destino', () {
    final p = parseSharedPlace(
        'https://www.google.com/maps/dir/?api=1&destination=Urubici%2C+SC')!;
    expect(p.query, 'Urubici, SC');
  });

  test('compartilhar do Maps: nome + link curto', () {
    final p = parseSharedPlace('Restaurante Madalosso\nhttps://maps.app.goo.gl/AbC123')!;
    expect(p.shortLink.toString(), 'https://maps.app.goo.gl/AbC123');
    expect(p.label, 'Restaurante Madalosso');
  });

  test('Waze', () {
    final p = parseSharedPlace('https://waze.com/ul?ll=-26.9,-49.06&navigate=yes')!;
    expect(p.lat, -26.9);
  });

  test('endereço escrito em várias linhas', () {
    final p = parseSharedPlace('Av. Brasil, 500\nCentro\nBlumenau - SC')!;
    expect(p.query, 'Av. Brasil, 500, Centro, Blumenau - SC');
  });

  test('coordenada solta', () {
    expect(parseSharedPlace('-25.4284, -49.2733')!.hasCoords, isTrue);
  });

  test('link que não é de mapa nem texto útil', () {
    expect(parseSharedPlace('https://youtube.com/watch?v=x'), isNull);
    expect(parseSharedPlace('oi'), isNull);
  });

  test('link do convite de clube (QR code)', () {
    expect(clubCodeFromLink('uaugo://clube?c=ABCD2345'), 'ABCD2345');
    expect(clubCodeFromLink('https://helpaitechcomboio.web.app/clube?c=abcdefgh2345'),
        'ABCDEFGH2345');
    expect(clubCodeFromLink('uaugo://clube?c=XYZ'), isNull);
    expect(clubCodeFromLink('geo:0,0?q=Curitiba'), isNull);
  });
  test('rota com paradas do site (uaugo://rota)', () {
    final r = routeFromLink(
        'uaugo://rota?p=-21.17,-47.81,Parada%20A|-22.0,-47.9|-22.75,-45.59,Campos%2C%20SP');
    expect(r, isNotNull);
    expect(r!.length, 3);
    expect(r[0].name, 'Parada A');
    expect(r[1].name, 'Ponto 2');
    expect(r[2].lat, -22.75);
    expect(r[2].name, 'Campos, SP');
    // inválidos são ignorados; sem nenhum válido = null
    expect(routeFromLink('uaugo://rota?p=abc|0,0|99,10')?.length, isNull);
    expect(routeFromLink('uaugo://rota?p=1,2|x')!.length, 1);
    expect(routeFromLink('uaugo://clube?c=ABCDEFGH'), isNull);
    expect(routeFromLink('geo:1,2'), isNull);
  });

  test('Apple Mapas: coordenada com nome, endereço e link curto', () {
    final a = parseSharedPlace('https://maps.apple.com/?ll=-21.1775,-47.8103&q=Sesc')!;
    expect((a.lat, a.lng, a.label), (-21.1775, -47.8103, 'Sesc'));
    final b = parseSharedPlace(
        'https://maps.apple.com/place?address=Rua%20Visconde%20de%20Inha%C3%BAma,%20174&coordinate=-21.1741,-47.8052&name=Local%20marcado')!;
    expect((b.lat, b.lng, b.label), (-21.1741, -47.8052, 'Local marcado'));
    expect(parseSharedPlace('https://maps.apple.com/?address=Rua%20X,%20174,%20Centro')!.query,
        'Rua X, 174, Centro');
    final c = parseSharedPlace('https://maps.apple.com/?ll=-21.1,-47.8&q=-21.1,-47.8')!;
    expect((c.lat, c.label), (-21.1, null));
    final d = parseSharedPlace('Sesc\nhttps://maps.apple/p/abc123')!;
    expect((d.shortLink!.host, d.label), ('maps.apple', 'Sesc'));
  });
}
