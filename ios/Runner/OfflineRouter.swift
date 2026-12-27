import Flutter
import Foundation

/// Canal "uaugo/offline_route": rota calculada no iPhone, SÓ sem internet
/// (quem decide é o Dart: services/offline_route_service.dart). Igual ao
/// OfflineRouter.kt. Um motor por app (celular e CarPlay usam o mesmo).
final class OfflineRouterIOS {
  static let shared = OfflineRouterIOS()
  private let queue = DispatchQueue(label: "uaugo.offline.route", qos: .userInitiated)
  private var actor: OfflineActor?
  private var actorConfig: String?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "uaugo/offline_route", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "route":
        guard let config = args?["config"] as? String, let request = args?["request"] as? String else {
          return result(FlutterError(code: "args", message: "config/request", details: nil))
        }
        self.queue.async {
          if self.actorConfig != config {
            self.actor = nil
            self.actor = OfflineActor(configPath: config)
            self.actorConfig = self.actor == nil ? nil : config
          }
          let r = self.actor?.route(request)
          DispatchQueue.main.async {
            result(r ?? FlutterError(code: "motor", message: "sem resposta", details: nil))
          }
        }
      case "close":
        self.queue.async {
          self.actor = nil
          self.actorConfig = nil
          DispatchQueue.main.async { result(nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
