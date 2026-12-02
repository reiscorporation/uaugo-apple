import Flutter
import GoogleMaps
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Aqui (e não só quando o Flutter sobe): a tela do CarPlay também usa
    // o mapa do Google e pode abrir antes.
    GMSServices.provideAPIKey("AIzaSyCEQTDa31je6_x6S0u00q96jmEGsi4OxJ0")
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Canal do modo carro (o mesmo do Android Auto): leva a navegação ao CarPlay.
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "UauGoCar") {
      CarBridgeIOS.shared.attach(reg.messenger())
    }
    // Voz: alerta falado e frase livre pelo reconhecimento de fala da Apple.
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "UauGoVoice") {
      VoiceBridgeIOS.shared.attach(reg.messenger())
    }
    // Ícone do app (normal ou sazonal): conjuntos alternativos no
    // Assets.xcassets (IconNatal, IconPascoa, IconSextaSanta). O iPhone mostra
    // um aviso próprio ao trocar (não dá para esconder).
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "UauGoIcon") {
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
    // Siri: "Navegar com o UauGo", "Procurar posto no UauGo"... (UauGoIntents.swift)
    if let reg = engineBridge.pluginRegistry.registrar(forPlugin: "UauGoSiri") {
      SiriBridgeIOS.shared.attach(reg.messenger())
    }
  }
}
