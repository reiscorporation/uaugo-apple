import CarPlay
import CoreLocation
import Flutter
import GoogleMaps
import MapKit
import MapLibre
import UIKit
import WebKit

/// 14/12 (Ricardo: o UauGo fechou no CarPlay ao falar um alerta com o Spotify
/// na frente). Sem "completion", se o CarPlay recusa mostrar/fechar uma tela
/// (ex.: o UauGo não está na frente), o iOS lança exceção e fecha o app. Com
/// ela, a recusa só vira um aviso no log.
func cpDone(_ ok: Bool, _ err: Error?) {
  if let e = err { NSLog("UauGo CarPlay: tela recusada: %@", "\(e)") }
}

class SceneDelegate: FlutterSceneDelegate {
  /// Tela do celular com o motor do Flutter que já roda desde a abertura do
  /// app (AppDelegate.flutterEngine), o mesmo que atende o CarPlay.
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    if let ws = scene as? UIWindowScene, let app = UIApplication.shared.delegate as? AppDelegate {
      let engine = app.flutterEngine
      var vc = (engine.viewController as? FlutterViewController)
        ?? FlutterViewController(engine: engine, nibName: nil, bundle: nil)
      // 09/12: o app pode ter aberto só pelo CarPlay; aí a tela do Flutter
      // estava escondida atrás do mapa do carro. Vem para o celular.
      if vc.parent != nil {
        vc.willMove(toParent: nil)
        vc.view.removeFromSuperview()
        vc.removeFromParent()
      }
      // 15/12 (Ricardo: fechou o app no iPhone, reabriu pelo CarPlay e, ao
      // abrir no celular, tela preta). A tela do Flutter criada na tela do
      // carro não volta a desenhar no celular: cria uma nova, já no celular
      // (o app em si, rota e telas, continua o mesmo).
      if CarBridgeIOS.shared.flutterBornInCar {
        CarBridgeIOS.shared.flutterBornInCar = false
        engine.viewController = nil
        vc = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
      }
      vc.view.window?.rootViewController = nil
      vc.view.isUserInteractionEnabled = true
      let w = UIWindow(windowScene: ws)
      w.rootViewController = vc
      window = w
      w.makeKeyAndVisible()
      // 15/12 (Ricardo: na 1.2.82 o CarPlay seguia sem rota com o iPhone
      // bloqueado): bloqueado, a tela do celular para de desenhar e o
      // Flutter fica sem quadros (a prévia e o mapa não abrem, a rota não
      // chega ao carro). Com o CarPlay ligado, a tela do Flutter vai para
      // trás do mapa do carro, que continua desenhando; volta ao desbloquear.
      let nc = NotificationCenter.default
      nc.addObserver(forName: UIScene.didEnterBackgroundNotification, object: scene, queue: .main) { _ in
        // Depois da foto da tela que o iOS tira ao sair (troca de apps).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
          guard ws.activationState == .background else { return }
          CarBridgeIOS.shared.carPlay?.adoptFlutter()
        }
      }
      nc.addObserver(forName: UIScene.willEnterForegroundNotification, object: scene, queue: .main) {
        [weak self] _ in self?.takeFlutterBack()
      }
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    // App fechado e aberto por um link (menu Compartilhar, clube, rota).
    connectionOptions.urlContexts.forEach { SharedPlaceBridgeIOS.shared.handle($0.url) }
  }

  /// Link com o app já aberto. Os outros (login) seguem para os plugins.
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    URLContexts.forEach { SharedPlaceBridgeIOS.shared.handle($0.url) }
    let others = URLContexts.filter { $0.url.scheme?.lowercased() != "uaugo" }
    if !others.isEmpty { super.scene(scene, openURLContexts: others) }
  }

  /// A tela do Flutter de volta ao celular (estava atrás do mapa do carro).
  func takeFlutterBack() {
    guard let w = window, let app = UIApplication.shared.delegate as? AppDelegate else { return }
    let engine = app.flutterEngine
    let vc = (engine.viewController as? FlutterViewController)
      ?? FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    if w.rootViewController === vc { return }
    if vc.parent != nil {
      vc.willMove(toParent: nil)
      vc.view.removeFromSuperview()
      vc.removeFromParent()
    }
    vc.view.isUserInteractionEnabled = true
    w.rootViewController = vc
    w.makeKeyAndVisible()
  }
}

// MARK: - Ponte com o Flutter (mesmo canal "uaugo/car" do Android Auto)

/// 24/11: o app manda para cá o mesmo estado que manda ao Android Auto
/// (lib/services/car_service.dart). Aqui ele vai para a tela do CarPlay.
final class CarBridgeIOS {
  static let shared = CarBridgeIOS()

  private var channel: FlutterMethodChannel?
  weak var carPlay: CarPlaySceneDelegate?
  /// 15/12: a tela do Flutter foi criada escondida na tela do carro (app
  /// aberto só pelo CarPlay); o celular cria uma nova ao abrir.
  var flutterBornInCar = false
  /// 12/12: o UauGo no painel dividido do CarPlay (Dashboard).
  weak var dashboard: CarDashboardSceneDelegate?
  /// Última posição mandada pelo celular (sem ela, o CarPlay usa o GPS dele).
  var lastUpdateAt = Date.distantPast
  /// 09/12: quando a posição mandada pelo celular mudou pela última vez. Com o
  /// iPhone bloqueado o app podia seguir mandando a MESMA posição (GPS do app
  /// parado) e o GPS do CarPlay nunca assumia: o carro congelava.
  var lastMoveAt = Date.distantPast
  private var lastLat = 0.0, lastLng = 0.0
  /// O GPS do CarPlay está movendo o veículo (o do app ficou parado).
  var nativeDrives = false
  private(set) var connected = false
  private(set) var last: [String: Any] = [:]
  private(set) var route: [CLLocationCoordinate2D] = []
  /// Em expedição (comboio): SOS vai ao grupo e o mapa troca solo/comboio.
  private(set) var groupOn = false
  /// 15/12: último texto e ação da faixa do comboio (mostra só quando muda).
  private var groupText = "", groupAction = ""
  /// Vista do carro: 0 = mapa, 2 = 3D (a mesma regra do Android Auto).
  var mode3d = 0
  /// Último comando de cada tipo da cena 3D (a página nova recebe ao abrir).
  private(set) var sim3dLast: [String: String] = [:]
  /// Foto/ícone do veículo do piloto (a mesma do mapa do celular).
  private(set) var vehicleImage: UIImage?
  /// 08/12: colegas da expedição (minimapa): nome, posição, cor e sem sinal.
  private(set) var members: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)] = []
  /// 08/12: desenho de cada colega (o mesmo do mapa do celular: foto, ou
  /// carro/moto na cor salva, com o nome), por nome.
  private(set) var memberIcons: [String: UIImage] = [:]
  /// 08/12: casa, trabalho, locais salvos e recentes (como no Android Auto).
  private(set) var destinations: [(name: String, lat: Double, lng: Double)] = []
  /// 09/12: alertas por perto (id, lat, lng, emoji, nome, é meu), para
  /// "Remover meu alerta" no CarPlay (como no Android Auto).
  private(set) var hazards: [(id: String, lat: Double, lng: Double, emoji: String, label: String, mine: Bool)] = []
  /// 09/12: comboios da pessoa (código, nome) para entrar pelo CarPlay.
  private(set) var expeditions: [(code: String, name: String)] = []
  /// 08/12: contato de emergência (SOS por mensagem / ligar).
  private(set) var emergencyName: String?
  private(set) var emergencyPhone: String?
  /// Números do SOS do país atual (número, nome), do servidor pelo Dart.
  private(set) var emergencyNumbers: [(String, String)] = []

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "uaugo/car", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    channel = ch
  }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    // 15/12 (foto do Ricardo: rota traçada e "Iniciando o UauGo…" na tela
    // do CarPlay, mesmo desbloqueando): o aviso só saía com a posição do
    // app. Qualquer mensagem do app já prova que ele está rodando.
    if call.method != "connected" && call.method != "visible" { carPlay?.appAlive() }
    switch call.method {
    case "connected":
      result(connected)
    case "visible":
      result(visible)
    case "update":
      if let m = call.arguments as? [String: Any] {
        last = m
        lastUpdateAt = Date()
        let la = (m["lat"] as? NSNumber)?.doubleValue ?? 0
        let lo = (m["lng"] as? NSNumber)?.doubleValue ?? 0
        if abs(la - lastLat) > 0.000002 || abs(lo - lastLng) > 0.000002 {
          lastLat = la
          lastLng = lo
          lastMoveAt = Date()
          nativeDrives = false
        }
        carPlay?.apply(m)
        dashboard?.apply(m)
      }
      result(nil)
    case "route":
      route = Self.coords(call.arguments)
      carPlay?.applyRoute(route)
      dashboard?.mapVC.setRoute(route)
      result(nil)
    case "clear":
      clearLocal()
      result(nil)
    case "clearNav":
      carPlay?.endNav()
      result(nil)
    case "toast":
      if let t = call.arguments as? String { carPlay?.toast(t) }
      result(nil)
    case "searchResults":
      // Lugares à frente na rota (lupa do CarPlay, 26/11).
      let list = (call.arguments as? [[String: Any]] ?? []).map {
        (id: $0["id"] as? String ?? "", name: $0["n"] as? String ?? "", info: $0["s"] as? String ?? "")
      }
      carPlay?.showResults(list)
      result(nil)
    case "liveResults":
      let m = call.arguments as? [String: Any] ?? [:]
      let list = (m["items"] as? [[String: Any]] ?? []).map {
        (id: $0["id"] as? String ?? "", name: $0["n"] as? String ?? "", info: $0["s"] as? String ?? "")
      }
      carPlay?.showLiveResults(m["q"] as? String ?? "", list)
      result(nil)
    case "carLayout":
      // 15/12: câmera e margens do carro vindas do servidor (mapa/config.json).
      if let j = call.arguments as? String {
        CarLayout.save(j)
        carPlay?.layoutChanged()
        dashboard?.mapVC.layoutChanged()
      }
      result(nil)
    case "mapStyle":
      // 07/12: mapa próprio no 2D do CarPlay (o do Google parava de desenhar
      // com o iPhone bloqueado). O estilo vem do app e fica guardado.
      if let m = call.arguments as? [String: Any],
         let day = m["day"] as? String, let night = m["night"] as? String {
        CarPlayMapViewController.saveStyles(day: day, night: night)
        carPlay?.mapStyleChanged()
        dashboard?.mapVC.reloadStyle()
      }
      result(nil)
    case "vehicleImage":
      if let d = call.arguments as? FlutterStandardTypedData, let img = UIImage(data: d.data) {
        vehicleImage = img
        carPlay?.vehicleImageChanged()
        dashboard?.vehicleChanged()
      }
      result(nil)
    case "mode3d":
      if let m = call.arguments as? Int {
        mode3d = m
        carPlay?.update3d()
      }
      result(nil)
    case "sim3d":
      // Comando da cena 3D (a mesma do celular), em JavaScript.
      if let js = call.arguments as? String {
        let key = js.components(separatedBy: "(").first ?? js
        sim3dLast[key] = js
        carPlay?.run3d(js)
      }
      result(nil)
    case "members":
      // [nome, lat, lng, cor RGB, sem sinal] de cada colega (08/12).
      let a = call.arguments as? [Any] ?? []
      var out: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)] = []
      var i = 0
      while i + 4 < a.count {
        if let n = a[i] as? String, let la = (a[i + 1] as? NSNumber)?.doubleValue,
           let lo = (a[i + 2] as? NSNumber)?.doubleValue {
          out.append((n, la, lo, (a[i + 3] as? NSNumber)?.intValue ?? 0xFF7A1A, a[i + 4] as? Bool ?? false))
        }
        i += 5
      }
      members = out
      carPlay?.refreshMini()
      result(nil)
    case "destinations":
      destinations = (call.arguments as? [[String: Any]] ?? []).compactMap { m in
        guard let n = m["n"] as? String, let la = (m["la"] as? NSNumber)?.doubleValue,
              let lo = (m["lo"] as? NSNumber)?.doubleValue else { return nil }
        return (n, la, lo)
      }
      dashboard?.refreshButtons()
      result(nil)
    case "expeditions":
      expeditions = (call.arguments as? [[String: Any]] ?? []).compactMap { m in
        guard let c = m["c"] as? String else { return nil }
        return (c, (m["n"] as? String) ?? c)
      }
      result(nil)
    case "emergency":
      let m = call.arguments as? [String: Any]
      emergencyName = m?["name"] as? String
      emergencyPhone = m?["phone"] as? String
      emergencyNumbers = (m?["numbers"] as? [[String]] ?? []).compactMap {
        $0.count > 1 ? ($0[0], $0[1]) : nil
      }
      result(nil)
    case "memberIcons":
      var icons: [String: UIImage] = [:]
      for (k, v) in call.arguments as? [String: Any] ?? [:] {
        if let d = v as? FlutterStandardTypedData, let img = UIImage(data: d.data, scale: 3) {
          icons[k] = img
        }
      }
      memberIcons = icons
      carPlay?.refreshMini()
      result(nil)
    case "group":
      let g = call.arguments as? [String: Any]
      let on = g?["on"] as? Bool ?? false
      if on != groupOn {
        groupOn = on
        carPlay?.refreshButtons()
      }
      // 15/12 (Ricardo: "no CarPlay não apareceu o banner de alerta na
      // expedição"): a faixa do comboio do Android Auto (SOS, pedido dos
      // colegas, confirmações) era ignorada aqui. Agora aparece no mapa e,
      // se dá para responder (confirmar o pedido, cancelar meu SOS), abre a
      // pergunta com o botão, como tocar na faixa do Android Auto.
      let text = on ? (g?["text"] as? String ?? "") : ""
      let act = on ? (g?["action"] as? String ?? "") : ""
      if text != groupText {
        groupText = text
        if !text.isEmpty { carPlay?.toast(text) }
      }
      if act != groupAction {
        groupAction = act
        if !act.isEmpty { carPlay?.showGroupAction(text, action: act) }
      }
      result(nil)
    case "ask":
      // Pergunta sim/não (pedágio, continuar a rota...), como no Android Auto.
      if let m = call.arguments as? [String: Any] { carPlay?.showAsk(m) }
      result(nil)
    case "found":
      if let m = call.arguments as? [String: Any] { carPlay?.showFound(m) }
      result(nil)
    case "closeAsk":
      carPlay?.closeAsk()
      result(nil)
    case "summary":
      // Resumo da viagem (06/12), o mesmo do celular.
      if let m = call.arguments as? [String: Any] { carPlay?.showSummary(m) }
      result(nil)
    case "tollEdit":
      if let m = call.arguments as? [String: Any] {
        carPlay?.showTollEdit(title: m["title"] as? String ?? "",
                              cents: (m["cents"] as? NSNumber)?.intValue ?? 0)
      }
      result(nil)
    case "speedEdit":
      if let m = call.arguments as? [String: Any] {
        carPlay?.showSpeedEdit(title: m["title"] as? String ?? "",
                               current: (m["current"] as? NSNumber)?.intValue,
                               radar: m["radar"] as? Bool ?? false, page: 0)
      }
      result(nil)
    case "voiceSearch":
      // Destino falado na busca do carro (07/12).
      if let t = call.arguments as? String { carPlay?.voiceDestination(t) }
      result(nil)
    case "hazards":
      // [id, lat, lng, emoji, nome, meu, ...] (o mesmo do Android Auto).
      let a = call.arguments as? [Any] ?? []
      var out: [(id: String, lat: Double, lng: Double, emoji: String, label: String, mine: Bool)] = []
      var i = 0
      while i + 5 < a.count {
        if let id = a[i] as? String, let la = (a[i + 1] as? NSNumber)?.doubleValue,
           let lo = (a[i + 2] as? NSNumber)?.doubleValue {
          out.append((id, la, lo, a[i + 3] as? String ?? "", a[i + 4] as? String ?? "",
                      (a[i + 5] as? Bool) ?? false))
        }
        i += 6
      }
      hazards = out
      result(nil)
    case "closeAlerts":
      // O alerta / a busca falada deu certo: volta ao mapa.
      carPlay?.backToMap()
      result(nil)
    default:
      // Coisas só do Android Auto (3D, busca no carro, pins...): ignora.
      result(nil)
    }
  }

  static func coords(_ a: Any?) -> [CLLocationCoordinate2D] {
    var v: [Double] = []
    if let d = a as? [Double] {
      v = d
    } else if let n = a as? [NSNumber] {
      v = n.map { $0.doubleValue }
    } else if let t = a as? FlutterStandardTypedData {
      v = t.data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
    }
    var out: [CLLocationCoordinate2D] = []
    var i = 0
    while i + 1 < v.count {
      out.append(CLLocationCoordinate2D(latitude: v[i], longitude: v[i + 1]))
      i += 2
    }
    return out
  }

  func setConnected(_ on: Bool) {
    connected = on
    channel?.invokeMethod("connected", arguments: on)
    pushVisible()
  }

  /// 12/12 (Ricardo: "no iPhone com o CarPlay deve ficar igual ao Android"):
  /// o UauGo aparecendo na tela do carro (tela cheia ou painel dividido). O
  /// celular passa a mostrar só as próximas conversões e os alertas à frente.
  var carFg = false { didSet { pushVisible() } }
  var dashFg = false { didSet { pushVisible() } }
  var visible: Bool { connected && (carFg || dashFg) }
  private var sentVisible: Bool?

  func pushVisible() {
    let v = visible
    if v == sentVisible { return }
    sentVisible = v
    channel?.invokeMethod("visible", arguments: v)
  }

  /// Apaga a rota e encerra a navegação nas telas do carro. 15/12 (Ricardo:
  /// encerrada no CarPlay, a linha ficava até desbloquear o celular): o
  /// "Encerrar" do carro chama isto na hora, sem esperar o celular.
  func clearLocal() {
    route = []
    last = [:]
    carPlay?.applyRoute([])
    dashboard?.mapVC.setRoute([])
    carPlay?.endNav()
  }

  func action(_ a: String) {
    channel?.invokeMethod("action", arguments: a)
  }

  /// 09/12 (Ricardo: "CarPlay precisa funcionar com o iPhone bloqueado"):
  /// o GPS da cena do CarPlay segue com o celular bloqueado. Cada leitura vai
  /// ao app, que usa quando o GPS dele parar (a navegação inteira continua:
  /// setas, distância, chegada, radares).
  func sendGps(_ l: CLLocation) {
    channel?.invokeMethod("gps", arguments: [
      l.coordinate.latitude, l.coordinate.longitude, l.horizontalAccuracy,
      l.altitude, l.verticalAccuracy, l.course, l.courseAccuracy,
      l.speed, l.speedAccuracy, l.timestamp.timeIntervalSince1970 * 1000,
    ])
  }
}

// MARK: - Tela do CarPlay

/// Cena do CarPlay: mapa do Google com a rota e o veículo, manobras no
/// cartão do próprio CarPlay e botões de alerta e radar.
/// Só aparece no carro depois que a Apple liberar o recurso de navegação
/// (com.apple.developer.carplay-maps) para o UauGo.
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPMapTemplateDelegate,
  CPSearchTemplateDelegate, CPInterfaceControllerDelegate, CLLocationManagerDelegate {
  /// 03/12 (foto): com a rota minimizada no celular, o mapa do celular fecha
  /// e ninguém mais mandava a posição: o CarPlay ficava parado. Como no
  /// Android Auto, o carro tem o GPS dele e segue o veículo sozinho quando o
  /// celular não manda nada há 3 s.
  private let gps = CLLocationManager()
  private var gpsBearing = 0.0
  private var ic: CPInterfaceController?
  private var carWindow: CPWindow?
  private let mapVC = CarPlayMapViewController()
  private let mapTemplate = CPMapTemplate()
  private var session: CPNavigationSession?
  private var trip: CPTrip?
  private var maneuver: CPManeuver?
  private var maneuverKey = ""

  /// 15/12: celular bloqueado (ou outro app na frente dele) com o CarPlay
  /// ligado: a tela do Flutter passa para trás do mapa do carro, que segue
  /// desenhando, e o app continua montando as telas (rota nova pedida no
  /// carro, prévia, mapa). Volta ao celular ao abrir o app (SceneDelegate).
  func adoptFlutter() {
    guard ic != nil, let app = UIApplication.shared.delegate as? AppDelegate,
          let vc = app.flutterEngine.viewController as? FlutterViewController,
          vc.parent == nil else { return }
    let phone = vc.view.window
    if phone?.rootViewController === vc { phone?.rootViewController = nil }
    vc.view.removeFromSuperview()
    mapVC.addChild(vc)
    vc.view.frame = CGRect(origin: .zero, size: UIScreen.main.bounds.size)
    vc.view.isUserInteractionEnabled = false
    mapVC.view.insertSubview(vc.view, at: 0)
    vc.didMove(toParent: mapVC)
  }

  /// 09/12 (Ricardo: "o ícone do UauGo não inicia no CarPlay; o do Waze
  /// sim, sem abrir no celular"). Aberto só pelo carro, o iPhone não cria a
  /// tela do celular; sem ela o Flutter não monta nenhuma tela (nem a
  /// inicial, que abre o "Dirigir agora" ao ver o carro) e o CarPlay ficava
  /// em "Iniciando o UauGo…". A tela do Flutter fica então escondida atrás do
  /// mapa do carro, do tamanho da tela do celular; quando o celular abre o
  /// app, ela passa para lá (SceneDelegate).
  private func attachHiddenFlutterIfNeeded() {
    guard let app = UIApplication.shared.delegate as? AppDelegate else { return }
    let engine = app.flutterEngine
    if let vc = engine.viewController, let w = vc.view.window {
      // 15/12: o celular já estava bloqueado quando o carro conectou.
      if w.windowScene?.activationState == .background { adoptFlutter() }
      return
    }
    let vc = (engine.viewController as? FlutterViewController)
      ?? FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    if vc.parent != nil { return }
    CarBridgeIOS.shared.flutterBornInCar = true
    mapVC.addChild(vc)
    vc.view.frame = CGRect(origin: .zero, size: UIScreen.main.bounds.size)
    vc.view.isUserInteractionEnabled = false
    mapVC.view.insertSubview(vc.view, at: 0)
    vc.didMove(toParent: mapVC)
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController,
    to window: CPWindow
  ) {
    // Celular travado: o CarPlay abre o app sozinho; garante o Flutter rodando.
    _ = (UIApplication.shared.delegate as? AppDelegate)?.flutterEngine
    ic = interfaceController
    interfaceController.delegate = self
    carWindow = window
    // 04/12 (foto de referência do Ricardo): cartão da manobra VERDE (letra
    // branca) e o da chegada BRANCO, igual ao celular e ao Android Auto.
    mapTemplate.guidanceBackgroundColor = UIColor(red: 0x1E / 255.0, green: 0x6B / 255.0, blue: 0x3C / 255.0, alpha: 1)
    mapTemplate.tripEstimateStyle = .light
    gps.delegate = self
    gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    gps.activityType = .automotiveNavigation
    gps.allowsBackgroundLocationUpdates = true
    gps.pausesLocationUpdatesAutomatically = false
    gps.startUpdatingLocation()
    window.rootViewController = mapVC
    attachHiddenFlutterIfNeeded()
    mapTemplate.mapDelegate = self
    setupButtons()
    interfaceController.setRootTemplate(mapTemplate, animated: false, completion: cpDone)
    let b = CarBridgeIOS.shared
    b.carPlay = self
    b.carFg = true
    b.setConnected(true)
    applyRoute(b.route)
    mapVC.setVehicleImage(b.vehicleImage)
    mapVC.onMap = { [weak self] in self?.set3d(false) }
    mapVC.onScale = { [weak self] in self?.refreshButtons() }
    if !b.last.isEmpty { apply(b.last) }
  }

  // 12/12: o UauGo na frente ou atrás de outro app na tela do carro.
  func sceneWillEnterForeground(_ scene: UIScene) { CarBridgeIOS.shared.carFg = true }
  func sceneDidBecomeActive(_ scene: UIScene) { CarBridgeIOS.shared.carFg = true }
  func sceneDidEnterBackground(_ scene: UIScene) { CarBridgeIOS.shared.carFg = false }

  // Qualquer tela por cima do mapa (pedágio, velocidade, busca, SOS, alerta,
  // "mais"): esconde o 3D enquanto ela estiver aberta.
  func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) { coverFor(aTemplate) }

  func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) { coverFor(aTemplate) }

  /// Só as telas cheias (listas, busca); os avisos pequenos não cobrem o mapa.
  private func coverFor(_ t: CPTemplate) {
    if t === mapTemplate { mapVC.setCovered(false) }
    else if t is CPListTemplate || t is CPSearchTemplate { mapVC.setCovered(true) }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
    let b = CarBridgeIOS.shared
    b.sendGps(l)
    // Sem notícias do app há 3 s, ou o carro andando (> 11 km/h) e a posição
    // do app parada há 5 s: o GPS do CarPlay assume o veículo (09/12).
    let silent = Date().timeIntervalSince(b.lastUpdateAt) > 3
    let frozen = l.speed > 3 && Date().timeIntervalSince(b.lastMoveAt) > 5
    guard silent || frozen else { return }
    // Sem notícias do app: a faixa de alerta que estava na tela ficou velha.
    if silent { mapVC.setBanner(nil, alert: nil) }
    b.nativeDrives = true
    let kmh = max(0, Int((l.speed * 3.6).rounded()))
    if l.course >= 0 && l.speed > 1.5 { gpsBearing = l.course }
    mapVC.setDrive(speedKmh: kmh, nearTurn: false)
    mapVC.setVehicle(l.coordinate, bearing: gpsBearing)
    mapVC.setSpeed(kmh, limit: 0)
    mapVC.setOver(speed: false, radar: false)
  }

  func vehicleImageChanged() { mapVC.setVehicleImage(CarBridgeIOS.shared.vehicleImage) }

  func mapStyleChanged() { mapVC.reloadStyle() }
  func layoutChanged() { mapVC.layoutChanged() }

  /// 3D só com rota na tela (como no Android Auto). 09/12 (foto do Ricardo):
  /// na expedição a rota aparece antes da primeira manobra chegar, então a
  /// sessão do CarPlay ainda não existe; basta a rota para abrir o 3D.
  private var shows3d: Bool {
    CarBridgeIOS.shared.mode3d == 2 && CarBridgeIOS.shared.route.count >= 2
  }

  func update3d() {
    mapVC.set3d(shows3d, dark: CarBridgeIOS.shared.last["dark"] as? Bool ?? false)
    refreshButtons()
  }

  func run3d(_ js: String) { mapVC.run3d(js) }

  private func set3d(_ on: Bool) {
    let b = CarBridgeIOS.shared
    if on && b.route.count < 2 {
      toast(tx("3D opens when navigating", "O 3D abre ao navegar", "El 3D se abre al navegar"))
      return
    }
    b.mode3d = on ? 2 : 0
    b.action(on ? "view:3d" : "view:map")
    update3d()
  }

  // Arrastar o mapa com o dedo (tela de toque): o mapa fica onde o motorista
  // deixou e volta sozinho para o veículo 5 s depois (como no Android Auto).
  private var lastPan = CGPoint.zero

  func mapTemplateDidBeginPanGesture(_ mapTemplate: CPMapTemplate) { lastPan = .zero }

  func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint,
                   velocity: CGPoint) {
    mapVC.pan(by: CGPoint(x: translation.x - lastPan.x, y: translation.y - lastPan.y))
    lastPan = translation
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, didEndPanGestureWithVelocity velocity: CGPoint) {
    lastPan = .zero
  }

  // 09/12: pinça para aproximar/afastar, direto na tela (como no Waze).
  func mapTemplateDidBeginZoomGesture(_ mapTemplate: CPMapTemplate) {
    guard !shows3d else { return }
    mapVC.pinchBegan()
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdateZoomGestureWithCenter center: CGPoint,
                   scale: CGFloat, velocity: CGFloat) {
    guard !shows3d else { return }
    mapVC.pinch(scale: scale)
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, didEndZoomGestureWithVelocity velocity: CGFloat) {}

  // 03/12: o testador não conseguia arrastar o mapa na tela da moto (ela não
  // manda o arrasto ao app). "Mover o mapa" no menu "…" abre as setas do
  // próprio CarPlay; cada toque anda 1/3 da tela. Fechando as setas (ou 8 s
  // sem tocar), o mapa volta sozinho para o veículo.
  private var panIdle: DispatchWorkItem?

  func startPanning() {
    guard !shows3d else { return }
    mapTemplate.showPanningInterface(animated: true)
    armPanIdle()
  }

  private func armPanIdle() {
    panIdle?.cancel()
    let w = DispatchWorkItem { [weak self] in
      guard let self = self else { return }
      if self.mapTemplate.isPanningInterfaceVisible { self.mapTemplate.dismissPanningInterface(animated: true) }
      self.mapVC.recenter()
    }
    panIdle = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
  }

  func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
    let b = mapVC.view.bounds
    var d = CGPoint.zero
    if direction.contains(.up) { d.y += b.height / 3 }
    if direction.contains(.down) { d.y -= b.height / 3 }
    if direction.contains(.left) { d.x += b.width / 3 }
    if direction.contains(.right) { d.x -= b.width / 3 }
    mapVC.pan(by: d, holdSeconds: 7, animated: true)
    armPanIdle()
  }

  func mapTemplateDidDismissPanningInterface(_ mapTemplate: CPMapTemplate) {
    panIdle?.cancel()
    mapVC.recenter()
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnect interfaceController: CPInterfaceController,
    from window: CPWindow
  ) {
    endNav()
    gps.stopUpdatingLocation()
    CarBridgeIOS.shared.carPlay = nil
    CarBridgeIOS.shared.carFg = false
    // 12/12: o painel dividido pode continuar mostrando o UauGo.
    CarBridgeIOS.shared.setConnected(CarBridgeIOS.shared.dashboard != nil)
    ic = nil
    carWindow = nil
    // 15/12: a tela do Flutter estava atrás do mapa do carro (celular
    // bloqueado): volta para a tela do celular antes do mapa do carro sumir.
    for case let ws as UIWindowScene in UIApplication.shared.connectedScenes {
      (ws.delegate as? SceneDelegate)?.takeFlutterBack()
    }
  }

  private func tx(_ en: String, _ pt: String, _ es: String) -> String {
    switch CarBridgeIOS.shared.last["lang"] as? String {
    case "en": return en
    case "es": return es
    default: return pt
    }
  }

  /// Botões como os do Android Auto (03/12: no CarPlay faltavam e sumiam
  /// durante a navegação). Em cima à esquerda: lupa e SOS; à direita: alerta
  /// e radar móvel. No mapa (máx. 4): zoom +/−, norte para cima (ou ver o
  /// comboio, na expedição) e encerrar a navegação (pergunta antes).
  private func setupButtons() {
    // Sempre visíveis (o padrão do CarPlay esconde a barra navegando).
    mapTemplate.automaticallyHidesNavigationBar = false
    mapTemplate.hidesButtonsWithNavigationBar = false
    refreshButtons()
  }

  func refreshButtons() {
    let groupOn = CarBridgeIOS.shared.groupOn
    // 15/12 (foto na moto: tudo aglomerado): na tela pequena a barra de cima
    // fica só com os ícones (os botões do CarPlay têm o tamanho do texto).
    let small = CarPlayMapViewController.compact
    // Emojis coloridos, como os botões do celular (o CarPlay pinta os
    // desenhos da barra de uma cor só; o emoji mantém as cores).
    let search = CPBarButton(title: "🔍") { [weak self] _ in self?.showSearch() }
    let sos = CPBarButton(title: small ? "🆘" : "🆘 SOS") { [weak self] _ in self?.showSos() }
    let alert = CPBarButton(title: small ? "⚠️" : tx("⚠️ Alert", "⚠️ Alerta", "⚠️ Alerta")) { [weak self] _ in
      self?.showAlerts()
    }
    let radar = CPBarButton(title: small ? "📸" : "📸 Radar") { _ in
      CarBridgeIOS.shared.action("radar")
    }
    // 09/12 (Ricardo): no comboio, os pedidos ao grupo ("Preciso abastecer"…)
    // num toque, no lugar do radar (o radar móvel continua na lista de
    // alertas), como o 📢 do Android Auto.
    let group = CPBarButton(title: small ? "📢" : tx("📢 Group", "📢 Grupo", "📢 Grupo")) { [weak self] _ in
      self?.showGroupRequests()
    }
    mapTemplate.leadingNavigationBarButtons = [search, sos]
    // 16/12 (Ricardo): no 3D sai o radar móvel de cima (ele já está na lista
    // de alertas) e o alerta desce para a coluna do mapa, ao lado do
    // velocímetro; o canto de cima à direita fica livre para o minimapa.
    if shows3d {
      // 16/12 (Ricardo): o 📢 do comboio também desce, ao lado do alerta.
      mapTemplate.trailingNavigationBarButtons = []
    } else {
      mapTemplate.trailingNavigationBarButtons = groupOn ? [alert, group] : [alert, radar]
    }

    // No mapa (máx. 4): 3D/mapa, zoom + e − e "mais" (encerrar navegação,
    // norte para cima, ver o comboio).
    let in3d = shows3d
    let view3d = CPMapButton { [weak self] _ in self?.set3d(!(self?.shows3d ?? false)) }
    view3d.image = Self.badge(in3d ? "map.fill" : "view.3d", orange: true)
    let zoomIn = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: 1) }
    zoomIn.image = Self.badge("plus")
    let zoomOut = CPMapButton { [weak self] _ in self?.mapVC.zoom(by: -1) }
    zoomOut.image = Self.badge("minus")
    let more = CPMapButton { [weak self] _ in self?.showMore() }
    more.image = Self.badge("ellipsis")
    // 03/12 (foto): com 4 botões a coluna subia até o painel do próprio
    // CarPlay e ficava por baixo dele; o zoom foi para o menu "mais".
    // 08/12 (Ricardo): arrastar com o dedo não chega ao app nesta tela;
    // "Mover o mapa" direto no mapa (antes só no menu "…").
    let move = CPMapButton { [weak self] _ in self?.startPanning() }
    move.image = Self.badge("hand.draw")
    // 09/12 (Ricardo): o mapa mexe com os dedos (arrastar e pinça); o "Mover
    // o mapa" com setas fica só no menu "…" para telas que não mandam o toque.
    _ = move
    let alertMap = CPMapButton { [weak self] _ in self?.showAlerts() }
    alertMap.image = Self.badge("exclamationmark.triangle.fill",
                                fill: UIColor(red: 1, green: 193 / 255, blue: 7 / 255, alpha: 1), ink: .black)
    // Alerta por último: fica embaixo, ao lado do velocímetro.
    var buttons = [view3d, more, alertMap]
    if groupOn {
      let groupMap = CPMapButton { [weak self] _ in self?.showGroupRequests() }
      groupMap.image = Self.badge("megaphone.fill")
      buttons = [view3d, more, groupMap, alertMap]
    }
    // 14/12 (Ricardo): o zoom + e − na tela, como no Android Auto (no 3D a
    // câmera é a do 3D e o zoom não vale; fica como antes).
    if !in3d { buttons = [zoomIn, zoomOut, view3d, more] }
    // 09/12 (Ricardo: "não tinha o X para fechar o minimapa"): o toque no
    // minimapa não chega ao app no CarPlay; o ✕ fica na coluna do mapa.
    // O CarPlay aceita no máximo 4: com o minimapa aberto o ✕ entra no lugar
    // do botão 3D (que volta ao fechar o minimapa).
    if mapVC.miniShown {
      let close = CPMapButton { _ in CarBridgeIOS.shared.action("minimap") }
      close.image = Self.badge("xmark")
      if buttons.count >= 4, let i = buttons.firstIndex(where: { $0 === view3d }) { buttons.remove(at: i) }
      buttons.insert(close, at: 0)
    }
    mapTemplate.mapButtons = buttons
    mapVC.relayout3d()
  }

  /// Pedidos ao comboio (09/12), os mesmos do 📢 do Android Auto e do
  /// celular: um toque avisa o grupo.
  private func showGroupRequests() {
    let kinds: [(String, String)] = [
      ("fuel", tx("⛽ I need to refuel", "⛽ Preciso abastecer", "⛽ Necesito cargar combustible")),
      ("restroom", tx("🚻 Restroom stop", "🚻 Parada para banheiro", "🚻 Parada para el baño")),
      ("rest", tx("☕ I need a rest", "☕ Preciso descansar", "☕ Necesito descansar")),
      ("problem", tx("🔧 Vehicle problem", "🔧 Problema no veículo", "🔧 Problema en el vehículo")),
      ("behind", tx("🐢 Wait, I fell behind", "🐢 Esperem, fiquei para trás", "🐢 Esperen, me quedé atrás")),
    ]
    let items: [CPListItem] = kinds.map { (code, label) in
      let it = CPListItem(text: label, detailText: nil)
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("group:\(code)")
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        done()
      }
      return it
    }
    let riders = CPListItem(text: tx("👥 Group riders", "👥 Pilotos do grupo", "👥 Pilotos del grupo"), detailText: nil)
    riders.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      CarBridgeIOS.shared.action("pilots")
      done()
    }
    let list = CPListTemplate(title: tx("Message the convoy", "Avisar o comboio", "Avisar al grupo"),
                              sections: [CPListSection(items: items), CPListSection(items: [riders])])
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// Botão redondo nas cores do UauGo (marinho #0F1B2D com desenho branco,
  /// ou laranja #FF7A1A no destaque), como os botões do mapa do celular.
  static func badge(_ symbol: String, orange: Bool = false,
                    fill: UIColor? = nil, ink: UIColor = .white) -> UIImage? {
    // 15/12: menores na tela pequena (moto), pela escala da tela.
    let u = CarPlayMapViewController.ui
    let side: CGFloat = (44 * u).rounded()
    let navy = UIColor(red: 15 / 255, green: 27 / 255, blue: 45 / 255, alpha: 1)
    let accent = UIColor(red: 1, green: 122 / 255, blue: 26 / 255, alpha: 1)
    let cfg = UIImage.SymbolConfiguration(pointSize: (20 * u).rounded(), weight: .bold)
    let icon = (UIImage(systemName: symbol, withConfiguration: cfg)
      ?? UIImage(systemName: "cube.fill", withConfiguration: cfg))?
      .withTintColor(ink, renderingMode: .alwaysOriginal)
    let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
      let r = CGRect(x: 1, y: 1, width: side - 2, height: side - 2)
      (fill ?? (orange ? accent : navy)).setFill()
      ctx.cgContext.fillEllipse(in: r)
      UIColor.white.withAlphaComponent(0.85).setStroke()
      ctx.cgContext.setLineWidth(2)
      ctx.cgContext.strokeEllipse(in: r)
      if let i = icon {
        i.draw(in: CGRect(x: (side - i.size.width) / 2, y: (side - i.size.height) / 2,
                          width: i.size.width, height: i.size.height))
      }
    }
    return img.withRenderingMode(.alwaysOriginal)
  }

  // MARK: Perguntas do celular (pedágio, velocidade, continuar a rota)

  /// Lista aberta por uma pergunta (some com "closeAsk").
  private var askList: CPListTemplate?

  func closeAsk() {
    if ic?.presentedTemplate is CPAlertTemplate {
      ic?.dismissTemplate(animated: true, completion: cpDone)
    }
    if let l = askList, ic?.templates.contains(where: { $0 === l }) == true {
      ic?.popToRootTemplate(animated: true, completion: cpDone)
    }
    askList = nil
  }

  func showAsk(_ m: [String: Any]) {
    let title = m["title"] as? String ?? ""
    let text = m["text"] as? String ?? ""
    let yes = m["yes"] as? String ?? "resume:yes"
    let no = m["no"] as? String ?? "resume:no"
    let yesL = m["yesLabel"] as? String ?? tx("Yes", "Sim", "Sí")
    let noL = m["noLabel"] as? String ?? tx("No", "Não", "No")
    let full = [title, text].filter { !$0.isEmpty }.joined(separator: "\n")
    let ok = CPAlertAction(title: yesL, style: .default) { [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      CarBridgeIOS.shared.action(yes)
    }
    let cancel = CPAlertAction(title: noL, style: .cancel) { [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      CarBridgeIOS.shared.action(no)
    }
    let a = CPAlertTemplate(titleVariants: [full, text.isEmpty ? title : text], actions: [ok, cancel])
    presentAsk(a)
  }

  /// 15/12: faixa do comboio com resposta (como tocar nela no Android Auto):
  /// "ack:" confirma o pedido do colega, "sosCancel:" cancela o meu SOS.
  func showGroupAction(_ text: String, action: String) {
    let label = action.hasPrefix("sosCancel:") ? tx("Cancel SOS", "Cancelar SOS", "Cancelar SOS")
      : tx("OK 👍", "OK 👍", "OK 👍")
    let ok = CPAlertAction(title: label, style: action.hasPrefix("sosCancel:") ? .destructive : .default) {
      [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      CarBridgeIOS.shared.action(action)
    }
    let close = CPAlertAction(title: tx("Close", "Fechar", "Cerrar"), style: .cancel) {
      [weak self] _ in self?.ic?.dismissTemplate(animated: true, completion: cpDone)
    }
    presentAsk(CPAlertTemplate(titleVariants: [text], actions: [ok, close]))
  }

  /// Mostra a pergunta (fecha a anterior antes: o CarPlay só mostra uma).
  private func presentAsk(_ t: CPTemplate) {
    guard let ic = ic else { return }
    if ic.presentedTemplate != nil {
      ic.dismissTemplate(animated: false) { _, _ in
        ic.presentTemplate(t, animated: true, completion: cpDone)
      }
    } else {
      ic.presentTemplate(t, animated: true, completion: cpDone)
    }
  }

  private func pushAsk(_ l: CPListTemplate, root: Bool) {
    guard let ic = ic else { return }
    if ic.presentedTemplate != nil { ic.dismissTemplate(animated: false, completion: cpDone) }
    askList = l
    if root, ic.templates.count > 1 {
      ic.popToRootTemplate(animated: false) { _, _ in ic.pushTemplate(l, animated: true, completion: cpDone) }
    } else {
      ic.pushTemplate(l, animated: true, completion: cpDone)
    }
  }

  private func pick(_ action: String) {
    askList = nil
    ic?.popToRootTemplate(animated: true, completion: cpDone)
    CarBridgeIOS.shared.action(action)
  }

  private func row(_ text: String, _ detail: String? = nil, _ h: @escaping () -> Void) -> CPListItem {
    let i = CPListItem(text: text, detailText: detail)
    i.handler = { _, done in
      h()
      done()
    }
    return i
  }

  /// Opções achadas pela busca por voz: o toque volta como "foundpick:N".
  func showFound(_ m: [String: Any]) {
    let items = (m["items"] as? [[String: Any]] ?? []).prefix(6)
    if items.isEmpty { return }
    // "foundpick" (busca por voz) ou "arrivepick" (entrada do shopping...).
    let prefix = m["pick"] as? String ?? "foundpick"
    let rows = items.enumerated().map { (i, x) in
      row(x["n"] as? String ?? "", x["s"] as? String) { [weak self] in self?.pick("\(prefix):\(i)") }
    }
    pushAsk(CPListTemplate(title: m["title"] as? String ?? "UauGo", sections: [CPListSection(items: rows)]),
            root: true)
  }

  private static func money(_ c: Int) -> String { String(format: "R$ %d,%02d", c / 100, c % 100) }

  /// Corrigir o valor do pedágio (sem digitar): "tollpick:<centavos>".
  /// Primeiro os reais (1 menores, 2 maiores), depois os centavos (3), igual ao
  /// Android Auto (28/12: antes só ia até R$ 2,00 do valor atual).
  func showTollEdit(title: String, cents: Int, page: Int = 0, reais: Int = 0) {
    var rows: [CPListItem] = []
    func reaisRow(_ v: Int) -> CPListItem {
      row(tx("R$ \(v).__", "R$ \(v),__", "R$ \(v),__")) { [weak self] in
        self?.showTollEdit(title: title, cents: cents, page: 3, reais: v)
      }
    }
    switch page {
    case 0:
      if cents > 0 {
        rows.append(row(tx("✅ Confirm ", "✅ Confirmar ", "✅ Confirmar ") + Self.money(cents)) { [weak self] in
          self?.pick("tollpick:\(cents)")
        })
      }
      rows.append(row(tx("⬇️ Lower value", "⬇️ Valor menor", "⬇️ Valor menor")) { [weak self] in
        self?.showTollEdit(title: title, cents: cents, page: 1)
      })
      rows.append(row(tx("⬆️ Higher value", "⬆️ Valor maior", "⬆️ Valor mayor")) { [weak self] in
        self?.showTollEdit(title: title, cents: cents, page: 2)
      })
      rows.append(row(tx("🆓 Free (exempt)", "🆓 Isento (grátis)", "🆓 Exento (gratis)")) { [weak self] in
        self?.pick("tollpick:0")
      })
    case 1:
      let top = cents / 100
      for v in stride(from: top, through: max(0, top - 9), by: -1) { rows.append(reaisRow(v)) }
    case 2:
      for v in (cents / 100)..<(cents / 100 + 10) { rows.append(reaisRow(v)) }
    default:
      // 0,00 é "Isento", na primeira página.
      for c in (0..<10).map({ reais * 100 + $0 * 10 }) where c > 0 {
        rows.append(row(Self.money(c)) { [weak self] in self?.pick("tollpick:\(c)") })
      }
    }
    let t = page == 0 ? (title.isEmpty ? tx("Toll", "Pedágio", "Peaje") : title)
      : tx("Toll value", "Valor do pedágio", "Valor del peaje")
    pushAsk(CPListTemplate(title: t, sections: [CPListSection(items: rows)]), root: page == 0)
  }

  /// Confirmar/corrigir velocidade ou radar: "speedpick:N" (0 = radar não existe).
  func showSpeedEdit(title: String, current: Int?, radar: Bool, page: Int) {
    var rows: [CPListItem] = []
    if page == 0 {
      if let c = current {
        rows.append(row(tx("✅ Confirm \(c) km/h", "✅ Confirmar \(c) km/h", "✅ Confirmar \(c) km/h")) { [weak self] in
          self?.pick("speedpick:\(c)")
        })
      }
      if radar {
        rows.append(row(tx("🚫 Radar does not exist", "🚫 Radar não existe", "🚫 El radar no existe")) { [weak self] in
          self?.pick("speedpick:0")
        })
      }
      rows.append(row(tx("Correct to 20 – 60 km/h", "Corrigir para 20 a 60 km/h", "Corregir a 20 – 60 km/h")) { [weak self] in
        self?.showSpeedEdit(title: title, current: current, radar: radar, page: 1)
      })
      rows.append(row(tx("Correct to 70 – 120 km/h", "Corrigir para 70 a 120 km/h", "Corregir a 70 – 120 km/h")) { [weak self] in
        self?.showSpeedEdit(title: title, current: current, radar: radar, page: 2)
      })
    } else {
      for v in page == 1 ? [20, 30, 40, 50, 60] : [70, 80, 90, 100, 110, 120] {
        rows.append(row("\(v) km/h") { [weak self] in self?.pick("speedpick:\(v)") })
      }
    }
    let t = page == 0 ? title : tx("Correct speed", "Corrigir velocidade", "Corregir velocidad")
    pushAsk(CPListTemplate(title: t, sections: [CPListSection(items: rows)]), root: page == 0)
  }

  /// Resumo da viagem: uma linha por dado ("Combustível: R$ 37,22") e as
  /// paradas que faltam.
  func showSummary(_ m: [String: Any]) {
    let rows = (m["rows"] as? [[String: Any]] ?? []).map { r -> CPListItem in
      CPListItem(text: "\(r["l"] as? String ?? ""): \(r["v"] as? String ?? "")", detailText: nil)
    }
    var sections = [CPListSection(items: rows)]
    let stops = (m["stops"] as? [[String: Any]] ?? []).map { r -> CPListItem in
      let info = r["s"] as? String ?? ""
      return CPListItem(text: r["n"] as? String ?? "", detailText: info.isEmpty ? nil : info)
    }
    if !stops.isEmpty {
      sections.append(CPListSection(items: stops,
                                    header: tx("Stops", "Paradas", "Paradas"), sectionIndexTitle: nil))
    }
    let title = m["title"] as? String ?? ""
    let list = CPListTemplate(title: title.isEmpty ? tx("Trip summary", "Resumo da viagem", "Resumen del viaje") : title,
                              sections: sections)
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// 08/12: minimapa da expedição ligado no celular.
  private var miniOn = false

  func refreshMini() {
    let b = CarBridgeIOS.shared
    mapVC.setMini(on: miniOn && b.groupOn && b.route.count >= 2 && !b.members.isEmpty,
                  route: b.route, members: b.members, me: mapVC.vehiclePos)
    // 08/12: os colegas no mapa, com o veículo salvo de cada um.
    mapVC.setMembers(b.groupOn ? b.members : [], icons: b.memberIcons)
  }

  private func showMore() {
    let b = CarBridgeIOS.shared
    let exit = CPListItem(text: tx("⛔ End navigation", "⛔ Encerrar navegação", "⛔ Terminar navegación"),
                          detailText: nil)
    exit.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      self?.confirmExit()
      done()
    }
    let north = CPListItem(text: mapVC.isNorthUp
                             ? tx("🧭 Map follows the car", "🧭 Mapa na direção do carro", "🧭 Mapa en la dirección del auto")
                             : tx("🧭 North up", "🧭 Norte para cima", "🧭 Norte arriba"), detailText: nil)
    north.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: true, completion: cpDone)
      self?.toggleNorthUp()
      done()
    }
    // 06/12: resumo da viagem (distância, tempo, combustível, pedágios,
    // custo e paradas), igual ao do celular.
    let sum = CPListItem(text: tx("📋 Trip summary", "📋 Resumo da viagem", "📋 Resumen del viaje"),
                         detailText: nil)
    sum.handler = { _, done in
      b.action("summary")
      done()
    }
    // 29/12 (Ricardo): compartilhar a viagem (o app manda as opções).
    let share = CPListItem(text: tx("📤 Share trip", "📤 Compartilhar viagem", "📤 Compartir viaje"),
                           detailText: nil)
    share.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      b.action("share")
      done()
    }
    // 08/12 (Ricardo): cancelar uma parada (o app mostra a lista das que faltam).
    let cancelStop = CPListItem(text: tx("❌ Cancel a stop", "❌ Cancelar parada", "❌ Cancelar parada"),
                                detailText: nil)
    cancelStop.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      b.action("stops:cancel")
      done()
    }
    let settings = CPListItem(text: tx("⚙️ Settings", "⚙️ Configurações", "⚙️ Configuración"), detailText: nil)
    settings.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      self?.showSettings()
      done()
    }
    // 11/12 (igual ao Android Auto): tamanho do veículo/foto no mapa, P/M/G.
    let size = CPListItem(text: tx("🚗 Vehicle size", "🚗 Tamanho do veículo", "🚗 Tamaño del vehículo"),
                          detailText: ["P", "M", "G"][mapVC.vehicleSize])
    size.handler = { [weak self] _, done in
      self?.showVehicleSize()
      done()
    }
    var items = [sum, share, cancelStop, exit, north, size, settings]
    // 08/12: expedição: minimapa liga/desliga e os pilotos do grupo (no
    // CarPlay o toque no minimapa não chega ao app; os nomes ficam aqui).
    if b.groupOn {
      let mini = CPListItem(text: miniOn
                              ? tx("🗺️ Hide mini map", "🗺️ Esconder o minimapa", "🗺️ Ocultar el minimapa")
                              : tx("🗺️ Show mini map", "🗺️ Mostrar o minimapa", "🗺️ Mostrar el minimapa"),
                            detailText: nil)
      mini.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        b.action("minimap")
        done()
      }
      let riders = CPListItem(text: tx("👥 Group riders", "👥 Pilotos do grupo", "👥 Pilotos del grupo"),
                              detailText: nil)
      riders.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: false, completion: cpDone)
        b.action("pilots")
        done()
      }
      items.insert(contentsOf: [mini, riders], at: 0)
    }
    // 03/12: no CarPlay o toque no velocímetro não chega ao app (a tela é só
    // imagem); a correção do limite da via fica aqui ("roadspeed", o mesmo
    // do toque no velocímetro do Android Auto).
    let road = CPListItem(text: tx("🚦 Fix road speed limit", "🚦 Corrigir velocidade da via",
                                   "🚦 Corregir velocidad de la vía"), detailText: nil)
    road.handler = { [weak self] _, done in
      self?.ic?.popTemplate(animated: false, completion: cpDone)
      b.action("roadspeed")
      done()
    }
    items.insert(road, at: 0)
    if let bn = b.last["banner"] as? String, !bn.isEmpty {
      let fix = CPListItem(text: tx("📸 Fix this warning", "📸 Corrigir este aviso", "📸 Corregir este aviso"),
                           detailText: bn)
      fix.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: false, completion: cpDone)
        b.action("bannertap")
        done()
      }
      items.insert(fix, at: 1)
    }
    if !shows3d {
      let mv = CPListItem(text: tx("✋ Move the map", "✋ Mover o mapa", "✋ Mover el mapa"), detailText: nil)
      mv.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: true) { _, _ in self?.startPanning() }
        done()
      }
      items.append(mv)
    }
    if !shows3d {
      let zin = CPListItem(text: tx("➕ Zoom in", "➕ Aproximar o mapa", "➕ Acercar el mapa"), detailText: nil)
      zin.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        self?.mapVC.zoom(by: 1)
        done()
      }
      let zout = CPListItem(text: tx("➖ Zoom out", "➖ Afastar o mapa", "➖ Alejar el mapa"), detailText: nil)
      zout.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        self?.mapVC.zoom(by: -1)
        done()
      }
      items += [zin, zout]
    }
    if b.groupOn {
      let convoy = CPListItem(text: tx("👥 Solo / convoy view", "👥 Ver solo / comboio", "👥 Ver solo / grupo"),
                              detailText: nil)
      convoy.handler = { [weak self] _, done in
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        b.action("toggleview")
        done()
      }
      items.append(convoy)
    }
    let list = CPListTemplate(title: "UauGo", sections: [CPListSection(items: items)])
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// 11/12: P, M ou G (cada central mostra de um jeito); tocar escolhe.
  private func showVehicleSize() {
    let names = [tx("S (small)", "P (pequeno)", "P (pequeño)"),
                 tx("M (medium)", "M (médio)", "M (mediano)"),
                 tx("L (large)", "G (grande)", "G (grande)")]
    let items = names.enumerated().map { (i, n) -> CPListItem in
      let it = CPListItem(text: (mapVC.vehicleSize == i ? "✓  " : "     ") + n, detailText: nil)
      it.handler = { [weak self] _, done in
        self?.mapVC.setVehicleSize(i)
        self?.ic?.popToRootTemplate(animated: true, completion: cpDone)
        done()
      }
      return it
    }
    let list = CPListTemplate(title: tx("Vehicle size", "Tamanho do veículo", "Tamaño del vehículo"),
                              sections: [CPListSection(items: items)])
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  private func toggleNorthUp() {
    let on = mapVC.toggleNorthUp()
    toast(on ? tx("North up", "Norte para cima", "Norte arriba")
             : tx("Map follows the car", "Mapa na direção do carro", "Mapa en la dirección del auto"))
  }

  /// Encerrar a navegação: pergunta antes (toque sem querer encerrava).
  private func confirmExit() {
    let keep = CPAlertAction(title: tx("Keep going", "Continuar", "Continuar"), style: .cancel) {
      [weak self] _ in self?.ic?.dismissTemplate(animated: true, completion: cpDone)
    }
    let end = CPAlertAction(title: tx("End", "Encerrar", "Terminar"), style: .destructive) {
      [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      // 15/12: a tela do carro limpa na hora; o celular encerra a viagem.
      // No comboio a rota do grupo continua na tela (só a navegação para).
      if CarBridgeIOS.shared.groupOn { self?.endNav() } else { CarBridgeIOS.shared.clearLocal() }
      CarBridgeIOS.shared.action("stop")
    }
    let a = CPAlertTemplate(titleVariants: [tx("End navigation?", "Encerrar a navegação?",
                                               "¿Terminar la navegación?")], actions: [keep, end])
    ic?.presentTemplate(a, animated: true, completion: cpDone)
  }

  /// SOS como no Android Auto: no comboio, confirma e avisa o grupo; sozinho,
  /// abre a lista de emergência (localização ao vivo e telefones).
  private func showSos() {
    if CarBridgeIOS.shared.groupOn {
      let no = CPAlertAction(title: tx("Cancel", "Cancelar", "Cancelar"), style: .cancel) {
        [weak self] _ in self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      }
      let yes = CPAlertAction(title: tx("Send SOS", "Enviar SOS", "Enviar SOS"), style: .destructive) {
        [weak self] _ in
        self?.ic?.dismissTemplate(animated: true, completion: cpDone)
        CarBridgeIOS.shared.action("sos")
      }
      let a = CPAlertTemplate(titleVariants: [tx("Send SOS to the group?", "Enviar SOS ao comboio?",
                                                 "¿Enviar SOS al grupo?")], actions: [no, yes])
      ic?.presentTemplate(a, animated: true, completion: cpDone)
      return
    }
    let live = CPListItem(text: tx("🆘 Send SOS (live location)", "🆘 Enviar SOS (localização ao vivo)",
                                   "🆘 Enviar SOS (ubicación en vivo)"), detailText: nil)
    live.handler = { [weak self] _, done in
      // O app abre a mensagem pronta para o contato (e avisa no carro).
      CarBridgeIOS.shared.action("soslive")
      self?.backToMap()
      done()
    }
    func call(_ num: String, _ label: String) -> CPListItem {
      let it = CPListItem(text: "📞 \(num) · \(label)", detailText: nil)
      it.handler = { _, done in
        if let u = URL(string: "tel:\(num)") { UIApplication.shared.open(u) }
        done()
      }
      return it
    }
    // 08/12 (Ricardo): como o SOS do celular, mensagem pronta para o contato
    // de emergência (abre no celular) e ligar para ele pelo carro.
    var mine: [CPListItem] = [live]
    let b = CarBridgeIOS.shared
    if let ph = b.emergencyPhone, !ph.isEmpty {
      let who = (b.emergencyName ?? "").isEmpty ? tx("emergency contact", "contato de emergência", "contacto de emergencia")
        : b.emergencyName!
      let callIt = CPListItem(text: "📞 \(tx("Call", "Ligar para", "Llamar a")) \(who)", detailText: nil)
      callIt.handler = { _, done in
        let digits = ph.filter { $0.isNumber || $0 == "+" }
        if let u = URL(string: "tel:\(digits)") { UIApplication.shared.open(u) }
        done()
      }
      mine.append(callIt)
    }
    // Do país onde está (servidor); sem nada ainda, o 112 dos celulares.
    let nums = b.emergencyNumbers.isEmpty
      ? [("112", tx("Emergency", "Emergência", "Emergencias"))] : b.emergencyNumbers
    let list = CPListTemplate(title: tx("Emergency", "Emergência", "Emergencia"), sections: [
      CPListSection(items: mine),
      CPListSection(items: nums.map { call($0.0, $0.1) }),
    ])
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  private var resultsList: CPListTemplate?

  /// Tipos de parada (os mesmos do Android Auto, STOP_KINDS).
  private func showSearch() {
    searchingDestination = false
    CarBridgeIOS.shared.action("findvoice:auto")
    let kinds: [(String, String)] = [
      ("fuel", tx("⛽ Gas station", "⛽ Posto", "⛽ Gasolinera")),
      ("food", tx("🍽️ Restaurant", "🍽️ Restaurante", "🍽️ Restaurante")),
      ("cafe", tx("☕ Coffee", "☕ Café", "☕ Café")),
      ("pharmacy", tx("💊 Pharmacy", "💊 Farmácia", "💊 Farmacia")),
      ("tire", tx("🛞 Tire repair", "🛞 Borracharia", "🛞 Gomería")),
      ("lodging", tx("🛏️ Lodging", "🛏️ Hospedagem", "🛏️ Hospedaje")),
    ]
    let items: [CPListItem] = kinds.map { (cat, label) in
      let it = CPListItem(text: label, detailText: nil)
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("hazard:voicecancel")
        CarBridgeIOS.shared.action("findstop:\(cat)")
        self?.showSearching(label)
        done()
      }
      return it
    }
    // Destino novo pelo nome ou por coordenadas (latitude, longitude), 28/11.
    let dest = CPListItem(text: tx("🔎 Search a place or coordinates", "🔎 Buscar destino ou coordenadas",
                                   "🔎 Buscar destino o coordenadas"), detailText: nil)
    dest.handler = { [weak self] _, done in
      CarBridgeIOS.shared.action("hazard:voicecancel")
      self?.showDestinationSearch()
      done()
    }
    // 08/12 (Ricardo): casa, trabalho e locais salvos (como no Android Auto).
    let saved: [CPListItem] = CarBridgeIOS.shared.destinations.prefix(6).map { d in
      // Casa e Trabalho já vêm com 🏠/💼 (09/12); os outros com ⭐.
      let fixo = d.name.hasPrefix("🏠") || d.name.hasPrefix("💼")
      let it = CPListItem(text: fixo ? d.name : "⭐ \(d.name)", detailText: nil)
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("hazard:voicecancel")
        self?.goSaved(d.name, d.lat, d.lng)
        done()
      }
      return it
    }
    // 31/12 (Ricardo): andando o teclado trava; falar está sempre à mão.
    let speak = CPListItem(text: tx("🎤 Speak", "🎤 Falar", "🎤 Hablar"),
                           detailText: tx("A place, gas station, restaurant…", "Um lugar, posto, restaurante…",
                                          "Un lugar, gasolinera, restaurante…"))
    speak.handler = { _, done in
      CarBridgeIOS.shared.action("findvoice")
      done()
    }
    var sections = [CPListSection(items: [speak, dest])]
    if !saved.isEmpty {
      sections.append(CPListSection(items: saved, header: tx("Saved places", "Locais salvos", "Lugares guardados"),
                                    sectionIndexTitle: nil))
    }
    // 09/12 (Ricardo): entrar num comboio pelo CarPlay (ou digitar o código
    // na busca). Um toque entra; o celular confere e pergunta se for trocar.
    let convoys: [CPListItem] = CarBridgeIOS.shared.expeditions.prefix(5).map { e in
      let it = CPListItem(text: "👥 \(e.name)", detailText: tx("Code \(e.code)", "Código \(e.code)", "Código \(e.code)"))
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("hazard:voicecancel")
        CarBridgeIOS.shared.action("joinexp:\(e.code)")
        self?.ic?.popToRootTemplate(animated: true, completion: cpDone)
        done()
      }
      return it
    }
    if !convoys.isEmpty {
      sections.append(CPListSection(items: convoys, header: tx("Join a convoy", "Entrar num comboio", "Unirse a un convoy"),
                                    sectionIndexTitle: nil))
    }
    sections.append(CPListSection(items: items))
    let list = CPListTemplate(title: tx("Search", "Pesquisa", "Búsqueda"), sections: sections)
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// Local salvo: navegando, pergunta se é parada no caminho ou destino novo.
  private func goSaved(_ name: String, _ lat: Double, _ lng: Double) {
    let q = name.replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
    let geo = "geo:\(lat),\(lng)?q=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
    func go() {
      CarBridgeIOS.shared.action("navigate:\(geo)")
      toast(tx("Calculating route…", "Calculando a rota…", "Calculando la ruta…"))
      backToMap()
    }
    guard session != nil else { go(); return }
    let stop = CPAlertAction(title: tx("Stop on the way", "Parada no caminho", "Parada en el camino"), style: .default) {
      [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      CarBridgeIOS.shared.action("stopat:\(lat),\(lng)|\(name)")
      self?.backToMap()
    }
    let newDest = CPAlertAction(title: tx("New destination", "Novo destino", "Nuevo destino"), style: .default) {
      [weak self] _ in
      self?.ic?.dismissTemplate(animated: true, completion: cpDone)
      go()
    }
    let cancel = CPAlertAction(title: tx("Cancel", "Cancelar", "Cancelar"), style: .cancel) {
      [weak self] _ in self?.ic?.dismissTemplate(animated: true, completion: cpDone)
    }
    ic?.presentTemplate(CPAlertTemplate(titleVariants: [name], actions: [stop, newDest, cancel]),
                        animated: true, completion: cpDone)
  }

  /// Busca de destino no teclado do CarPlay: o app (Dart) procura, igual à
  /// busca do Android Auto ("search:" → "place:").
  private var searchingDestination = false

  private func showDestinationSearch() {
    let t = CPSearchTemplate()
    t.delegate = self
    destSearch = t
    ic?.pushTemplate(t, animated: true, completion: cpDone)
    // 07/12: com o carro andando o teclado trava; a busca já abre ouvindo
    // o destino (com os comandos de voz ligados), como a lupa.
    CarBridgeIOS.shared.action("destvoice:auto")
  }

  private weak var destSearch: CPSearchTemplate?

  /// O celular ouviu o destino: procura, se a busca ainda está aberta.
  func voiceDestination(_ text: String) {
    guard let s = destSearch, ic?.topTemplate === s else { return }
    if liveCompletion != nil { finishLive([]) }
    liveQuery = ""
    runDestinationSearch(text)
  }

  // 07/12: os lugares aparecem enquanto digita (antes só o item "Buscar: ...",
  // e o botão azul do teclado não fazia nada).
  private var lastSearchText = ""
  private var liveCompletion: (([CPListItem]) -> Void)?
  private var liveQuery = ""
  private var liveTimer: Timer?

  private func searchItem(_ t: String) -> CPListItem {
    let it = CPListItem(text: tx("Search: \(t)", "Buscar: \(t)", "Buscar: \(t)"),
                        detailText: tx("Place or coordinates (lat, lng)", "Lugar ou coordenadas (lat, lng)",
                                       "Lugar o coordenadas (lat, lng)"))
    it.userInfo = t
    return it
  }

  /// "🎤 Falar" na tela do teclado (31/12): ouve de novo.
  private func speakItem() -> CPListItem {
    let it = CPListItem(text: tx("🎤 Speak the destination", "🎤 Falar o destino", "🎤 Decir el destino"),
                        detailText: nil)
    it.userInfo = "speak"
    return it
  }

  /// Entrega a resposta pendente (só uma por vez: o CarPlay espera cada uma).
  private func finishLive(_ items: [CPListItem]) {
    liveTimer?.invalidate()
    liveTimer = nil
    let c = liveCompletion
    liveCompletion = nil
    c?(items)
  }

  func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                      completionHandler: @escaping ([CPListItem]) -> Void) {
    let t = searchText.trimmingCharacters(in: .whitespaces)
    lastSearchText = t
    if liveCompletion != nil { finishLive(liveQuery.isEmpty ? [] : [searchItem(liveQuery)]) }
    guard t.count >= 3 else { return completionHandler([speakItem()]) }
    liveCompletion = completionHandler
    liveQuery = t
    // Espera parar de digitar; sem resposta em 20 s, fica o "Buscar: ...".
    liveTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
      guard let self = self, self.liveQuery == t else { return }
      CarBridgeIOS.shared.action("livesearch:\(t)")
      self.liveTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
        guard let self = self, self.liveQuery == t else { return }
        self.finishLive([self.searchItem(t)])
      }
    }
  }

  /// Lugares que o app achou para o texto digitado.
  func showLiveResults(_ q: String, _ res: [(id: String, name: String, info: String)]) {
    guard liveCompletion != nil, q == liveQuery else { return }
    var items: [CPListItem] = res.map { r in
      let it = CPListItem(text: r.name, detailText: r.info.isEmpty ? nil : r.info)
      it.userInfo = "place:\(r.id)|\(r.name)"
      return it
    }
    if items.isEmpty { items = [searchItem(q)] }
    finishLive(items)
  }

  func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                      completionHandler: @escaping () -> Void) {
    if let t = item.userInfo as? String {
      if t == "speak" {
        CarBridgeIOS.shared.action("destvoice")
      } else if t.hasPrefix("place:") {
        CarBridgeIOS.shared.action(t)
        toast(tx("Calculating route…", "Calculando a rota…", "Calculando la ruta…"))
        backToMap()
      } else {
        runDestinationSearch(t)
      }
    }
    completionHandler()
  }

  func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
    // Botão azul do teclado: busca o que foi digitado.
    let t = lastSearchText
    guard t.count >= 2 else { return }
    if liveCompletion != nil { finishLive([searchItem(t)]) }
    liveQuery = ""
    runDestinationSearch(t)
  }

  private func runDestinationSearch(_ text: String) {
    CarBridgeIOS.shared.action("hazard:voicecancel")
    searchingDestination = true
    showSearching(tx("Where to?", "Para onde?", "¿Adónde?"))
    CarBridgeIOS.shared.action("search:\(text)")
  }

  private func showSearching(_ title: String) {
    let wait = CPListItem(text: tx("Searching…", "Procurando…", "Buscando…"), detailText: nil)
    let list = CPListTemplate(title: title, sections: [CPListSection(items: [wait])])
    resultsList = list
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// Resultados da busca: tocar inclui como próxima parada.
  func showResults(_ res: [(id: String, name: String, info: String)]) {
    guard let list = resultsList else { return }
    let dest = searchingDestination
    let adding = dest ? (session != nil ? tx("One moment…", "Um momento…", "Un momento…")
                         : tx("Calculating route…", "Calculando a rota…", "Calculando la ruta…"))
      : tx("Adding stop…", "Incluindo a parada…", "Agregando la parada…")
    var items: [CPListItem] = res.map { r in
      let it = CPListItem(text: r.name, detailText: r.info.isEmpty ? nil : r.info)
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action(dest ? "place:\(r.id)|\(r.name)" : "stopat:\(r.id)|\(r.name)")
        self?.toast(adding)
        self?.backToMap()
        done()
      }
      return it
    }
    if items.isEmpty {
      items = [CPListItem(text: dest ? tx("Nothing found", "Nada encontrado", "Nada encontrado") : tx("Nothing found ahead", "Nada encontrado à frente",
                                   "Nada encontrado adelante"), detailText: nil)]
    }
    list.updateSections([CPListSection(items: items)])
  }

  func backToMap() {
    resultsList = nil
    searchingDestination = false
    ic?.popToRootTemplate(animated: true, completion: cpDone)
  }

  /// Lista de alertas (mesmos nomes do app: hazard:police...).
  private func showAlerts() {
    // Como no celular: a lista já abre ouvindo o alerta falado (26/11).
    CarBridgeIOS.shared.action("hazard:voice:auto")
    let types: [(String, String)] = [
      ("police", tx("Police", "Polícia", "Policía")),
      ("radar", tx("Mobile speed camera", "Radar móvel", "Radar móvil")),
      ("oil", tx("Oil / sand", "Óleo / areia", "Aceite / arena")),
      ("animal", tx("Animal on road", "Animal na pista", "Animal en la vía")),
      ("kite", tx("Kites", "Pipas / cerol", "Cometas")),
      ("pothole", tx("Pothole", "Buraco", "Bache")),
      ("danger", tx("Road hazard", "Risco na pista", "Peligro en la vía")),
      ("roadworks", tx("Roadworks", "Obras na pista", "Obras en la vía")),
      ("accident", tx("Accident", "Acidente", "Accidente")),
      ("risk", tx("Risk area", "Área de risco", "Zona de riesgo")),
    ]
    let items: [CPListItem] = types.map { (name, label) in
      let it = CPListItem(text: label, detailText: nil)
      it.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("hazard:voicecancel")
        CarBridgeIOS.shared.action("hazard:\(name)")
        self?.ic?.popTemplate(animated: true, completion: cpDone)
        done()
      }
      return it
    }
    // 09/12 (Ricardo): faltava cancelar o alerta pelo CarPlay.
    var sections = [CPListSection(items: items)]
    if CarBridgeIOS.shared.hazards.contains(where: { $0.mine }) {
      let rm = CPListItem(text: tx("❌ Remove my alert", "❌ Remover meu alerta", "❌ Quitar mi alerta"),
                          detailText: nil)
      rm.handler = { [weak self] _, done in
        CarBridgeIOS.shared.action("hazard:voicecancel")
        self?.showRemoveAlerts()
        done()
      }
      sections.insert(CPListSection(items: [rm]), at: 0)
    }
    let list = CPListTemplate(title: tx("Alert", "Alerta", "Alerta"), sections: sections)
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// Meus alertas por perto (o mais perto primeiro): um toque remove.
  private func showRemoveAlerts() {
    let b = CarBridgeIOS.shared
    let la = (b.last["lat"] as? NSNumber)?.doubleValue ?? 0
    let lo = (b.last["lng"] as? NSNumber)?.doubleValue ?? 0
    let k = cos(la * .pi / 180)
    func meters(_ h: (id: String, lat: Double, lng: Double, emoji: String, label: String, mine: Bool)) -> Double {
      let x = (h.lng - lo) * 111_320 * k, y = (h.lat - la) * 110_540
      return (x * x + y * y).squareRoot()
    }
    let mine = b.hazards.filter { $0.mine }.sorted { meters($0) < meters($1) }.prefix(6)
    let items: [CPListItem] = mine.map { h in
      let m = meters(h)
      let it = CPListItem(text: "\(h.emoji) \(h.label)",
                          detailText: m < 1000 ? "\(Int(m)) m" : String(format: "%.1f km", m / 1000))
      it.handler = { [weak self] _, done in
        b.action("unhazard:\(h.id)")
        self?.backToMap()
        done()
      }
      return it
    }
    let list = CPListTemplate(title: tx("Remove my alert", "Remover meu alerta", "Quitar mi alerta"),
                              sections: [CPListSection(items: items)])
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// 09/12 (Ricardo: faltava o botão de configurações no CarPlay): as mesmas
  /// seções do ⚙ do Android Auto (o app manda em "cfg"; o toque volta como
  /// "cfg:<chave>:1|0").
  private func showSettings() {
    let cfg = CarBridgeIOS.shared.last["cfg"] as? [[String: Any]] ?? []
    var items: [CPListItem] = []
    for sec in cfg {
      let title = sec["t"] as? String ?? ""
      let it = CPListItem(text: title, detailText: nil)
      it.accessoryType = .disclosureIndicator
      it.handler = { [weak self] _, done in
        self?.showSettingsSection(title)
        done()
      }
      items.append(it)
    }
    let list = CPListTemplate(title: tx("Settings", "Configurações", "Configuración"),
                              sections: [CPListSection(items: items)])
    if items.isEmpty {
      list.emptyViewTitleVariants = [tx("Open UauGo on the phone", "Abra o UauGo no celular", "Abre UauGo en el celular")]
    }
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  private func settingsItems(_ title: String) -> [(key: String, title: String, on: Bool, sub: String)] {
    let cfg = CarBridgeIOS.shared.last["cfg"] as? [[String: Any]] ?? []
    guard let sec = cfg.first(where: { ($0["t"] as? String) == title }) else { return [] }
    return (sec["i"] as? [[String: Any]] ?? []).compactMap { i in
      guard let k = i["k"] as? String else { return nil }
      return (k, i["t"] as? String ?? "", (i["v"] as? Bool) ?? false, i["s"] as? String ?? "")
    }
  }

  private func showSettingsSection(_ title: String) {
    var state = settingsItems(title)
    let list = CPListTemplate(title: title, sections: [])
    func build() -> [CPListSection] {
      let rows: [CPListItem] = state.enumerated().map { (n, e) in
        let choice = e.key.contains("=")
        let mark = choice ? (e.on ? "✓ " : "    ") : (e.on ? "✅ " : "⬜ ")
        let it = CPListItem(text: mark + e.title, detailText: e.sub.isEmpty ? nil : e.sub)
        it.handler = { _, done in
          if choice {
            // Escolha entre várias (mesmo prefixo "x="): marca só esta.
            let pre = String(e.key.prefix(upTo: e.key.firstIndex(of: "=")!))
            for j in state.indices where state[j].key.hasPrefix(pre + "=") { state[j].on = (j == n) }
            CarBridgeIOS.shared.action("cfg:\(e.key):1")
          } else {
            state[n].on.toggle()
            CarBridgeIOS.shared.action("cfg:\(e.key):\(state[n].on ? 1 : 0)")
          }
          list.updateSections(build())
          done()
        }
        return it
      }
      return [CPListSection(items: rows)]
    }
    list.updateSections(build())
    ic?.pushTemplate(list, animated: true, completion: cpDone)
  }

  /// Aviso do celular (chuva à frente, trânsito, metade do caminho...): faixa
  /// laranja no próprio mapa por 10 s. 03/12: o aviso do CarPlay
  /// (CPNavigationAlert) não aparecia quando já havia outro na tela.
  func toast(_ text: String) {
    mapVC.showToast(text)
  }

  func applyRoute(_ pts: [CLLocationCoordinate2D]) {
    mapVC.setRoute(pts)
    // 19/12 (Ricardo): terminada a rota no 3D, a página do 3D ficava na tela
    // (só o fim da sessão reavaliava o 3D, ainda com a rota velha), o botão
    // 2D virava "o 3D abre ao navegar" e nova rota não aparecia. Toda troca
    // de rota reavalia o 3D e os botões.
    update3d()
  }

  /// O app respondeu: some o "Iniciando o UauGo…".
  func appAlive() { mapVC.setHint(nil) }

  /// Estado vindo do celular (no máximo 1 vez por segundo).
  func apply(_ m: [String: Any]) {
    let lat = (m["lat"] as? NSNumber)?.doubleValue ?? 0
    let lng = (m["lng"] as? NSNumber)?.doubleValue ?? 0
    let bearing = (m["bearing"] as? NSNumber)?.doubleValue ?? 0
    let speedKmh = (m["speedKmh"] as? NSNumber)?.intValue ?? 0
    let toTurn = (m["meters"] as? NSNumber)?.doubleValue ?? 0
    let turn = m["maneuver"] as? String ?? ""
    mapVC.setDrive(speedKmh: speedKmh,
                   nearTurn: !(m["text"] as? String ?? "").isEmpty && toTurn < 400 && !turn.isEmpty && turn != "straight")
    // Posição do app parada com o carro andando: quem move o veículo e mostra
    // a velocidade é o GPS do CarPlay (não volta para o ponto velho).
    if !CarBridgeIOS.shared.nativeDrives {
      mapVC.setVehicle(CLLocationCoordinate2D(latitude: lat, longitude: lng), bearing: bearing)
      mapVC.setSpeed((m["speedKmh"] as? NSNumber)?.intValue ?? 0,
                     limit: (m["limitKmh"] as? NSNumber)?.intValue ?? 0)
    }
    mapVC.setBanner(m["banner"] as? String, alert: m["alert"] as? String)
    // Mesmas regras do celular: velocímetro vermelho acima do limite e faixa
    // do radar piscando acima do limite dele (calculado no app).
    mapVC.setOver(speed: m["speedOver"] as? Bool ?? false, radar: m["radarOver"] as? Bool ?? false)
    mapVC.setAppDark(m["dark"] as? Bool ?? false)
    mapVC.setHint(nil)
    miniOn = m["mini"] as? Bool ?? false
    refreshMini()

    guard let text = m["text"] as? String, !text.isEmpty else {
      endNav()
      return
    }
    let meters = (m["meters"] as? NSNumber)?.doubleValue ?? 0
    let remaining = (m["remainingM"] as? NSNumber)?.doubleValue ?? 0
    let etaMs = (m["eta"] as? NSNumber)?.doubleValue ?? 0
    let left = etaMs > 0 ? max(0, etaMs / 1000 - Date().timeIntervalSince1970) : 0
    let kind = m["maneuver"] as? String ?? ""

    if session == nil {
      let here = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng)))
      let end = CarBridgeIOS.shared.route.last ?? CLLocationCoordinate2D(latitude: lat, longitude: lng)
      let dest = MKMapItem(placemark: MKPlacemark(coordinate: end))
      let choice = CPRouteChoice(summaryVariants: ["UauGo"], additionalInformationVariants: [],
                                 selectionSummaryVariants: [])
      let t = CPTrip(origin: here, destination: dest, routeChoices: [choice])
      trip = t
      session = mapTemplate.startNavigationSession(for: t)
      maneuverKey = ""
      update3d()
    }
    guard let s = session, let t = trip else { return }

    let est = CPTravelEstimates(distanceRemaining: Self.dist(meters),
                                timeRemaining: 0)
    if text + kind != maneuverKey {
      maneuverKey = text + kind
      let mv = CPManeuver()
      // 15/12 (Ricardo: "às vezes o banner de próximo passo sobrepõe tudo"):
      // frase longa (sem nome de via reconhecido) virava um cartão de várias
      // linhas por cima do mapa. Agora vai a frase curta e versões ainda mais
      // curtas; o CarPlay mostra a primeira que cabe. Na tela pequena, nunca
      // mais de ~24 letras.
      mv.instructionVariants = Self.instructionVariants(text, compact: CarPlayMapViewController.compact)
      mv.symbolImage = Self.symbol(kind)
      mv.initialTravelEstimates = est
      maneuver = mv
      s.upcomingManeuvers = [mv]
    } else if let mv = maneuver {
      s.updateEstimates(est, for: mv)
    }
    mapVC.setNextStop(m["nextStop"] as? String)
    mapTemplate.updateEstimates(
      CPTravelEstimates(distanceRemaining: Self.dist(remaining),
                        timeRemaining: left),
      for: t)
  }

  func endNav() {
    let had = session != nil
    session?.finishTrip()
    session = nil
    _ = had
    update3d()
    trip = nil
    maneuver = nil
    maneuverKey = ""
    // 09/12 (foto do Ricardo): encerrada a navegação, a faixa amarela do
    // alerta ficava na tela (o app para de mandar atualizações e ninguém a
    // apagava). Some junto, com o pisca do radar.
    mapVC.setBanner(nil, alert: nil)
    mapVC.setOver(speed: false, radar: false)
    mapVC.setNextStop(nil)
  }

  /// Só o nome da via ("Curva acentuada à esquerda para permanecer na Avenida
  /// Leão Treze" -> "Av. Leão Treze"): a seta já mostra a manobra e o cartão
  /// do CarPlay fica com 1 linha. Sem via no texto (chegada, saída), fica igual.
  static func instructionVariants(_ t: String, compact: Bool) -> [String] {
    let full = shortInstruction(t)
    var out: [String] = []
    for n in (compact ? [24, 16] : [40, 24, 16]) {
      let v = capWords(full, n)
      if !out.contains(v) { out.append(v) }
    }
    return out
  }

  /// Corta na última palavra inteira que cabe em n letras (sem reticências).
  static func capWords(_ t: String, _ n: Int) -> String {
    if t.count <= n { return t }
    var acc = ""
    for w in t.split(separator: " ") {
      let next = acc.isEmpty ? String(w) : acc + " " + String(w)
      if next.count > n { break }
      acc = next
    }
    return acc.isEmpty ? String(t.prefix(n)) : acc
  }

  static func shortInstruction(_ t: String) -> String {
    var base = t
    if let r = base.range(of: " em direção", options: .caseInsensitive) {
      base = String(base[..<r.lowerBound])
    }
    let kinds = "Avenida|Av\\.|Rua|R\\.|Rodovia|Rod\\.|Estrada|Estr\\.|Alameda|Travessa|Praça|Viaduto|Marginal|Ponte|Túnel|Largo|Anel Viário|Contorno|Acesso|Via"
    var road: String?
    if let r = base.range(of: "\\b(\(kinds))\\s.+$", options: .regularExpression) {
      road = String(base[r])
    } else if let r = base.range(of: "\\b[A-Z]{2}-\\d{2,3}.*$", options: .regularExpression) {
      road = String(base[r])
    }
    guard var out = road else { return t }
    for (a, b) in [("Avenida ", "Av. "), ("Rodovia ", "Rod. "), ("Estrada ", "Estr. "), ("Alameda ", "Al. "),
                   ("Travessa ", "Tv. "), ("Doutor ", "Dr. "), ("Professor ", "Prof. "),
                   ("Presidente ", "Pres. "), ("Engenheiro ", "Eng. "), ("Governador ", "Gov. ")] {
      out = out.replacingOccurrences(of: a, with: b)
    }
    return out.trimmingCharacters(in: .whitespaces)
  }

  /// Distância na placa com a grandeza certa: metros até 1 km (de 10 em 10,
  /// de 50 em 50 acima de 100 m), depois km (com uma casa até 10 km).
  static func dist(_ m: Double) -> Measurement<UnitLength> {
    let v = max(0, m.isFinite ? m : 0)
    if v >= 950 {
      let km = v >= 10000 ? (v / 1000).rounded() : (v / 100).rounded() / 10
      return Measurement(value: km, unit: UnitLength.kilometers)
    }
    let r = v >= 100 ? (v / 50).rounded() * 50 : (v / 10).rounded() * 10
    return Measurement(value: r, unit: UnitLength.meters)
  }

  /// Seta da manobra (tipos do Google Directions, como no Android Auto).
  static func symbol(_ m: String) -> UIImage? {
    let name: String
    if m.hasPrefix("uturn") {
      name = m.contains("right") ? "arrow.uturn.right" : "arrow.uturn.left"
    } else if m.hasPrefix("roundabout") {
      name = "arrow.triangle.turn.up.right.circle"
    } else if m == "turn-slight-left" || m == "ramp-left" || m == "keep-left" || m == "fork-left" {
      name = "arrow.up.left"
    } else if m == "turn-slight-right" || m == "ramp-right" || m == "keep-right" || m == "fork-right" {
      name = "arrow.up.right"
    } else if m.contains("left") {
      name = "arrow.turn.up.left"
    } else if m.contains("right") {
      name = "arrow.turn.up.right"
    } else {
      name = "arrow.up"
    }
    let cfg = UIImage.SymbolConfiguration(pointSize: 40, weight: .bold)
    return UIImage(systemName: name, withConfiguration: cfg)
  }
}

// MARK: - Mapa da tela do CarPlay

// MARK: - Painel dividido do CarPlay (Dashboard, 12/12)

/// 12/12 (Ricardo: "no CarPlay poder ficar com tela dividida"): o UauGo no
/// painel do CarPlay (mapa ao lado da música e das sugestões). Mostra o
/// mesmo mapa do carro (rota, veículo, velocidade e avisos) num quadro menor;
/// sem navegar, dois atalhos para os primeiros locais salvos (casa, trabalho...).
/// Durante a navegação o próprio CarPlay mostra a manobra no painel.
final class CarDashboardSceneDelegate: UIResponder, CPTemplateApplicationDashboardSceneDelegate,
  CLLocationManagerDelegate
{
  let mapVC = CarPlayMapViewController()
  private var controller: CPDashboardController?
  private let gps = CLLocationManager()
  private var gpsBearing: Double = 0

  func templateApplicationDashboardScene(
    _ scene: CPTemplateApplicationDashboardScene,
    didConnect dashboardController: CPDashboardController,
    to window: UIWindow
  ) {
    // Celular travado: o CarPlay abre o app sozinho; garante o Flutter rodando.
    _ = (UIApplication.shared.delegate as? AppDelegate)?.flutterEngine
    controller = dashboardController
    window.rootViewController = mapVC
    let b = CarBridgeIOS.shared
    b.dashboard = self
    b.dashFg = true
    b.setConnected(true)
    mapVC.loadViewIfNeeded()
    mapVC.setRoute(b.route)
    mapVC.setVehicleImage(b.vehicleImage)
    if !b.last.isEmpty { apply(b.last) }
    refreshButtons()
    gps.delegate = self
    gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    gps.activityType = .automotiveNavigation
    gps.allowsBackgroundLocationUpdates = true
    gps.pausesLocationUpdatesAutomatically = false
    gps.startUpdatingLocation()
  }

  func templateApplicationDashboardScene(
    _ scene: CPTemplateApplicationDashboardScene,
    didDisconnect dashboardController: CPDashboardController,
    from window: UIWindow
  ) {
    gps.stopUpdatingLocation()
    controller = nil
    let b = CarBridgeIOS.shared
    b.dashboard = nil
    b.dashFg = false
    b.setConnected(b.carPlay != nil)
  }

  func sceneWillEnterForeground(_ scene: UIScene) { CarBridgeIOS.shared.dashFg = true }
  func sceneDidBecomeActive(_ scene: UIScene) { CarBridgeIOS.shared.dashFg = true }
  func sceneDidEnterBackground(_ scene: UIScene) { CarBridgeIOS.shared.dashFg = false }

  /// Mesmos dados que o mapa do CarPlay recebe do app.
  func apply(_ m: [String: Any]) {
    let lat = (m["lat"] as? NSNumber)?.doubleValue ?? 0
    let lng = (m["lng"] as? NSNumber)?.doubleValue ?? 0
    let bearing = (m["bearing"] as? NSNumber)?.doubleValue ?? 0
    let speedKmh = (m["speedKmh"] as? NSNumber)?.intValue ?? 0
    let toTurn = (m["meters"] as? NSNumber)?.doubleValue ?? 0
    let turn = m["maneuver"] as? String ?? ""
    mapVC.setDrive(speedKmh: speedKmh,
                   nearTurn: !(m["text"] as? String ?? "").isEmpty && toTurn < 400 && !turn.isEmpty && turn != "straight")
    if !CarBridgeIOS.shared.nativeDrives {
      mapVC.setVehicle(CLLocationCoordinate2D(latitude: lat, longitude: lng), bearing: bearing)
      mapVC.setSpeed(speedKmh, limit: (m["limitKmh"] as? NSNumber)?.intValue ?? 0)
    }
    mapVC.setBanner(m["banner"] as? String, alert: m["alert"] as? String)
    mapVC.setOver(speed: m["speedOver"] as? Bool ?? false, radar: m["radarOver"] as? Bool ?? false)
    mapVC.setAppDark(m["dark"] as? Bool ?? false)
    mapVC.setHint(nil)
  }

  func vehicleChanged() { mapVC.setVehicleImage(CarBridgeIOS.shared.vehicleImage) }

  /// Sem o app mandar posição (iPhone bloqueado, app parado), o GPS do
  /// carro move o veículo do painel. Com a tela cheia do UauGo aberta, quem
  /// manda o GPS ao app é ela.
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
    let b = CarBridgeIOS.shared
    if b.carPlay == nil { b.sendGps(l) }
    let silent = Date().timeIntervalSince(b.lastUpdateAt) > 3
    let frozen = l.speed > 3 && Date().timeIntervalSince(b.lastMoveAt) > 5
    guard silent || frozen else { return }
    if silent { mapVC.setBanner(nil, alert: nil) }
    let kmh = max(0, Int((l.speed * 3.6).rounded()))
    if l.course >= 0 && l.speed > 1.5 { gpsBearing = l.course }
    mapVC.setDrive(speedKmh: kmh, nearTurn: false)
    mapVC.setVehicle(l.coordinate, bearing: gpsBearing)
    mapVC.setSpeed(kmh, limit: 0)
    mapVC.setHint(nil)
  }

  /// Atalhos do painel: os dois primeiros locais salvos (casa, trabalho...).
  func refreshButtons() {
    guard let controller = controller else { return }
    let lang = CarBridgeIOS.shared.last["lang"] as? String
    let sub = lang == "en" ? "Go with UauGo" : lang == "es" ? "Ir con UauGo" : "Ir com o UauGo"
    controller.shortcutButtons = CarBridgeIOS.shared.destinations.prefix(2).map { d in
      let low = d.name.lowercased()
      let symbol = low.contains("casa") || low.contains("home") ? "house.fill"
        : low.contains("trabalho") || low.contains("work") || low.contains("trabajo") ? "briefcase.fill"
        : "mappin.circle.fill"
      let img = UIImage(systemName: symbol) ?? UIImage()
      return CPDashboardButton(titleVariants: [d.name], subtitleVariants: [sub], image: img) { _ in
        let q = d.name.replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
        let geo = "geo:\(d.lat),\(d.lng)?q=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        CarBridgeIOS.shared.action("navigate:\(geo)")
      }
    }
  }
}

/// 15/12 (Ricardo): câmera e margens do mapa do carro decididas no servidor
/// (mapa/config.json, "carro" + "carro_ios"). Guardado no aparelho: o CarPlay
/// aberto sem o app já usa o último valor. Sem valor, o padrão de sempre;
/// cada número passa por limites (erro no servidor não estraga o mapa).
enum CarLayout {
  static var tilt: CGFloat = 55
  static var zoomCity: Float = 15.0
  static var zoom50: Float = 14.2
  static var zoom90: Float = 13.4
  static var zoomTurn: Float = 1.0
  /// Altura do veículo na área livre: 0,5 = meio, 0,9 = quase embaixo.
  static var vehicleY: CGFloat = 0.675
  static var margins = UIEdgeInsets.zero

  private static func n(_ o: [String: Any], _ k: String, _ def: Double, _ lo: Double, _ hi: Double) -> Double {
    guard let v = (o[k] as? NSNumber)?.doubleValue, v.isFinite else { return def }
    return min(hi, max(lo, v))
  }

  static func apply(_ json: String?) {
    let o = (json?.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    tilt = CGFloat(n(o, "inclinacao", 55, 0, 70))
    zoomCity = Float(n(o, "zoomCidade", 15.0, 10, 19))
    zoom50 = Float(n(o, "zoom50", 14.2, 10, 19))
    zoom90 = Float(n(o, "zoom90", 13.4, 10, 19))
    zoomTurn = Float(n(o, "zoomConversao", 1.0, 0, 3))
    vehicleY = CGFloat(n(o, "alturaVeiculo", 0.675, 0.5, 0.92))
    margins = UIEdgeInsets(top: CGFloat(n(o, "margemCima", 0, 0, 200)),
                           left: CGFloat(n(o, "margemEsquerda", 0, 0, 250)),
                           bottom: CGFloat(n(o, "margemBaixo", 0, 0, 200)),
                           right: CGFloat(n(o, "margemDireita", 0, 0, 250)))
  }

  static func load() { apply(UserDefaults.standard.string(forKey: "carLayout")) }

  static func save(_ json: String) {
    UserDefaults.standard.set(json, forKey: "carLayout")
    apply(json)
  }
}

final class CarPlayMapViewController: UIViewController, MLNMapViewDelegate {
  /// 07/12: mapa próprio (MapLibre, o mesmo da VPS que o celular usa). O do
  /// Google parava de desenhar com o iPhone bloqueado e o 2D ficava travado.
  private var map: MLNMapView!
  private var route: [CLLocationCoordinate2D] = []
  private var styleNight: Bool?
  /// 07/12: a rota some atrás do veículo (como no celular). Trecho da rota
  /// onde ele está e o ponto exato dele sobre a linha.
  private var routeIdx = 0
  private var routeCut: CLLocationCoordinate2D?
  /// Zoom do motorista (+/−), somado ao automático pela velocidade.
  private var zoomOffset: Float = 0
  private var speedKmh = 0
  private var nearTurn = false
  /// O motorista arrastou o mapa: a câmera fica parada até recentralizar.
  private var panning = false
  private var recenterWork: DispatchWorkItem?
  private var vehicleImg: UIImage?
  private var arrowIcon: UIImage?
  /// Cena 3D (a mesma página do celular e do Android Auto), só enquanto aparece.
  private var web: WKWebView?
  private var webReady = false
  /// Toque no minimapa do 3D: volta ao mapa.
  var onMap: (() -> Void)?
  /// Norte para cima (escolha do motorista, guardada como no Android Auto).
  private var northUp = UserDefaults.standard.bool(forKey: "carNorthUp")
  var isNorthUp: Bool { northUp }
  private var lastPos: CLLocationCoordinate2D?
  private var lastBearing: Double = 0
  private let speedBox = UIView()
  private let speedLabel = UILabel()
  private let limitLabel = UILabel()
  private let bannerLabel = PaddedLabel()
  /// 12/12 (Ricardo: a placa tampava a estrada à frente): coluna estreita
  /// no alto à direita, colada aos botões (~28% da largura).
  private var bannerWidth: NSLayoutConstraint!
  private var lastBannerMaxW: CGFloat = 0
  /// 15/12 (foto na moto: "está tudo muito aglomerado, não dá pra ver nem a
  /// rota"): tamanho dos nossos elementos pela tela do carro. 1 numa tela de
  /// carro comum (800×480 pt ou maior); menor nas telas pequenas (moto),
  /// até 0,6. Os cartões e a barra de cima são do próprio CarPlay e não
  /// mudam de tamanho.
  static private(set) var ui: CGFloat = 1
  static func uiFor(_ size: CGSize) -> CGFloat {
    guard size.width > 0, size.height > 0 else { return 1 }
    return max(0.6, min(1, min(size.width / 800, size.height / 480)))
  }
  /// Tela pequena: a barra de cima fica só com os ícones.
  static var compact: Bool { ui < 0.85 }
  /// Avisado quando a escala muda (refaz os botões do CarPlay).
  var onScale: (() -> Void)?
  private var appliedUi: CGFloat = 1
  private let glass = CAShapeLayer()
  private var hexW: NSLayoutConstraint!
  private var hexH: NSLayoutConstraint!
  private var hexRight: NSLayoutConstraint!
  private var speedW: NSLayoutConstraint!
  private var limitW: NSLayoutConstraint!
  private var limitH: NSLayoutConstraint!
  private var limitX: NSLayoutConstraint!
  private var limitY: NSLayoutConstraint!
  private var bannerRight: NSLayoutConstraint!
  private var miniW: NSLayoutConstraint!
  private var miniH: NSLayoutConstraint!
  /// No 3D o minimapa redondo fica no alto à direita: o aviso desce abaixo dele.
  private var bannerTop: NSLayoutConstraint!
  private let hintLabel = PaddedLabel()
  private let toastLabel = PaddedLabel()
  private var toastTimer: Timer?
  /// 06/12 (vídeo: o carro dava pulinhos): seguindo o veículo, ele é
  /// desenhado parado no ponto da tela que a câmera segue (como no celular),
  /// em vez do marcador do mapa animado junto com a câmera. Arrastando o
  /// mapa, volta o marcador.
  private let meView = UIImageView()
  /// 08/12: minimapa da expedição (embaixo à esquerda).
  private let miniView = CarMiniMapView()
  /// O minimapa está na tela (o CarPlay mostra o ✕ para fechar, 09/12).
  var miniShown: Bool { isViewLoaded && !miniView.isHidden }
  /// Última posição do veículo (para o minimapa).
  var vehiclePos: CLLocationCoordinate2D? { lastPos }

  func setMini(on: Bool, route: [CLLocationCoordinate2D],
               members: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)],
               me: CLLocationCoordinate2D?) {
    guard isViewLoaded else { return }
    if miniView.isHidden == on {
      miniView.isHidden = !on
      // 08/12 (foto): o minimapa cobria a rota e o veículo; o mapa abre
      // espaço para ele à esquerda.
      view.layoutIfNeeded()
      applyPadding()
      // 09/12: o botão ✕ do minimapa aparece/some na coluna do mapa.
      CarBridgeIOS.shared.carPlay?.refreshButtons()
    }
    guard on else { return }
    miniView.update(route: route, members: members, me: me)
  }

  /// Câmera/margens novas do servidor: recua a área livre e refaz a câmera.
  func layoutChanged() {
    guard isViewLoaded else { return }
    additionalSafeAreaInsets = CarLayout.margins
    view.setNeedsLayout()
    applyPadding()
    move(animated: false)
  }

  override func viewDidLoad() {
    CarLayout.load()
    additionalSafeAreaInsets = CarLayout.margins
    super.viewDidLoad()
    map = MLNMapView(frame: view.bounds)
    // 15/12: inclinação até 70° pelo servidor (o padrão do mapa trava em 60°).
    if let m = map, m.responds(to: Selector(("setMaximumPitch:"))) { m.setValue(70.0, forKey: "maximumPitch") }
    // 08/12 (iPhone esquentando com o CarPlay): 30 quadros por segundo bastam na tela do carro.
    map.preferredFramesPerSecond = .lowPower
    map.delegate = self
    // 06/12 (vídeo no carro): o arrasto não chegava ao app. O mapa não
    // recebe toque (o CarPlay entrega o arrasto pelo mapTemplate).
    map.isUserInteractionEnabled = false
    // 06/12 (foto): a área do cartão de manobra não entra no recuo (o
    // veículo ia parar atrás do velocímetro).
    map.automaticallyAdjustsContentInset = false
    map.compassView.isHidden = true
    map.logoView.isHidden = true
    // 08/12 (Ricardo: o "i" não abria nada): no CarPlay o toque não chega ao
    // mapa; o "i" dos créditos do mapa só confundia. Os créditos do
    // OpenStreetMap ficam no app (Sobre).
    map.attributionButton.isHidden = true
    map.setCenter(CLLocationCoordinate2D(latitude: -15.78, longitude: -47.93), zoomLevel: 3, animated: false)
    map.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(map)
    NSLayoutConstraint.activate([
      map.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      map.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      map.topAnchor.constraint(equalTo: view.topAnchor),
      map.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])

    let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)
    arrowIcon = UIImage(systemName: "location.north.fill", withConfiguration: cfg)?
      .withTintColor(UIColor(red: 1, green: 0.48, blue: 0.1, alpha: 1), renderingMode: .alwaysOriginal)
    meView.contentMode = .scaleAspectFit
    meView.isUserInteractionEnabled = false
    meView.isHidden = true
    view.addSubview(meView)

    // Velocímetro e limite no canto de baixo à esquerda.
    // Velocímetro do celular (o oficial, igual ao do 3D, 03/12): vidro escuro
    // em hexágono com contorno claro, número grande e "KM/H" embaixo; a
    // placa do limite no canto de cima, à direita.
    speedBox.translatesAutoresizingMaskIntoConstraints = false
    speedBox.backgroundColor = .clear
    // 03/12 (foto na moto): 96 cobria o veículo na tela pequena; 64.
    glass.path = Self.hexPath(Self.hexSide)
    // Marinho da marca quase opaco (o vidro transparente ficava cinza sobre o
    // mapa claro).
    glass.fillColor = UIColor(red: 15 / 255, green: 27 / 255, blue: 45 / 255, alpha: 0.9).cgColor
    glass.strokeColor = UIColor(red: 244 / 255, green: 251 / 255, blue: 1, alpha: 0.85).cgColor
    glass.lineWidth = 2
    speedBox.layer.addSublayer(glass)
    view.addSubview(speedBox)
    speedLabel.translatesAutoresizingMaskIntoConstraints = false
    speedLabel.textAlignment = .center
    speedLabel.numberOfLines = 2
    speedLabel.adjustsFontSizeToFitWidth = true
    speedLabel.minimumScaleFactor = 0.6
    speedLabel.layer.shadowColor = UIColor.black.cgColor
    speedLabel.layer.shadowOpacity = 0.55
    speedLabel.layer.shadowRadius = 3
    speedLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
    speedBox.addSubview(speedLabel)
    limitLabel.translatesAutoresizingMaskIntoConstraints = false
    limitLabel.textColor = UIColor(white: 0.07, alpha: 1)
    limitLabel.backgroundColor = .white
    limitLabel.font = .systemFont(ofSize: 16, weight: .heavy)
    limitLabel.adjustsFontSizeToFitWidth = true
    limitLabel.minimumScaleFactor = 0.6
    limitLabel.textAlignment = .center
    limitLabel.layer.cornerRadius = 20
    limitLabel.layer.borderWidth = 5
    limitLabel.layer.borderColor = UIColor(red: 216 / 255, green: 38 / 255, blue: 43 / 255, alpha: 1).cgColor
    limitLabel.clipsToBounds = true
    limitLabel.isHidden = true
    view.addSubview(limitLabel)
    paintSpeed()

    for l in [bannerLabel, hintLabel, toastLabel] {
      l.translatesAutoresizingMaskIntoConstraints = false
      l.font = .systemFont(ofSize: 16, weight: .bold)
      l.numberOfLines = 2
      l.layer.cornerRadius = 10
      l.clipsToBounds = true
      l.isHidden = true
      view.addSubview(l)
    }
    // Faixa amarela do celular (âmbar, cantos de 12, texto em negrito).
    bannerLabel.backgroundColor = UIColor(red: 1, green: 193 / 255, blue: 7 / 255, alpha: 1)
    bannerLabel.textColor = .black
    bannerLabel.layer.cornerRadius = 12
    // 11/12 (foto: placa pequena e cortada): letra maior, até 3 linhas.
    bannerLabel.font = .systemFont(ofSize: 17, weight: .heavy)
    // 12/12 (Ricardo: "não pode ficar truncado em hipótese alguma"): sem
    // limite de linhas; o tamanho da letra acompanha a frase (fitBanner).
    bannerLabel.numberOfLines = 0
    bannerLabel.lineBreakMode = .byWordWrapping
    hintLabel.backgroundColor = UIColor(red: 0.06, green: 0.11, blue: 0.18, alpha: 0.92)
    hintLabel.textColor = .white
    toastLabel.backgroundColor = UIColor(red: 1, green: 122 / 255, blue: 26 / 255, alpha: 0.96)
    toastLabel.textColor = .white
    toastLabel.font = .systemFont(ofSize: 17, weight: .heavy)
    toastLabel.numberOfLines = 3
    toastLabel.textAlignment = .center

    let g = view.safeAreaLayoutGuide
    bannerTop = bannerLabel.topAnchor.constraint(equalTo: g.topAnchor, constant: 10)
    bannerWidth = bannerLabel.widthAnchor.constraint(equalToConstant: 200)
    // 03/12 (foto): embaixo à direita, ao lado dos botões do CarPlay (longe
    // do cartão da manobra).
    hexRight = speedBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -66)
    hexW = speedBox.widthAnchor.constraint(equalToConstant: Self.hexSide)
    hexH = speedBox.heightAnchor.constraint(equalToConstant: Self.hexSide)
    speedW = speedLabel.widthAnchor.constraint(equalToConstant: Self.hexSide - 14)
    limitX = limitLabel.trailingAnchor.constraint(equalTo: speedBox.leadingAnchor, constant: 14)
    limitY = limitLabel.topAnchor.constraint(equalTo: speedBox.topAnchor, constant: -16)
    limitW = limitLabel.widthAnchor.constraint(equalToConstant: 40)
    limitH = limitLabel.heightAnchor.constraint(equalToConstant: 40)
    bannerRight = bannerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -66)
    miniW = miniView.widthAnchor.constraint(equalToConstant: 150)
    miniH = miniView.heightAnchor.constraint(equalToConstant: 104)
    NSLayoutConstraint.activate([
      hexRight,
      speedBox.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
      hexW,
      hexH,
      speedLabel.centerXAnchor.constraint(equalTo: speedBox.centerXAnchor),
      speedLabel.centerYAnchor.constraint(equalTo: speedBox.centerYAnchor),
      speedW,
      // Placa como no celular: no canto de cima à direita do hexágono.
      limitX,
      limitY,
      limitW,
      limitH,
      // 08/12 (foto): o aviso ficava embaixo; agora no alto à direita, ao
      // lado dos botões do CarPlay, igual no 2D e no 3D.
      bannerRight,
      bannerTop,
      bannerWidth,
      toastLabel.centerXAnchor.constraint(equalTo: g.centerXAnchor),
      toastLabel.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
      toastLabel.widthAnchor.constraint(lessThanOrEqualTo: g.widthAnchor, constant: -24),
      hintLabel.centerXAnchor.constraint(equalTo: g.centerXAnchor),
      hintLabel.centerYAnchor.constraint(equalTo: g.centerYAnchor),
      hintLabel.widthAnchor.constraint(lessThanOrEqualTo: g.widthAnchor, constant: -40),
    ])
    miniView.translatesAutoresizingMaskIntoConstraints = false
    miniView.isHidden = true
    miniView.isUserInteractionEnabled = false
    view.addSubview(miniView)
    NSLayoutConstraint.activate([
      miniView.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
      miniView.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10),
      miniW,
      miniH,
    ])
    // 28/12 (Ricardo): próxima parada, como no celular. O cartão da chegada é
    // do CarPlay e não aceita texto: vai numa faixa branca ao lado dele,
    // embaixo, sem encostar no velocímetro.
    nextStopLabel.translatesAutoresizingMaskIntoConstraints = false
    nextStopLabel.backgroundColor = .white
    nextStopLabel.textColor = .black
    nextStopLabel.font = .systemFont(ofSize: 14, weight: .bold)
    nextStopLabel.numberOfLines = 2
    nextStopLabel.layer.cornerRadius = 10
    nextStopLabel.clipsToBounds = true
    nextStopLabel.isHidden = true
    view.addSubview(nextStopLabel)
    nextStopLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    nextStopBottom = nextStopLabel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -10)
    NSLayoutConstraint.activate([
      nextStopLabel.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 10),
      nextStopBottom,
      nextStopLabel.trailingAnchor.constraint(lessThanOrEqualTo: limitLabel.leadingAnchor, constant: -8),
    ])
    setHint("Iniciando o UauGo…")
    applyStyle()
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    applyStyle()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let u = Self.uiFor(view.bounds.size)
    if abs(u - Self.ui) > 0.01 {
      Self.ui = u
      onScale?()
    }
    if abs(u - appliedUi) > 0.01 {
      appliedUi = u
      applyScale()
    }
    if hexRight.constant != -rightEdge {
      hexRight.constant = -rightEdge
    }
    applyPadding()
    layout3d()
    placeBanner()
  }

  // O cartão de manobra aparece/some: a parte livre da tela muda.
  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    layout3d()
  }

  /// Lado do hexágono do velocímetro (pt), numa tela de carro comum.
  static let hexSide: CGFloat = 64

  static func hexPath(_ w: CGFloat) -> CGPath {
    let h = w
    let hex = UIBezierPath()
    hex.move(to: CGPoint(x: w * 0.14, y: 0))
    hex.addLine(to: CGPoint(x: w * 0.86, y: 0))
    hex.addLine(to: CGPoint(x: w, y: h / 2))
    hex.addLine(to: CGPoint(x: w * 0.86, y: h))
    hex.addLine(to: CGPoint(x: w * 0.14, y: h))
    hex.addLine(to: CGPoint(x: 0, y: h / 2))
    hex.close()
    return hex.cgPath
  }

  /// Coluna dos botões redondos do CarPlay (à direita), pela escala.
  static var buttonsW: CGFloat { 22 + 44 * ui }

  /// 15/12 (foto na moto: "o velocímetro ficou muito centralizado"): a área
  /// segura do CarPlay já desconta a coluna dos botões, e os 66 pt eram
  /// somados por cima, deixando um vão. Agora: borda direita da área segura
  /// (+8) ou a coluna dos botões, o que for maior (medido da borda da tela).
  private var rightEdge: CGFloat { max(view.safeAreaInsets.right + 8, Self.buttonsW) }

  /// Aplica a escala da tela aos nossos elementos.
  private func applyScale() {
    let u = Self.ui
    let side = (Self.hexSide * u).rounded()
    hexW.constant = side
    hexH.constant = side
    hexRight.constant = -rightEdge
    speedW.constant = side - 14 * u
    glass.path = Self.hexPath(side)
    let lim = (40 * u).rounded()
    limitW.constant = lim
    limitH.constant = lim
    limitX.constant = 14 * u
    limitY.constant = -16 * u
    limitLabel.layer.cornerRadius = lim / 2
    limitLabel.layer.borderWidth = max(3, 5 * u)
    limitLabel.font = .systemFont(ofSize: 16 * u, weight: .heavy)
    placeBanner()
    miniW.constant = (150 * u).rounded()
    miniH.constant = (104 * u).rounded()
    toastLabel.font = .systemFont(ofSize: max(12, 17 * u), weight: .heavy)
    hintLabel.font = .systemFont(ofSize: max(12, 16 * u), weight: .bold)
    paintSpeed()
    fitBanner()
  }

  /// O veículo fica na área livre (fora do cartão de manobra do CarPlay) e
  /// mais para baixo, com a estrada à frente ocupando a tela (como no
  /// Android Auto). Norte para cima: um pouco abaixo do meio.
  private func applyPadding() {
    guard let map = map else { return }
    let s = view.safeAreaInsets
    let h = max(0, view.bounds.height - s.top - s.bottom)
    // 03/12 (foto): com 0,5 a moto ficava cortada na borda de baixo.
    let extra = h * (northUp ? 0.25 : 2 * CarLayout.vehicleY - 1)
    // À esquerda fica o velocímetro: o veículo vai para o meio do resto
    // (03/12: o velocímetro cobria o veículo na tela pequena da moto).
    // 03/12 (foto): o veículo não depende mais do cartão da manobra (antes ia
    // para o resto da tela à direita dele e sumia atrás dos botões): fica a
    // 60% da largura da tela, abaixo do cartão.
    let w = view.bounds.width
    let right: CGFloat = rightEdge // botões do CarPlay
    // 16/12 (Ricardo, moto: "mover um pouco a rodovia e a rota para a
    // direita, para sair dos cartões do CarPlay"): na tela pequena os cartões
    // ocupam mais da largura; o veículo vai para 68% (70% em telas bem pequenas).
    let frac: CGFloat = Self.ui < 0.7 ? 0.7 : (Self.compact ? 0.68 : 0.6)
    var left = max(0, 2 * w * frac - w + right)
    // 09/12 (foto do Ricardo): o minimapa fica embaixo, no começo da área
    // livre, e o veículo caía bem atrás dele. Agora o veículo vai para a
    // direita do minimapa (com folga), sem passar dos botões.
    if !miniView.isHidden {
      let mx = miniView.frame.maxX > 0 ? miniView.frame.maxX : s.left + 160
      let need = 2 * (mx + 50) - w + right
      left = max(left, min(need, w - right - 2 * 90))
    }
    map.contentInset = UIEdgeInsets(top: s.top + extra, left: left, bottom: s.bottom, right: right)
    placeMe()
  }

  /// Ponto da tela que a câmera segue (centro da área com padding).
  private func placeMe() {
    guard let map = map else { return }
    let img = meView.image
    let sz = img?.size ?? CGSize(width: 40, height: 40)
    meView.bounds = CGRect(origin: .zero, size: sz)
    if panning, let c = lastPos {
      meView.center = map.convert(c, toPointTo: view)
    } else {
      meView.center = followPoint
    }
  }

  /// Centro da área livre (dentro do recuo), onde a câmera põe o veículo.
  private var followPoint: CGPoint {
    let p = map?.contentInset ?? .zero
    let b = view.bounds
    return CGPoint(x: (p.left + b.width - p.right) / 2, y: (p.top + b.height - p.bottom) / 2)
  }

  /// Seguindo: veículo fixo na tela. Arrastando: acompanha o ponto do mapa.
  private func showMe() {
    guard lastPos != nil else { return }
    meView.isHidden = false
    view.insertSubview(meView, aboveSubview: map)
    if let w = web { view.insertSubview(meView, belowSubview: w) }
    placeMe()
  }

  /// Noite pela regra do celular (pôr do sol / opção do app).
  private var appDark = false
  func setAppDark(_ on: Bool) {
    if on == appDark { return }
    appDark = on
    applyStyle()
  }

  /// Noite: mapa escuro (como no Android Auto).
  private func applyStyle() {
    guard let map = map else { return }
    let night = traitCollection.userInterfaceStyle == .dark || appDark
    if night == styleNight { return }
    guard let url = Self.styleFile(night: night) else {
      setHint("Iniciando o UauGo…")
      return
    }
    styleNight = night
    map.styleURL = url
  }

  /// Estilo novo vindo do app (dia/noite do mapa próprio).
  func reloadStyle() {
    styleNight = nil
    applyStyle()
  }

  private var isNightStyle: Bool { styleNight ?? false }

  // Estilos do mapa próprio (gerados pelo app, os mesmos do celular).
  private static func styleURL(_ night: Bool) -> URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent(night ? "carplay-mapa-noite.json" : "carplay-mapa-dia.json")
  }

  static func saveStyles(day: String, night: String) {
    guard let d = styleURL(false), let n = styleURL(true) else { return }
    try? FileManager.default.createDirectory(at: d.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
    // Legível com o iPhone bloqueado (o CarPlay abre o app assim).
    let opts: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    try? Data(day.utf8).write(to: d, options: opts)
    try? Data(night.utf8).write(to: n, options: opts)
  }

  private static func styleFile(night: Bool) -> URL? {
    guard let u = styleURL(night), FileManager.default.fileExists(atPath: u.path) else { return nil }
    return u
  }

  func setRoute(_ pts: [CLLocationCoordinate2D]) {
    route = pts
    routeIdx = 0
    routeCut = nil
    if let c = lastPos { trimRoute(at: c, full: true) }
    paintRoute()
  }

  /// Acha o trecho da rota mais perto do veículo (a partir do último, para
  /// frente) e corta o que ficou para trás. Longe da rota (> 40 m), não corta.
  private func trimRoute(at c: CLLocationCoordinate2D, full: Bool = false) {
    guard route.count >= 2 else { return }
    let k = cos(c.latitude * .pi / 180)
    func xy(_ p: CLLocationCoordinate2D) -> (Double, Double) {
      ((p.longitude - c.longitude) * 111_320 * k, (p.latitude - c.latitude) * 110_540)
    }
    // Rota nova: procura nela toda (o trecho novo pode começar atrás).
    let from = full ? 0 : max(0, routeIdx - 3)
    let to = full ? route.count - 2 : min(route.count - 2, routeIdx + 200)
    guard from <= to else { return }
    var best = Double.infinity, bestI = routeIdx, bestT = 0.0
    for i in from...to {
      let (ax, ay) = xy(route[i]), (bx, by) = xy(route[i + 1])
      let dx = bx - ax, dy = by - ay, len = dx * dx + dy * dy
      let t = len > 0 ? min(1, max(0, -(ax * dx + ay * dy) / len)) : 0
      let px = ax + t * dx, py = ay + t * dy
      let d = px * px + py * py
      if d < best { best = d; bestI = i; bestT = t }
    }
    guard best < 40 * 40 else { return }
    routeIdx = bestI
    let a = route[bestI], b = route[bestI + 1]
    routeCut = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * bestT,
                                      longitude: a.longitude + (b.longitude - a.longitude) * bestT)
  }

  /// Linha da rota: azul de dia, ciano neon à noite (01/12, igual ao celular).
  private func paintRoute() {
    guard let style = map?.style else { return }
    var pts = route
    if let cut = routeCut, routeIdx + 1 < route.count {
      pts = [cut] + route[(routeIdx + 1)...]
    }
    let shape: MLNShape
    if pts.count >= 2 {
      shape = MLNPolylineFeature(coordinates: &pts, count: UInt(pts.count))
    } else {
      shape = MLNShapeCollection(shapes: [])
    }
    if let src = style.source(withIdentifier: "uau-rota") as? MLNShapeSource {
      src.shape = shape
    } else {
      let src = MLNShapeSource(identifier: "uau-rota", shape: shape, options: nil)
      style.addSource(src)
      let l = MLNLineStyleLayer(identifier: "uau-rota", source: src)
      l.lineCap = NSExpression(forConstantValue: "round")
      l.lineJoin = NSExpression(forConstantValue: "round")
      // 12/12 (Ricardo): mais fina só no CarPlay (era 8).
      l.lineWidth = NSExpression(forConstantValue: 5)
      style.addLayer(l)
    }
    if let l = style.layer(withIdentifier: "uau-rota") as? MLNLineStyleLayer {
      l.lineColor = NSExpression(forConstantValue: isNightStyle
        ? UIColor(red: 0, green: 0.898, blue: 1, alpha: 1)
        : UIColor(red: 0.12, green: 0.53, blue: 0.9, alpha: 1))
    }
  }

  func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
    paintRoute()
    memberImagesIn = nil // estilo novo: as imagens precisam ir de novo
    paintMembers()
    move(animated: false)
  }

  // MARK: Colegas da expedição no mapa (08/12)

  private var memberList: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)] = []
  private var memberIconsNow: [String: UIImage] = [:]
  /// Estilo em que as imagens dos colegas já foram registradas.
  private var memberImagesIn: MLNStyle?

  func setMembers(_ list: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)],
                  icons: [String: UIImage]) {
    if icons.count != memberIconsNow.count || icons.keys.contains(where: { memberIconsNow[$0] !== icons[$0] }) {
      memberImagesIn = nil
    }
    memberList = list
    memberIconsNow = icons
    paintMembers()
  }

  private static let memberDot: UIImage = {
    UIGraphicsImageRenderer(size: CGSize(width: 22, height: 22)).image { ctx in
      UIColor.white.setFill()
      ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 22, height: 22))
      UIColor(red: 1, green: 122 / 255, blue: 26 / 255, alpha: 1).setFill()
      ctx.cgContext.fillEllipse(in: CGRect(x: 3, y: 3, width: 16, height: 16))
    }
  }()

  private func paintMembers() {
    guard let style = map?.style else { return }
    if memberImagesIn !== style {
      style.setImage(Self.memberDot, forName: "uau-mem-dot")
      // 15/12: largura fixa em pontos (a escala do PNG era ignorada e o
      // colega saía ~3x maior); o veículo dele fica do tamanho do nosso.
      let w: CGFloat = [100, 130, 165][vehicleSize]
      for (name, img) in memberIconsNow {
        style.setImage(Self.resizedW(img, width: w), forName: "uau-mem-\(name)")
      }
      memberImagesIn = style
    }
    let feats: [MLNPointFeature] = memberList.map { m in
      let f = MLNPointFeature()
      f.coordinate = CLLocationCoordinate2D(latitude: m.lat, longitude: m.lng)
      f.attributes = ["icon": memberIconsNow[m.name] != nil ? "uau-mem-\(m.name)" : "uau-mem-dot"]
      return f
    }
    let shape = MLNShapeCollectionFeature(shapes: feats)
    if let src = style.source(withIdentifier: "uau-members") as? MLNShapeSource {
      src.shape = shape
    } else {
      let src = MLNShapeSource(identifier: "uau-members", shape: shape, options: nil)
      style.addSource(src)
      let l = MLNSymbolStyleLayer(identifier: "uau-members", source: src)
      l.iconImageName = NSExpression(forKeyPath: "icon")
      l.iconAllowsOverlap = NSExpression(forConstantValue: true)
      l.iconIgnoresPlacement = NSExpression(forConstantValue: true)
      // Mapa inclinado: o desenho fica em pé, virado para a tela.
      l.iconPitchAlignment = NSExpression(forConstantValue: "viewport")
      l.iconRotationAlignment = NSExpression(forConstantValue: "viewport")
      style.addLayer(l)
    }
  }

  func mapViewRegionIsChanging(_ mapView: MLNMapView) {
    if panning { placeMe() }
  }

  func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
    if panning { placeMe() }
  }

  func setVehicle(_ c: CLLocationCoordinate2D, bearing: Double) {
    guard map != nil, c.latitude != 0 || c.longitude != 0 else { return }
    lastPos = c
    lastBearing = bearing
    if route.count >= 2 {
      trimRoute(at: c)
      paintRoute()
    }
    paintVehicle()
    showMe()
    move()
  }

  func setDrive(speedKmh: Int, nearTurn: Bool) {
    self.speedKmh = speedKmh
    self.nearTurn = nearTurn
  }

  /// Foto/ícone do veículo (moto, carro...) escolhido no app.
  func setVehicleImage(_ img: UIImage?) {
    vehicleSrc = img
    // 07/12: 76 ficava grande na tela do carro; 11/12: P 34, M 48, G 64.
    vehicleImg = img.map { Self.resized($0, side: [34, 48, 64][vehicleSize]) }
    paintVehicle()
  }

  private var vehicleSrc: UIImage?
  /// Tamanho do veículo no mapa: 0 = P, 1 = M (padrão), 2 = G.
  private(set) var vehicleSize: Int = {
    let v = UserDefaults.standard.object(forKey: "carVehicleSize") as? Int ?? 1
    return min(2, max(0, v))
  }()

  func setVehicleSize(_ v: Int) {
    vehicleSize = min(2, max(0, v))
    UserDefaults.standard.set(vehicleSize, forKey: "carVehicleSize")
    meView.image = nil // força refazer e reposicionar
    setVehicleImage(vehicleSrc)
    memberImagesIn = nil
    paintMembers()
  }

  /// Com a imagem do veículo: em pé (o mapa gira com o piloto). Sem ela, a
  /// seta apontando para onde o piloto vai.
  private func paintVehicle() {
    // Veículo fixo na tela: a foto em pé; a seta gira só com o norte para
    // cima (senão o mapa já gira com o piloto e ela aponta para cima).
    let icon = vehicleImg ?? arrowIcon
    if meView.image !== icon {
      meView.image = icon
      placeMe()
    }
    // Arrastando com a seta: aponta para onde o piloto vai (o mapa pode
    // estar girado).
    let deg = vehicleImg != nil ? 0 : northUp ? lastBearing
      : panning ? lastBearing - (map?.direction ?? 0) : 0
    meView.transform = CGAffineTransform(rotationAngle: CGFloat(deg * .pi / 180))
  }

  private static func resizedW(_ img: UIImage, width: CGFloat) -> UIImage {
    let k = width / max(img.size.width, 1)
    let size = CGSize(width: width, height: img.size.height * k)
    return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
  }

  private static func resized(_ img: UIImage, side: CGFloat) -> UIImage {
    let k = side / max(img.size.width, img.size.height, 1)
    let size = CGSize(width: img.size.width * k, height: img.size.height * k)
    return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
  }

  func toggleNorthUp() -> Bool {
    northUp.toggle()
    UserDefaults.standard.set(northUp, forKey: "carNorthUp")
    applyPadding()
    paintVehicle()
    move()
    return northUp
  }

  func zoom(by d: Float) {
    zoomOffset = min(3, max(-4, zoomOffset + d))
    // 08/12 (Ricardo: o +/− não fazia nada): sem posição do veículo ou com o
    // mapa arrastado, a câmera não segue o veículo; aproxima/afasta direto.
    guard let map = map else { return }
    if panning || lastPos == nil {
      map.setZoomLevel(map.zoomLevel + Double(d), animated: true)
      return
    }
    move()
  }

  /// 09/12 (Ricardo: "no Waze dá para mexer no mapa com os dedos"): pinça
  /// na tela do carro. Seguindo o veículo, muda o zoom do motorista (fica
  /// valendo); com o mapa arrastado, aproxima/afasta o mapa onde está.
  private var pinchBaseOffset: Float = 0
  private var pinchBaseZoom: Double = 0

  func pinchBegan() {
    pinchBaseOffset = zoomOffset
    pinchBaseZoom = map?.zoomLevel ?? 0
  }

  func pinch(scale: CGFloat) {
    guard let map = map, scale > 0 else { return }
    let d = Float(log2(Double(scale)))
    if panning || lastPos == nil {
      map.setZoomLevel(min(20, max(3, pinchBaseZoom + Double(d))), animated: false)
      return
    }
    zoomOffset = min(3, max(-4, pinchBaseOffset + d))
    move(animated: false)
  }

  /// Zoom pela velocidade (como no Android Auto): mais longe na rodovia,
  /// mais perto na cidade e perto de uma conversão.
  private var autoZoom: Float {
    // 03/12: mais afastado (o Ricardo achou perto demais).
    let base: Float = speedKmh >= 90 ? CarLayout.zoom90 : speedKmh >= 50 ? CarLayout.zoom50 : CarLayout.zoomCity
    return min(19, max(10, base + zoomOffset + (nearTurn ? CarLayout.zoomTurn : 0)))
  }

  private func move(animated: Bool = true) {
    guard !panning, let c = lastPos, let map = map, map.style != nil else { return }
    // O MapLibre conta o zoom com ladrilhos de 512: um a menos que o Google.
    let zoom = Double(autoZoom) - 1
    let pitch: CGFloat = northUp ? 0 : CarLayout.tilt
    let cam = (map.camera.copy() as? MLNMapCamera) ?? MLNMapCamera()
    // Altura da câmera proporcional ao zoom (dobra a cada nível a menos).
    if map.camera.altitude > 0 {
      cam.altitude = map.camera.altitude * pow(2, map.zoomLevel - zoom)
    }
    cam.centerCoordinate = c
    cam.heading = northUp ? 0 : lastBearing
    cam.pitch = pitch
    if !animated || abs(map.camera.pitch - pitch) > 1 || abs(map.zoomLevel - zoom) > 3 {
      // Primeira vez / trocou o norte: posiciona direto e acerta o zoom.
      map.setCamera(cam, animated: false)
      map.setCenter(c, zoomLevel: zoom, direction: cam.heading, animated: false)
      return
    }
    // 08/12 (vídeo do Ricardo: o mapa andava aos pulinhos): as posições
    // chegam a cada ~1 a 1,5 s; com 1 s fixo a câmera parava e esperava a
    // próxima. A animação dura o intervalo entre as últimas posições, então
    // o movimento fica contínuo.
    let now = Date()
    let gap = now.timeIntervalSince(lastMoveAt)
    lastMoveAt = now
    let dur = gap > 3 ? 1.0 : min(2.0, max(0.5, gap * 1.08))
    map.setCamera(cam, withDuration: dur,
                  animationTimingFunction: CAMediaTimingFunction(name: .linear))
  }
  private var lastMoveAt = Date.distantPast

  /// Dedo arrastando o mapa: move a câmera e volta ao veículo 5 s depois.
  func pan(by d: CGPoint, holdSeconds: Double = 5, animated: Bool = false) {
    guard let map = map, web == nil else { return }
    // 09/12 (Ricardo: "ameaça mover e volta no lugar"): o arrasto chega em
    // pedacinhos; cada um partia do ponto do veículo, não de onde o mapa já
    // estava. Já arrastado, parte do centro atual do mapa.
    let f = panning ? map.convert(map.centerCoordinate, toPointTo: map) : followPoint
    panning = true
    showMe()
    let to = map.convert(CGPoint(x: f.x - d.x, y: f.y - d.y), toCoordinateFrom: map)
    map.setCenter(to, animated: animated)
    paintVehicle()
    recenterWork?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.recenter() }
    recenterWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + holdSeconds, execute: w)
  }

  func recenter() {
    recenterWork?.cancel()
    recenterWork = nil
    panning = false
    showMe()
    paintVehicle()
    // 08/12 (Ricardo: depois das setas o mapa não voltava): a câmera volta
    // direto ao veículo, sem depender da próxima posição do GPS.
    if let c = lastPos, let map = map, map.style != nil {
      lastMoveAt = .distantPast
      map.setCenter(c, zoomLevel: Double(autoZoom) - 1,
                    direction: northUp ? 0 : lastBearing, animated: true)
    }
    move()
  }

  // MARK: 3D

  /// Lista/pergunta do CarPlay aberta por cima: o 3D some e o mapa aparece
  /// atrás dela. 03/12 (foto): de dia o CarPlay escreve a lista em preto
  /// sobre o fundo do app e, com o 3D (fundo escuro), não dava para ler nada.
  private(set) var covered = false

  private lazy var coverView: UIView = {
    let v = UIView()
    // Cor de fundo do próprio CarPlay (clara de dia, escura à noite): o
    // texto da lista sempre contrasta.
    v.backgroundColor = .systemBackground
    v.isUserInteractionEnabled = false
    return v
  }()

  func setCovered(_ c: Bool) {
    covered = c
    if let w = web, webReady { w.isHidden = c }
    if c {
      coverView.frame = view.bounds
      coverView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.addSubview(coverView)
    } else {
      coverView.removeFromSuperview()
    }
  }

  /// 28/12 (Ricardo: "o 3D ficou travando no CarPlay"): a página manda um
  /// sinal de vida a cada 2 s. No celular o app já a refazia quando calava;
  /// aqui ninguém olhava e a imagem ficava parada. Conta as conferências
  /// (3 s cada) sem sinal, e não o tempo: com o app suspenso, não conta.
  private var webWatch: Timer?
  private var webQuiet = 0
  private var webStarted = false
  private var webTries = 0

  private func watchWeb() {
    webWatch?.invalidate()
    webQuiet = 0
    webStarted = false
    webWatch = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
      guard let self = self, self.web != nil else { return }
      // Outro app na tela do carro: o iOS para a página de propósito.
      let on = (self.view.window as? CPWindow)?.templateApplicationScene?.activationState
      // (ou uma lista do CarPlay cobrindo o 3D)
      if self.covered { self.webQuiet = 0; return }
      if let s = on, s != .foregroundActive { self.webQuiet = 0; return }
      self.webQuiet += 1
      // Pronta: 9 s calada. Carregando: 12 s na 1ª vez e 36 s depois, para
      // não refazer sem parar num iPhone lento.
      let limit = self.webStarted ? 3 : (self.webTries == 0 ? 4 : 12)
      if self.webQuiet >= limit {
        if !self.webStarted { self.webTries += 1 }
        self.rebuild3d()
      }
    }
  }

  /// Refaz a página do 3D; o estado (rota, vias, posição) é reenviado quando
  /// ela avisa que está pronta.
  fileprivate func rebuild3d() {
    guard web != nil else { return }
    let dark = appDarkFor3d
    set3d(false, dark: dark)
    set3d(true, dark: dark)
  }

  /// Comandos esperando a página terminar o anterior: do mesmo tipo fica só
  /// o último. Antes todos entravam na fila e, com a página lenta, a cena
  /// ficava cada vez mais atrasada.
  private var webQueue: [(key: String, js: String)] = []
  private var webBusy = false

  private func pump3d() {
    guard !webBusy, webReady, let w = web, !webQueue.isEmpty else { return }
    let next = webQueue.removeFirst()
    webBusy = true
    w.evaluateJavaScript(next.js) { [weak self, weak w] _, _ in
      guard let self = self, let w = w, w === self.web else { return }
      self.webBusy = false
      self.pump3d()
    }
  }

  func set3d(_ on: Bool, dark: Bool) {
    if on == (web != nil) { return }
    webQueue.removeAll()
    webBusy = false
    if !on {
      webWatch?.invalidate()
      webWatch = nil
      web?.configuration.userContentController.removeScriptMessageHandler(forName: "Sim3D")
      web?.removeFromSuperview()
      web = nil
      webReady = false
      speedBox.isHidden = false
      placeBanner()
      return
    }
    let uc = WKUserContentController()
    uc.add(Sim3DHandler(self), name: "Sim3D")
    // A página fala com "Sim3D.postMessage" (canal do celular e do Android Auto).
    uc.addUserScript(WKUserScript(
      source: "window.Sim3D={postMessage:function(m){window.webkit.messageHandlers.Sim3D.postMessage(String(m));}};",
      injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let cfg = WKWebViewConfiguration()
    cfg.userContentController = uc
    let w = WKWebView(frame: view.bounds, configuration: cfg)
    w.isOpaque = false
    w.backgroundColor = UIColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1)
    w.scrollView.isScrollEnabled = false
    // A página ocupa a tela toda (como no Android Auto). Sem isso o iOS
    // encolhia a página para a área livre e o 3D aparecia numa faixa
    // estreita ao lado do cartão de manobra (foto de 03/12).
    w.scrollView.contentInsetAdjustmentBehavior = .never
    w.isHidden = true // aparece quando a cena estiver pronta
    view.insertSubview(w, aboveSubview: map)
    // O veículo fixo do mapa fica atrás da página do 3D.
    view.insertSubview(meView, belowSubview: w)
    w.isUserInteractionEnabled = false
    web = w
    webReady = false
    w.navigationDelegate = webGuard
    watchWeb()
    layout3d()
    appDarkFor3d = dark
    let dir = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/sim3d")
    var comps = URLComponents(url: dir.appendingPathComponent("index.html"), resolvingAgainstBaseURL: false)
    comps?.fragment = "car"
    if let url = comps?.url { w.loadFileURL(url, allowingReadAccessTo: dir) }
  }

  private var appDarkFor3d = false

  func run3d(_ js: String) {
    guard webReady, web != nil, !js.hasPrefix("sim3d.setDark") else { return }
    let key = js.components(separatedBy: "(").first ?? js
    // Sai o antigo e o novo entra no fim: a ordem entre os tipos continua a
    // de chegada (rota antes da posição nela).
    webQueue.removeAll { $0.key == key }
    webQueue.append((key, js))
    pump3d()
  }

  private lazy var webGuard = Sim3DGuard(self)

  fileprivate func on3dMessage(_ m: String) {
    guard let w = web else { return }
    webQuiet = 0
    webStarted = true
    webTries = 0
    if m == "ready" {
      webReady = true
      w.evaluateJavaScript("sim3d.setDark(\(appDarkFor3d || traitCollection.userInterfaceStyle == .dark))",
                           completionHandler: nil)
      // Rota antes das vias: a página posiciona as vias sobre a rota.
      let last = CarBridgeIOS.shared.sim3dLast
      let first = ["sim3d.setLang", "sim3d.setVehicle", "sim3d.setRoute"]
      let tail = ["sim3d.update", "sim3d.hud"]
      let mid = last.keys.filter { !first.contains($0) && !tail.contains($0) && !$0.hasPrefix("sim3d.setDark")
        && !$0.hasPrefix("sim3d.setActive") && !$0.hasPrefix("sim3d.layout") }.sorted()
      for k in first + mid + tail {
        if let js = last[k] { w.evaluateJavaScript(js, completionHandler: nil) }
      }
      layout3d()
      // 03/12 (foto): no CarPlay o velocímetro é o do próprio app (por cima do
      // 3D); manobra e chegada já ficam no cartão do CarPlay. O painel da
      // página ficava escondido sob o cartão.
      w.evaluateJavaScript("(function(){var s=document.createElement('style');" +
        "s.textContent='#hud{display:none!important}';document.head.appendChild(s);})()",
        completionHandler: nil)
      w.evaluateJavaScript("sim3d.setActive(true)", completionHandler: nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
        self?.web?.isHidden = self?.covered ?? false
      }
    } else if m == "map" {
      onMap?()
    }
  }

  /// Painel da página dentro da área livre (fora do cartão de manobra).
  /// 03/12 (foto): navegando, o cartão de manobra do CarPlay cobre a parte
  /// esquerda da tela e o 3D ficava espremido no canto. Agora a cena tem o
  /// tamanho da tela inteira, com o centro (estrada e veículo) no meio da
  /// parte livre; o que sobra fica sob o cartão e além da borda direita.
  func relayout3d() { if web != nil { layout3d() } }

  private func layout3d() {
    guard let w = web else { return }
    let s = view.safeAreaInsets
    let b = view.bounds
    let visMid = (s.left + b.width - s.right) / 2
    // 06/12 (foto): a página começava deslocada para a direita e, à
    // esquerda, aparecia uma faixa do mapa 2D. Agora ela sempre começa na
    // borda esquerda e se alarga além da direita, com o centro no meio da
    // parte livre.
    let width = max(b.width, 2 * visMid)
    // 16/12 (Ricardo: "o 3D ficou pequeno e desenquadrado; deixar como
    // estava e mudar a proporção só dos alertas e do velocímetro"): a página
    // do 3D voltou ao tamanho de antes (sem zoom).
    // 16/12 (Ricardo): minimapa no canto de cima à direita (o alerta e o
    // radar saíram da barra de cima no 3D) e ainda menor na tela pequena.
    let md = (max(80, min(120, b.height * 0.32)) * (Self.compact ? max(0.6, Self.ui) : 1)).rounded()
    let mt: CGFloat = 8 // nada em cima à direita no 3D
    md3d = md
    placeBanner()
    w.frame = CGRect(x: 0, y: 0, width: width, height: b.height)
    guard webReady else { return }
    // Na página: à esquerda, o que fica sob o cartão; à direita, o que passa da tela.
    let l = s.left, r = width - b.width + s.right
    let js = "sim3d.layout({l:\(Int(l) + 8),r:\(Int(r) + 8),b:\(Int(s.bottom) + 8),t:64," +
      "mr:\(Int(width - b.width) + 8),mt:\(Int(mt)),md:\(Int(md))})"
    w.evaluateJavaScript(js, completionHandler: nil)
  }

  private var kmhNow = 0
  private var speedOver = false
  private var speedBlink: Timer?
  private var speedBlinkRed = false

  func setSpeed(_ kmh: Int, limit: Int) {
    kmhNow = kmh
    paintSpeed()
    limitLabel.isHidden = limit <= 0
    limitLabel.text = "\(limit)"
  }

  /// Número grande e "KM/H"; acima do limite pisca vermelho/amarelo (celular).
  private func paintSpeed() {
    let ink = UIColor(red: 244 / 255, green: 251 / 255, blue: 1, alpha: 1)
    let color = !speedOver ? ink
      : (speedBlinkRed ? UIColor(red: 1, green: 75 / 255, blue: 75 / 255, alpha: 1)
                       : UIColor(red: 1, green: 210 / 255, blue: 63 / 255, alpha: 1))
    let t = NSMutableAttributedString(string: "\(kmhNow)", attributes: [
      .font: UIFont.monospacedDigitSystemFont(ofSize: 28 * Self.ui, weight: .heavy),
      .foregroundColor: color,
    ])
    t.append(NSAttributedString(string: "\nKM/H", attributes: [
      .font: UIFont.systemFont(ofSize: max(6, 8 * Self.ui), weight: .semibold),
      .foregroundColor: ink.withAlphaComponent(0.85),
      .kern: 2,
    ]))
    speedLabel.attributedText = t
  }

  func showToast(_ text: String) {
    toastLabel.text = text
    toastLabel.isHidden = text.isEmpty
    view.bringSubviewToFront(toastLabel)
    toastTimer?.invalidate()
    toastTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
      self?.toastLabel.isHidden = true
    }
  }

  private let nextStopLabel = PaddedLabel()
  private var nextStopBottom: NSLayoutConstraint!

  /// "Próxima parada em 10,9 km ~ 16 min" (nil = sem parada no caminho).
  func setNextStop(_ t: String?) {
    guard isViewLoaded else { return }
    nextStopLabel.text = t
    nextStopLabel.isHidden = (t ?? "").isEmpty
    nextStopLabel.font = .systemFont(ofSize: max(11, (14 * Self.ui).rounded()), weight: .bold)
    // Minimapa do 2D no mesmo canto: a faixa sobe para cima dele.
    nextStopBottom.constant = miniView.isHidden ? -10 : -(miniH.constant + 18)
  }

  func setBanner(_ banner: String?, alert: String?) {
    let t = [alert, banner].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    bannerLabel.text = t
    bannerLabel.isHidden = t.isEmpty
    fitBanner()
  }

  /// Letra da placa pelo tamanho da frase: curta = grande, longa = menor,
  /// para a placa não ficar alta demais. Nunca corta: se nem a menor letra
  /// couber na altura, a placa cresce (sem reticências) e nenhuma palavra é
  /// partida no meio.
  private func fitBanner() {
    guard isViewLoaded, let t = bannerLabel.text, !t.isEmpty else { return }
    // 15/12 (foto do Ricardo: "o banner no CarPlay está muito grande, precisa
    // seguir a proporção do Android Auto"): antes a placa tinha largura fixa
    // de 28% da tela e letra de até 28 pt, crescendo em altura. Agora como o
    // Android Auto (CarOverlay.banner): letra 17 em negrito, largura do texto
    // (até um terço da tela) e no máximo 3 linhas; só diminui a letra (até 13)
    // se não couber em 3 linhas.
    let maxW = bannerMaxW()
    // 15/12: na tela pequena (moto) a letra acompanha a escala da tela.
    // 16/12 (Ricardo): no 3D os avisos menores.
    let k: CGFloat = web != nil ? 0.8 : 1
    // Faixa fina: a margem interna também é menor.
    let pad: CGFloat = bannerLabel.pad.left + bannerLabel.pad.right
    let small = max(10, (13 * k * Self.ui).rounded()), big = max(small, (17 * k * Self.ui).rounded())
    var chosen: CGFloat = small
    var width = maxW
    for size in stride(from: big, through: small, by: -1) {
      let f = UIFont.systemFont(ofSize: size, weight: .heavy)
      let attrs: [NSAttributedString.Key: Any] = [.font: f]
      let r = (t as NSString).boundingRect(
        with: CGSize(width: maxW - pad, height: .greatestFiniteMagnitude),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: attrs, context: nil)
      chosen = size
      width = min(maxW, ceil(r.width) + pad + 2)
      if r.height <= f.lineHeight * (thinBanner ? 2 : 3) + 1 { break }
    }
    bannerWidth.constant = width
    bannerLabel.preferredMaxLayoutWidth = width - pad
    bannerLabel.font = .systemFont(ofSize: chosen, weight: .heavy)
    bannerLabel.invalidateIntrinsicContentSize()
  }

  /// Largura máxima da placa de aviso (um terço da tela do carro). Faixa
  /// fina: o espaço entre os botões de cima (🔍 🆘) e o minimapa.
  private func bannerMaxW() -> CGFloat {
    if thinBanner {
      return max(120, view.bounds.width - (md3d + 16) - Self.topLeftButtonsW)
    }
    return web != nil ? max(130 * Self.ui, view.bounds.width * 0.26) : max(160 * Self.ui, view.bounds.width * 0.33)
  }

  /// Lado do minimapa redondo do 3D (alto à direita), medido em layout3d.
  private var md3d: CGFloat = 0

  /// 19/12 (Ricardo: no CarPlay pequeno, o alerta no 3D tampava a visão):
  /// no 3D da tela pequena o aviso vira uma faixa fina no alto, na altura do
  /// minimapa, entre os botões de cima (🔍 🆘) e o minimapa.
  private var thinBanner: Bool { web != nil && Self.compact }

  /// Largura reservada aos botões de cima à esquerda (🔍 e 🆘 do CarPlay,
  /// que não informa a medida deles).
  static var topLeftButtonsW: CGFloat { compact ? 116 : 156 }

  /// Põe a placa no lugar do modo atual (2D, 3D ou faixa fina) e refaz a
  /// letra se a largura disponível mudou.
  private func placeBanner() {
    let s = view.safeAreaInsets
    if thinBanner {
      // Mesmo alto do minimapa (8 pt da borda de cima, como na página).
      bannerTop.constant = 8 - s.top
      bannerRight.constant = -(md3d + 16)
      bannerLabel.pad = PaddedLabel.thinPad
    } else {
      // 3D: logo abaixo do minimapa; 2D: no alto, ao lado dos botões.
      bannerTop.constant = web != nil ? max(10, 8 + md3d + 8 - s.top) : 10
      bannerRight.constant = -rightEdge
      bannerLabel.pad = PaddedLabel.defaultPad
    }
    if bannerMaxW() != lastBannerMaxW { lastBannerMaxW = bannerMaxW(); fitBanner() }
  }

  private var blink: Timer?
  private var blinkRed = false

  func setOver(speed: Bool, radar: Bool) {
    if speed != speedOver {
      speedOver = speed
      speedBlink?.invalidate()
      speedBlink = nil
      speedBlinkRed = true
      if speed {
        speedBlink = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
          guard let self = self else { return }
          self.speedBlinkRed.toggle()
          self.paintSpeed()
        }
      }
      paintSpeed()
    }
    if radar, blink == nil {
      blink = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
        guard let self = self else { return }
        self.blinkRed.toggle()
        self.paintBanner()
      }
    } else if !radar, let t = blink {
      t.invalidate()
      blink = nil
      blinkRed = false
      paintBanner()
    }
  }

  private func paintBanner() {
    bannerLabel.backgroundColor = blinkRed
      ? UIColor(red: 229 / 255, green: 57 / 255, blue: 53 / 255, alpha: 1)
      : UIColor(red: 1, green: 193 / 255, blue: 7 / 255, alpha: 1)
    bannerLabel.textColor = blinkRed ? .white : .black
  }

  func setHint(_ t: String?) {
    hintLabel.text = t
    hintLabel.isHidden = t == nil
  }
}

/// Rótulo com folga interna.
/// Recebe as mensagens da página 3D sem prender a tela (WKUserContentController
/// segura o handler com referência forte).
/// O iOS pode encerrar o processo da página (memória): refaz na hora, em vez
/// de deixar a última imagem parada.
final class Sim3DGuard: NSObject, WKNavigationDelegate {
  weak var owner: CarPlayMapViewController?
  init(_ o: CarPlayMapViewController) { owner = o }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    DispatchQueue.main.async { [weak self] in self?.owner?.rebuild3d() }
  }
}

final class Sim3DHandler: NSObject, WKScriptMessageHandler {
  weak var owner: CarPlayMapViewController?
  init(_ o: CarPlayMapViewController) { owner = o }
  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    if let m = message.body as? String { owner?.on3dMessage(m) }
  }
}

final class PaddedLabel: UILabel {
  static let defaultPad = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
  /// Faixa fina do aviso no 3D da tela pequena (19/12).
  static let thinPad = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
  var pad = PaddedLabel.defaultPad {
    didSet { if pad != oldValue { invalidateIntrinsicContentSize(); setNeedsDisplay() } }
  }

  override func drawText(in rect: CGRect) {
    super.drawText(in: rect.inset(by: pad))
  }

  // 11/12 (foto do Ricardo: "Posto policial à f..."): a quebra de linha era
  // calculada sem descontar a margem interna, e o texto saía cortado.
  override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines n: Int) -> CGRect {
    let r = super.textRect(forBounds: bounds.inset(by: pad), limitedToNumberOfLines: n)
    return r.inset(by: UIEdgeInsets(top: -pad.top, left: -pad.left,
                                    bottom: -pad.bottom, right: -pad.right))
  }

  override var intrinsicContentSize: CGSize {
    let s = super.intrinsicContentSize
    return CGSize(width: s.width + pad.left + pad.right, height: s.height + pad.top + pad.bottom)
  }
}

// MARK: - Voz (alerta falado e frase livre) no iPhone

import AVFoundation
import Speech

/// 24/11: no Android o canal "rodajunto/voice" usa o Vosk + reconhecedor do
/// Google. No iPhone, o reconhecimento de fala da Apple faz a escuta de uma
/// frase (alerta falado, destino, "o que você procura?"). 26/11: também o
/// "UauGo" ouvindo o tempo todo (comandos de voz), só com o reconhecimento
/// no próprio iPhone (o áudio não sai do aparelho), mandando o que ouviu no
/// mesmo formato do Vosk do Android (lib/logic/voice_commands.dart).
final class VoiceBridgeIOS {
  static let shared = VoiceBridgeIOS()

  private var channel: FlutterMethodChannel?
  // Um motor novo a cada escuta, criado DEPOIS de pôr o áudio em modo de
  // gravação: o motor criado com o áudio em modo de fala (GPS) lê o
  // microfone com formato vazio (0 Hz) e a Apple fecha o app.
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var pending: FlutterResult?
  private var best = ""
  private var silence: Timer?
  private var maxTimer: Timer?

  // ---- Escuta contínua ("UauGo, radar"), 26/11
  private let results = VoiceResultsStream()
  private var cont = false
  private var contPaused = false
  private var contHelmet = false
  private var contVocab: Set<String> = []
  private var contHints: [String] = []
  private var contEngine: AVAudioEngine?
  private var contReq: SFSpeechAudioBufferRecognitionRequest?
  private var contTask: SFSpeechRecognitionTask?
  private var contText = ""
  private var contSilence: Timer?
  private var contRestart: Timer?
  private var contGen = 0
  private var contStartedAt = Date()

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "rodajunto/voice", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    channel = ch
    FlutterEventChannel(name: "rodajunto/voice/results", binaryMessenger: messenger)
      .setStreamHandler(results)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "requestMic":
      requestPermissions { result($0) }
    case "hasMic":
      result(AVAudioSession.sharedInstance().recordPermission == .granted
        && SFSpeechRecognizer.authorizationStatus() == .authorized)
    case "listenDestination":
      let a = call.arguments as? [String: Any]
      // 28/11: a pesquisa por voz ouvia sem pedir a permissão (só os
      // comandos de voz pediam): sem permissão a Apple não entrega nada.
      ensurePermissions { [weak self] ok in
        guard let self = self else { return }
        guard ok else {
          result(FlutterError(code: "no-permission",
                              message: "microfone ou reconhecimento de fala negado",
                              details: nil))
          return
        }
        self.listen(lang: a?["language"] as? String ?? "pt-BR",
                    helmet: a?["helmet"] as? Bool ?? false, result: result)
      }
    case "cancelDestination":
      finish(nil)
      result(nil)
    case "beep":
      AudioServicesPlaySystemSound(1113)
      result(nil)
    case "canListenAlways":
      result(SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))?
        .supportsOnDeviceRecognition ?? false)
    case "start":
      let a = call.arguments as? [String: Any]
      contConfigure(grammar: a?["grammar"] as? String ?? "[]")
      contHelmet = a?["helmet"] as? Bool ?? false
      guard SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))?
        .supportsOnDeviceRecognition ?? false else {
        result(FlutterError(code: "no-on-device", message: "sem reconhecimento no aparelho",
                            details: nil))
        return
      }
      cont = true
      contPaused = false
      contBegin()
      result(nil)
    case "stop":
      cont = false
      contHalt()
      contRestoreVoice()
      result(nil)
    case "duck":
      contDuck(call.arguments as? Bool ?? false)
      result(nil)
    case "pause":
      // O app vai falar (ou terminou): solta o microfone para a voz do GPS
      // sair normal e volta a ouvir depois.
      let paused = (call.arguments as? [String: Any])?["paused"] as? Bool ?? false
      contPaused = paused
      if paused {
        if CarBridgeIOS.shared.carPlay != nil {
          // 03/12: no CarPlay o microfone continua ligado (só descarta o que
          // ouvir): com o celular travado o iPhone não deixa religar.
          contEndTask()
        } else {
          // Só no celular: como era antes (a voz escolhida saía certa).
          contHalt()
          contRestoreVoice()
        }
      } else {
        contBegin()
      }
      result(nil)
    default:
      // unzip (modelo do Vosk): só no Android.
      result(nil)
    }
  }

  /// Palavras conhecidas (as frases da gramática): o resto vira "[unk]",
  /// como no Vosk.
  private func contConfigure(grammar: String) {
    let list = (try? JSONSerialization.jsonObject(with: Data(grammar.utf8))) as? [String] ?? []
    var vocab = Set(list.flatMap { $0.split(separator: " ").map(String.init) })
    vocab.remove("[unk]")
    contVocab = vocab
    contHints = ["UauGo", "Uau Go"] + Array(list.filter { !$0.contains("[unk]") }.prefix(90))
  }

  /// 03/12: o microfone fica ligado o tempo todo enquanto a escuta contínua
  /// está ligada; entre uma frase e outra só troca o reconhecimento. Antes ele
  /// desligava e religava a cada frase (e a cada fala do GPS): com o celular
  /// travado o iPhone não deixa religar o microfone, e o comunicador parava
  /// de ouvir no CarPlay. Falando o GPS, o áudio do microfone é descartado.
  private let contLock = NSLock()
  private var contObs: [NSObjectProtocol] = []
  private var contLastReport = Date.distantPast

  /// Erro do microfone na tela do carro (no máximo 1 por minuto), para saber
  /// por que o comunicador não ouviu.
  private func contReport(_ what: String, _ err: Error? = nil) {
    var msg = what
    if let e = err as NSError? { msg += " (\(e.code))" }
    NSLog("UauGo voz: %@ %@", msg, String(describing: err))
    guard Date().timeIntervalSince(contLastReport) > 60 else { return }
    contLastReport = Date()
    DispatchQueue.main.async { CarBridgeIOS.shared.carPlay?.toast("🎙️ " + msg) }
  }

  /// 03/12: o testador notou que o comunicador ouvia pelo microfone do
  /// celular (parado, falando alto, funcionava). Prefere o microfone do carro
  /// (CarPlay), depois o do comunicador/fone Bluetooth, fone com fio ou USB.
  static func preferExternalMic(helmet: Bool = false) {
    let s = AVAudioSession.sharedInstance()
    // 09/12 (Ricardo): o microfone do capacete só abre na lupa e no alerta
    // (com "Microfone do comunicador" ligado); a escuta do "UauGo" não usa o
    // Bluetooth de ligação, que deixava o som do comunicador ruim.
    let order: [AVAudioSession.Port] = helmet ? [.bluetoothHFP, .carAudio, .headsetMic, .usbAudio]
      : [.carAudio, .headsetMic, .usbAudio]
    let ins = s.availableInputs ?? []
    if !helmet, s.preferredInput?.portType == .bluetoothHFP { try? s.setPreferredInput(nil) }
    for t in order {
      if let p = ins.first(where: { $0.portType == t }) {
        if s.preferredInput?.uid != p.uid { try? s.setPreferredInput(p) }
        return
      }
    }
  }

  /// Escuta do "UauGo": música em alta qualidade no Bluetooth (A2DP); o
  /// Bluetooth de ligação só no CarPlay (como antes).
  private func contBtOptions(_ opts: inout AVAudioSession.CategoryOptions) {
    if CarBridgeIOS.shared.carPlay != nil { opts.insert(.allowBluetooth) }
    opts.insert(.allowBluetoothA2DP)
  }

  private var contMicName = ""

  /// Com o carro conectado, mostra uma vez qual microfone está ouvindo.
  private func contShowMic() {
    let p = AVAudioSession.sharedInstance().currentRoute.inputs.first
    let name: String
    switch p?.portType {
    case .builtInMic?: name = "microfone do celular"
    case .carAudio?: name = "microfone do carro"
    case .bluetoothHFP?: name = p?.portName ?? "Bluetooth"
    default: name = p?.portName ?? "?"
    }
    guard name != contMicName else { return }
    contMicName = name
    NSLog("UauGo voz: ouvindo pelo %@", name)
    DispatchQueue.main.async { CarBridgeIOS.shared.carPlay?.toast("🎙️ Ouvindo pelo " + name) }
  }

  private func contSetReq(_ r: SFSpeechAudioBufferRecognitionRequest?) {
    contLock.lock(); contReq = r; contLock.unlock()
  }

  /// Liga o microfone (se ainda não está ligado). false = não deu.
  private func contEnsureEngine() -> Bool {
    if let e = contEngine, e.isRunning { return true }
    contStopEngine()
    let s = AVAudioSession.sharedInstance()
    do {
      // A música continua tocando (sem abaixar) enquanto ouve.
      var opts: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker]
      contBtOptions(&opts)
      if s.category != .playAndRecord || s.categoryOptions != opts {
        try s.setCategory(.playAndRecord, mode: .default, options: opts)
      }
      try s.setActive(true)
      Self.preferExternalMic()
    } catch {
      contReport("Microfone: o iPhone não liberou o áudio", error)
      return false
    }
    let eng = AVAudioEngine()
    let input = eng.inputNode
    let fmt = input.inputFormat(forBus: 0)
    guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
      contReport("Microfone indisponível agora")
      return false
    }
    // 07/12: sem formato fixo. Com o microfone do carro o formato pedido não
    // batia com o do aparelho e o iOS fechava o app.
    input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buf, _ in
      guard let self = self else { return }
      self.contLock.lock()
      let r = self.contReq
      self.contLock.unlock()
      r?.append(buf)
    }
    eng.prepare()
    do {
      try eng.start()
    } catch {
      input.removeTap(onBus: 0)
      contReport("Microfone: não deu para ligar", error)
      return false
    }
    contEngine = eng
    contShowMic()
    // O iPhone parou o microfone (outra fala, troca de áudio, ligação):
    // religa assim que der.
    let nc = NotificationCenter.default
    contObs.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: eng,
                                  queue: .main) { [weak self] _ in self?.contEngineLost() })
    contObs.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                  queue: .main) { [weak self] n in
      let t = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
        .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
      if t == .ended { self?.contEngineLost() }
    })
    return true
  }

  private func contEngineLost() {
    guard cont else { return }
    if let e = contEngine, e.isRunning { return }
    contHalt()
    contRetry(after: 0.3)
  }

  private func contStopEngine() {
    contObs.forEach { NotificationCenter.default.removeObserver($0) }
    contObs.removeAll()
    if let eng = contEngine {
      if eng.isRunning { eng.stop() }
      eng.inputNode.removeTap(onBus: 0)
      contEngine = nil
    }
  }

  private func contBegin() {
    guard cont, !contPaused, pending == nil else { return }
    contEndTask()
    guard let rec = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")),
          rec.isAvailable, rec.supportsOnDeviceRecognition,
          AVAudioSession.sharedInstance().recordPermission == .granted else {
      contRetry(after: 5)
      return
    }
    guard contEnsureEngine() else {
      contRetry(after: 3)
      return
    }
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.shouldReportPartialResults = true
    req.requiresOnDeviceRecognition = true
    req.taskHint = .confirmation
    req.contextualStrings = contHints
    contSetReq(req)
    contText = ""
    contStartedAt = Date()
    contGen += 1
    let gen = contGen
    contTask = rec.recognitionTask(with: req) { [weak self] r, err in
      DispatchQueue.main.async {
        guard let self = self, gen == self.contGen else { return }
        if let r = r {
          self.contText = r.bestTranscription.formattedString
          self.contArmSilence()
          if r.isFinal { self.contEmit() }
        } else if let err = err {
          if Self.testFlight { self.contReport("Reconhecimento falhou", err) }
          self.contEmit()
        }
      }
    }
    // A Apple encerra a escuta em ~1 min: recomeça antes.
    contRestart = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
      self?.contEmit()
    }
  }

  /// Parou de falar por 0,9 s: manda a frase e recomeça do zero.
  private func contArmSilence() {
    contSilence?.invalidate()
    contSilence = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
      self?.contEmit()
    }
  }

  /// 09/12: só no TestFlight (testes), a tela do carro mostra o que o
  /// microfone entendeu, para achar por que o "UauGo" não responde.
  static let testFlight = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"

  private func contEmit() {
    let text = contText
    if Self.testFlight, !text.isEmpty {
      CarBridgeIOS.shared.carPlay?.toast("🎙️ Ouvi: " + text)
    }
    let short = Date().timeIntervalSince(contStartedAt) < 1.5
    contEndTask()
    if !text.isEmpty { contSend(text) }
    // Erro logo de cara (reconhecedor ocupado...): espera um pouco.
    contRetry(after: text.isEmpty && short ? 2 : 0.15)
  }

  private func contRetry(after s: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
      guard let self = self, self.cont, !self.contPaused, self.contTask == nil else { return }
      self.contBegin()
    }
  }

  /// Encerra só o reconhecimento da frase (o microfone continua ligado).
  private func contEndTask() {
    contSilence?.invalidate()
    contSilence = nil
    contRestart?.invalidate()
    contRestart = nil
    contGen += 1
    // Frase livre usando o mesmo microfone: o áudio continua indo para ela.
    if !sharedMic {
      contReq?.endAudio()
      contSetReq(nil)
    }
    contTask?.cancel()
    contTask = nil
  }

  /// Desliga tudo (escuta desligada, frase livre ou o iPhone parou o microfone).
  private func contHalt() {
    contEndTask()
    contStopEngine()
  }

  /// 07/12: com a escuta ligada o áudio fica "misturando" (a música não
  /// abaixava quando o GPS falava, no CarPlay não dava para entender).
  /// Durante a fala liga o "abaixar os outros", sem desligar o microfone.
  private func contDuck(_ on: Bool) {
    let s = AVAudioSession.sharedInstance()
    guard s.category == .playAndRecord else {
      // 09/12 (Ricardo: no iPhone e no CarPlay a música não abaixava quando o
      // GPS falava). Sem a escuta contínua, o áudio ficava ativo o tempo todo
      // e o "abaixar os outros" só vale ao ativar. Agora: liga ao começar a
      // fala e solta ao terminar (a música volta ao volume normal).
      if pending != nil || engine != nil { return }
      if on {
        duckOffWork?.cancel()
        do {
          try s.setCategory(.playback, mode: .voicePrompt,
                            options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
          try s.setActive(true)
        } catch {
          NSLog("UauGo voz: ligar o áudio para falar: %@", "\(error)")
        }
      } else {
        let w = DispatchWorkItem { [weak self] in
          guard let self = self, self.pending == nil, self.engine == nil else { return }
          let s = AVAudioSession.sharedInstance()
          // 11/12 (Ricardo, CarPlay com o celular travado e sem comunicador:
          // o alerta não saiu, só depois de tocar na tela). Desligado entre
          // uma frase e outra, o iPhone não deixa religar o áudio com o app
          // em segundo plano. No CarPlay ou fora da tela o áudio fica ligado,
          // só deixa de abaixar a música.
          if CarBridgeIOS.shared.carPlay != nil || UIApplication.shared.applicationState != .active {
            try? s.setCategory(.playback, mode: .voicePrompt, options: [.mixWithOthers])
            return
          }
          try? s.setActive(false, options: .notifyOthersOnDeactivation)
        }
        duckOffWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
      }
      return
    }
    // 09/12 (Ricardo: voz cortando no CarPlay): trocar o áudio no começo de
    // cada fala cortava o início. Só troca se houver música tocando.
    if on && !s.isOtherAudioPlaying { return }
    var opts: AVAudioSession.CategoryOptions = [.defaultToSpeaker]
    contBtOptions(&opts)
    opts.insert(on ? .duckOthers : .mixWithOthers)
    guard s.categoryOptions != opts else { return }
    do {
      try s.setCategory(.playAndRecord, mode: .default, options: opts)
      try s.setActive(true)
    } catch {
      NSLog("UauGo voz: abaixar música %@: %@", on ? "sim" : "não", "\(error)")
    }
    // Se o iPhone parou o microfone na troca, religa.
    if cont, contEngine?.isRunning != true { contHalt(); contRetry(after: 0.3) }
  }

  /// Volta o áudio ao modo de fala do GPS (como depois da frase livre).
  private func contRestoreVoice() {
    let s = AVAudioSession.sharedInstance()
    try? s.setCategory(.playback, mode: .voicePrompt,
                       options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
  }

  /// Texto da Apple -> o JSON do Vosk ({"text", "result": [{word, conf}]}).
  private func contSend(_ text: String) {
    var t = " " + text.lowercased() + " "
    t = t.replacingOccurrences(of: "[.,!?;:\"“”]", with: " ", options: .regularExpression)
    // "UauGo" chega como "Uau Go", "Wow, go", "Uaugo"...
    t = t.replacingOccurrences(of: "\\b(uau|uáu|wow|uao|ual|uol|au|wau|vau|uai|wal|uaw|uão|wall|u)\\s*(go|gô|gó|gou|gol|goo|god)\\b",
                               with: "uau go", options: .regularExpression)
    t = t.replacingOccurrences(of: "\\b(uaugo|uago|wowgo|uaogo|waugo|augo|uaigo|wago|wagô|ugo|hugo|ualgo)\\b",
                               with: "uau go", options: .regularExpression)
    var words: [[String: Any]] = []
    for w in t.split(separator: " ").map(String.init) {
      let k = contVocab.contains(w) ? w : "[unk]"
      if k == "[unk]", (words.last?["word"] as? String) == "[unk]" { continue }
      words.append(["word": k, "conf": 1.0])
    }
    // Só manda se tiver alguma palavra conhecida ou o "UauGo".
    guard words.contains(where: { ($0["word"] as? String) != "[unk]" }) || t.contains("uau go") else { return }
    let plain = words.compactMap { $0["word"] as? String }.joined(separator: " ")
    // "raw": a frase como a Apple escreveu (a busca aceita "procure um posto
    // de gasolina", que não está na lista do Vosk).
    let raw = t.split(separator: " ").joined(separator: " ")
    guard let data = try? JSONSerialization.data(
            withJSONObject: ["text": plain, "result": words, "raw": raw]),
          let json = String(data: data, encoding: .utf8) else { return }
    results.send(json)
  }

  /// Pede o microfone e o reconhecimento de fala (o iPhone pergunta 1 vez;
  /// depois o UauGo aparece em Ajustes > Privacidade > Microfone).
  /// Já tem as duas permissões: segue. Alguma negada: false (só muda em
  /// Ajustes). Ainda não perguntado: pergunta agora.
  private func ensurePermissions(_ done: @escaping (Bool) -> Void) {
    let mic = AVAudioSession.sharedInstance().recordPermission
    let sp = SFSpeechRecognizer.authorizationStatus()
    if mic == .granted && sp == .authorized { done(true); return }
    if mic == .denied || sp == .denied || sp == .restricted { done(false); return }
    requestPermissions(done)
  }

  private func requestPermissions(_ done: @escaping (Bool) -> Void) {
    AVAudioSession.sharedInstance().requestRecordPermission { ok in
      guard ok else {
        DispatchQueue.main.async { done(false) }
        return
      }
      SFSpeechRecognizer.requestAuthorization { st in
        DispatchQueue.main.async { done(st == .authorized) }
      }
    }
  }

  /// A frase livre está usando o microfone da escuta contínua (CarPlay).
  private var sharedMic = false

  private func listen(lang: String, helmet: Bool, result: @escaping FlutterResult) {
    finish(nil)
    guard let rec = SFSpeechRecognizer(locale: Locale(identifier: lang)), rec.isAvailable else {
      result(nil)
      return
    }
    // 06/12 (CarPlay, celular travado): "Alerta" e a lupa não ouviam. Para
    // ouvir a frase, a escuta contínua desligava o microfone e tentava ligar
    // outro, e o iPhone travado não deixa. Com o microfone já ligado, a frase
    // usa o mesmo (a escuta contínua só pausa o reconhecimento).
    // 09/12 (Ricardo): lupa e alerta com "Microfone do comunicador" ligado
    // abrem o microfone do capacete só para esta frase.
    if !helmet, CarBridgeIOS.shared.carPlay != nil, let e = contEngine, e.isRunning {
      contEndTask()
      let req = SFSpeechAudioBufferRecognitionRequest()
      req.shouldReportPartialResults = true
      request = req
      pending = result
      best = ""
      sharedMic = true
      contSetReq(req)
      startPhrase(rec, req)
      return
    }
    // Um microfone por vez: a escuta contínua para (o app a religa depois).
    contHalt()
    let s = AVAudioSession.sharedInstance()
    do {
      // Com o comunicador do capacete: microfone Bluetooth.
      // Sem A2DP: o Bluetooth do capacete vira som e microfone (HFP).
      var opts: AVAudioSession.CategoryOptions = [.duckOthers, .defaultToSpeaker]
      if helmet || CarBridgeIOS.shared.carPlay != nil { opts.insert(.allowBluetooth) }
      try s.setCategory(.playAndRecord, mode: .measurement, options: opts)
      try s.setActive(true, options: .notifyOthersOnDeactivation)
      Self.preferExternalMic(helmet: helmet)
    } catch {
      result(nil)
      return
    }
    pending = result
    phraseGen += 1
    let gen = phraseGen
    // O Bluetooth de ligação demora até ~2 s para abrir: espera o microfone
    // do capacete antes de ouvir (senão ouviria pelo celular).
    let hasHfp = (s.availableInputs ?? []).contains { $0.portType == .bluetoothHFP }
    func go(_ n: Int) {
      guard gen == phraseGen, pending != nil else { return }
      let inp = s.currentRoute.inputs.first?.portType
      if helmet, hasHfp, inp != .bluetoothHFP, n < 20 {
        if n == 5 { Self.preferExternalMic(helmet: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { go(n + 1) }
        return
      }
      startPhraseEngine(rec)
    }
    go(0)
  }

  private var phraseGen = 0
  private var duckOffWork: DispatchWorkItem?

  private func startPhraseEngine(_ rec: SFSpeechRecognizer) {
    guard let result = pending else { return }
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.shouldReportPartialResults = true
    request = req
    pending = result
    best = ""
    let eng = AVAudioEngine()
    engine = eng
    let input = eng.inputNode
    let fmt = input.inputFormat(forBus: 0)
    // Sem microfone utilizável agora (formato vazio): não ouve, sem fechar o app.
    guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
      contReport("Microfone indisponível agora (celular travado?)")
      finish(nil)
      return
    }
    input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buf, _ in
      req.append(buf)
    }
    eng.prepare()
    do {
      try eng.start()
    } catch {
      contReport("Microfone: o iPhone não deixou ouvir (celular travado?)", error)
      finish(nil)
      return
    }
    startPhrase(rec, req)
  }

  /// Reconhece a frase livre (o áudio já está chegando em [req]).
  private func startPhrase(_ rec: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest) {
    channel?.invokeMethod("destListening", arguments: true)
    task = rec.recognitionTask(with: req) { [weak self] r, err in
      DispatchQueue.main.async {
        guard let self = self else { return }
        if let r = r {
          self.best = r.bestTranscription.formattedString
          self.channel?.invokeMethod("destPartial", arguments: self.best)
          self.armSilence()
          if r.isFinal { self.finish(self.best) }
        } else if err != nil {
          self.finish(self.best.isEmpty ? nil : self.best)
        }
      }
    }
    // No máximo 8 s de escuta (como no Android).
    maxTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
      guard let self = self else { return }
      self.finish(self.best.isEmpty ? nil : self.best)
    }
  }

  /// Parou de falar por 1,5 s: entrega o que ouviu.
  private func armSilence() {
    silence?.invalidate()
    silence = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
      guard let self = self else { return }
      self.finish(self.best.isEmpty ? nil : self.best)
    }
  }

  private func finish(_ text: String?) {
    silence?.invalidate()
    silence = nil
    maxTimer?.invalidate()
    maxTimer = nil
    if let eng = engine {
      if eng.isRunning { eng.stop() }
      eng.inputNode.removeTap(onBus: 0)
      engine = nil
    }
    if sharedMic { contSetReq(nil) }
    request?.endAudio()
    request = nil
    task?.cancel()
    task = nil
    if sharedMic {
      // Microfone da escuta contínua: continua ligado; ela volta a ouvir.
      sharedMic = false
      contSetReq(nil)
      if let p = pending {
        pending = nil
        p(text)
      }
      contRetry(after: 0.3)
      return
    }
    if let p = pending {
      pending = nil
      p(text)
      // 09/12: no CarPlay o áudio não é desligado (com o iPhone bloqueado o
      // iOS não deixa religar o microfone, e a 2ª escuta não ouvia nada).
      if CarBridgeIOS.shared.carPlay != nil {
        // Sai do modo "medição" (voz baixa e estranha) sem soltar o microfone.
        try? AVAudioSession.sharedInstance().setCategory(
          .playAndRecord, mode: .default,
          options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP, .allowBluetooth])
        Self.preferExternalMic()
        contRetry(after: 0.3)
        return
      }
      let s = AVAudioSession.sharedInstance()
      // Solta o microfone do capacete (o som volta à qualidade de música).
      if s.preferredInput?.portType == .bluetoothHFP { try? s.setPreferredInput(nil) }
      try? s.setActive(false, options: .notifyOthersOnDeactivation)
      // Volta para o modo de fala do GPS: o modo de gravação (measurement)
      // deixava a voz baixa e estranha nas frases seguintes.
      try? s.setCategory(.playback, mode: .voicePrompt,
                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }
  }
}

/// Resultados da escuta contínua para o Flutter ("rodajunto/voice/results").
final class VoiceResultsStream: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?,
                eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  func send(_ json: String) { sink?(json) }
}

/// Minimapa da expedição no CarPlay (08/12): a rota inteira, como no mapa de
/// corrida dos jogos, com um pontinho por piloto (igual ao do celular, em
/// lib/widgets/expedition_minimap.dart).
final class CarMiniMapView: UIView {
  private var route: [CLLocationCoordinate2D] = []
  private var simple: [CLLocationCoordinate2D] = []
  private var members: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)] = []
  private var me: CLLocationCoordinate2D?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isOpaque = false
  }
  required init?(coder: NSCoder) { fatalError() }

  func update(route r: [CLLocationCoordinate2D],
              members m: [(name: String, lat: Double, lng: Double, color: Int, stale: Bool)],
              me p: CLLocationCoordinate2D?) {
    if r.count != route.count || r.first?.latitude != route.first?.latitude || r.last?.latitude != route.last?.latitude {
      route = r
      let step = max(1, r.count / 300)
      simple = stride(from: 0, to: r.count, by: step).map { r[$0] }
      if let l = r.last { simple.append(l) }
    }
    members = m
    me = p
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    guard let c = UIGraphicsGetCurrentContext() else { return }
    let box = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: 12)
    UIColor(red: 15 / 255, green: 27 / 255, blue: 45 / 255, alpha: 0.85).setFill()
    box.fill()
    UIColor.white.withAlphaComponent(0.6).setStroke()
    box.lineWidth = 1.5
    box.stroke()
    var s = 90.0, n = -90.0, w = 180.0, e = -180.0
    func add(_ la: Double, _ lo: Double) { s = min(s, la); n = max(n, la); w = min(w, lo); e = max(e, lo) }
    simple.forEach { add($0.latitude, $0.longitude) }
    members.forEach { add($0.lat, $0.lng) }
    if let p = me { add(p.latitude, p.longitude) }
    if s > n { return }
    let k = cos((s + n) / 2 * .pi / 180)
    let pad = 12.0
    let spanX = max((e - w) * k, 1e-5), spanY = max(n - s, 1e-5)
    let scale = min((Double(bounds.width) - 2 * pad) / spanX, (Double(bounds.height) - 2 * pad) / spanY)
    let ox = (Double(bounds.width) - spanX * scale) / 2
    let oy = (Double(bounds.height) - spanY * scale) / 2 + spanY * scale
    func pt(_ la: Double, _ lo: Double) -> CGPoint {
      CGPoint(x: ox + (lo - w) * k * scale, y: oy - (la - s) * scale)
    }
    if simple.count >= 2 {
      let path = UIBezierPath()
      path.move(to: pt(simple[0].latitude, simple[0].longitude))
      for q in simple.dropFirst() { path.addLine(to: pt(q.latitude, q.longitude)) }
      path.lineCapStyle = .round
      path.lineJoinStyle = .round
      UIColor(red: 58 / 255, green: 42 / 255, blue: 0, alpha: 1).setStroke()
      path.lineWidth = 7
      path.stroke()
      UIColor(red: 1, green: 212 / 255, blue: 0, alpha: 1).setStroke()
      path.lineWidth = 4
      path.stroke()
      let end = pt(simple.last!.latitude, simple.last!.longitude)
      UIColor.white.setFill()
      c.fill(CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8))
      UIColor.black.setFill()
      c.fill(CGRect(x: end.x - 4, y: end.y - 4, width: 4, height: 4))
      c.fill(CGRect(x: end.x, y: end.y, width: 4, height: 4))
    }
    func dot(_ p: CGPoint, _ r: CGFloat, _ color: UIColor) {
      UIColor.white.setFill()
      c.fillEllipse(in: CGRect(x: p.x - r - 1.8, y: p.y - r - 1.8, width: 2 * (r + 1.8), height: 2 * (r + 1.8)))
      color.setFill()
      c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
    for m in members {
      let col = m.stale ? UIColor.gray : UIColor(red: CGFloat((m.color >> 16) & 0xFF) / 255,
                                                  green: CGFloat((m.color >> 8) & 0xFF) / 255,
                                                  blue: CGFloat(m.color & 0xFF) / 255, alpha: 1)
      dot(pt(m.lat, m.lng), 5, col)
    }
    if let p = me { dot(pt(p.latitude, p.longitude), 6.5, UIColor(red: 1, green: 122 / 255, blue: 26 / 255, alpha: 1)) }
  }
}
