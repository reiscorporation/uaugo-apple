import 'package:comboio/services/route_engine_service.dart';
import 'package:flutter_test/flutter_test.dart';

// 28/12: em pista dupla o recálculo saía pela pista do sentido oposto.
void main() {
  test('rota começa na pista de quem está andando', () {
    expect(RouteEngineService.startSide(279.4),
        {'heading': 279, 'heading_tolerance': 60, 'radius': 40});
    expect(RouteEngineService.startSide(359.8)['heading'], 0);
  });

  test('parado ou sem rumo: pedido como antes', () {
    expect(RouteEngineService.startSide(null), isEmpty);
    expect(RouteEngineService.startSide(-1), isEmpty);
    expect(RouteEngineService.startSide(double.nan), isEmpty);
  });
}
