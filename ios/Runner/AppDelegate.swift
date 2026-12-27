import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// 03/12: motor do Flutter próprio, criado na abertura do app (e não pela
  /// tela do celular). Com o celular travado, o CarPlay abre o app sem a tela
  /// do celular; antes o Flutter só subia com ela e o UauGo nem iniciava no
  /// carro. A tela do celular (SceneDelegate) usa este mesmo motor.
  lazy var flutterEngine: FlutterEngine = {
    let e = FlutterEngine(name: "uaugo")
    e.run()
    GeneratedPluginRegistrant.register(with: e)
    attachBridges(e)
    return e
  }()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Aqui (e não só quando o Flutter sobe): a tela do CarPlay também usa
    // o mapa do Google e pode abrir antes.
    GMSServices.provideAPIKey("AIzaSyCEQTDa31je6_x6S0u00q96jmEGsi4OxJ0")
    _ = flutterEngine
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func attachBridges(_ registry: FlutterPluginRegistry) {
    // Canal do modo carro (o mesmo do Android Auto): leva a navegação ao CarPlay.
    if let reg = registry.registrar(forPlugin: "UauGoCar") {
      CarBridgeIOS.shared.attach(reg.messenger())
    }
    // Voz: alerta falado e frase livre pelo reconhecimento de fala da Apple.
    if let reg = registry.registrar(forPlugin: "UauGoVoice") {
      VoiceBridgeIOS.shared.attach(reg.messenger())
    }
    // Ícone do app (normal ou sazonal): conjuntos alternativos no
    // Assets.xcassets (IconNatal, IconPascoa, IconSextaSanta). O iPhone mostra
    // um aviso próprio ao trocar (não dá para esconder).
    if let reg = registry.registrar(forPlugin: "UauGoIcon") {
      let ch = FlutterMethodChannel(name: "uaugo/icon", binaryMessenger: reg.messenger())
      ch.setMethodCallHandler { call, result in
        switch call.method {
        case "get":
          result(UIApplication.shared.alternateIconName ?? "IconNormal")
        case "set":
          let want = (call.arguments as? [String: Any])?["name"] as? String ?? "IconNormal"
          guard UIApplication.shared.supportsAlternateIcons else { result(false); return }
          let name: String? = want == "IconNormal" ? nil : want
          if UIApplication.shared.alternateIconName == name { result(true); return }
          UIApplication.shared.setAlternateIconName(name) { err in result(err == nil) }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    // Rota calculada no aparelho, só sem internet. OfflineRouter.swift
    if let reg = registry.registrar(forPlugin: "UauGoOfflineRoute") {
      OfflineRouterIOS.shared.attach(reg.messenger())
    }
    // Endereço recebido (menu Compartilhar, convite de clube, rota do site).
    if let reg = registry.registrar(forPlugin: "UauGoSharedPlace") {
      SharedPlaceBridgeIOS.shared.attach(reg.messenger())
    }
    // Siri: "Navegar com o UauGo", "Procurar posto no UauGo"... (UauGoIntents.swift)
    if let reg = registry.registrar(forPlugin: "UauGoSiri") {
      SiriBridgeIOS.shared.attach(reg.messenger())
    }
  }
}

/// Links "uaugo://" → Dart (lib/services/shared_place_service.dart), como o
/// SharedPlace.kt do Android. "uaugo://abrir?t=TEXTO" vem do menu Compartilhar
/// (ios/Compartilhar); os outros (clube, rota) seguem inteiros. Antes de 23/12
/// o iPhone abria o app e perdia o link.
final class SharedPlaceBridgeIOS {
  static let shared = SharedPlaceBridgeIOS()

  private var channel: FlutterMethodChannel?
  /// O Dart já pegou o que abriu o app: daqui em diante recebe na hora.
  private var ready = false
  private var pending: String?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "uaugo/shared_place", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      if call.method == "initial" {
        result(self?.pending)
        self?.pending = nil
        self?.ready = true
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  func handle(_ url: URL) {
    guard url.scheme?.lowercased() == "uaugo" else { return }
    var text = url.absoluteString
    if url.host == "abrir" {
      let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
      text = q?.first { $0.name == "t" }?.value ?? ""
    }
    guard !text.isEmpty else { return }
    if ready { channel?.invokeMethod("shared", arguments: text) } else { pending = text }
  }
}
