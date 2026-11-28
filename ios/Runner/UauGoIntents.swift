// ============================================================================
// UauGoIntents.swift — Siri (iPhone e CarPlay)
//
// O que faz: Ensina frases à Siri, sem o usuário configurar nada:
//   "Navegar com o UauGo" (pergunta para onde), "Ir para casa com o UauGo",
//   "Procurar posto no UauGo", "Marcar radar no UauGo", "Quanto falta no
//   UauGo". O pedido vai ao Dart (lib/services/siri_service.dart, canal
//   "uaugo/siri"), que faz como o comando de voz "UauGo, ...". "Quanto falta"
//   é respondido aqui, com o estado que o app manda ao modo carro.
// Onde mexer: Frases em português/espanhol: pt-BR.lproj e es.lproj
//   (AppShortcuts.strings = frases; Localizable.strings = nomes e opções).
// ============================================================================

import AppIntents
import Flutter
import Foundation

/// Canal com o Dart. Pedido que chega antes do Flutter subir fica guardado
/// e o Dart busca ao iniciar ("initial").
final class SiriBridgeIOS {
  static let shared = SiriBridgeIOS()

  private var channel: FlutterMethodChannel?
  private var pending: [String] = []

  /// O app (Flutter) está rodando, mesmo em segundo plano navegando.
  var attached: Bool { channel != nil }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "uaugo/siri", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      if call.method == "initial" {
        result(self?.pending ?? [])
        self?.pending = []
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  func send(_ action: String) {
    DispatchQueue.main.async {
      if let ch = self.channel {
        ch.invokeMethod("action", arguments: action)
      } else {
        self.pending.append(action)
      }
    }
  }
}

/// Respostas faladas no idioma do app (o mesmo do modo carro) ou do iPhone.
enum SiriText {
  static var lang: String {
    if let l = CarBridgeIOS.shared.last["lang"] as? String { return l }
    let p = Locale.preferredLanguages.first ?? "pt"
    if p.hasPrefix("es") { return "es" }
    if p.hasPrefix("en") { return "en" }
    return "pt"
  }

  static func t(_ pt: String, _ es: String, _ en: String) -> String {
    switch lang {
    case "es": return es
    case "en": return en
    default: return pt
    }
  }

  @available(iOS 16.0, *)
  static func dialog(_ pt: String, _ es: String, _ en: String) -> IntentDialog {
    IntentDialog(LocalizedStringResource(stringLiteral: t(pt, es, en)))
  }
}

// MARK: - Navegar

@available(iOS 16.0, *)
struct NavigateIntent: AppIntent {
  static var title: LocalizedStringResource = "Navigate with UauGo"
  static var description = IntentDescription("Opens the route to a place in UauGo.")
  static var openAppWhenRun: Bool = true

  @Parameter(title: "Destination", requestValueDialog: IntentDialog("Where to?"))
  var destination: String

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    SiriBridgeIOS.shared.send("navigate:\(destination)")
    return .result(dialog: SiriText.dialog(
      "Procurando \(destination) no UauGo.",
      "Buscando \(destination) en UauGo.",
      "Looking for \(destination) in UauGo."))
  }
}

@available(iOS 16.0, *)
struct GoHomeIntent: AppIntent {
  static var title: LocalizedStringResource = "Go home with UauGo"
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    SiriBridgeIOS.shared.send("saved:casa")
    return .result()
  }
}

@available(iOS 16.0, *)
struct GoToWorkIntent: AppIntent {
  static var title: LocalizedStringResource = "Go to work with UauGo"
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    SiriBridgeIOS.shared.send("saved:trabalho")
    return .result()
  }
}

// MARK: - Procurar no caminho

/// Os mesmos tipos do "UauGo, procurar ..." (lib/logic/find_places.dart).
@available(iOS 16.0, *)
enum FindKind: String, AppEnum {
  case fuel, food, snack, cafe, bakery, lodging, mechanic, tire, pharmacy, hospital, atm, market

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Place type"
  static var caseDisplayRepresentations: [FindKind: DisplayRepresentation] = [
    .fuel: "gas station",
    .food: "restaurant",
    .snack: "snack bar",
    .cafe: "coffee",
    .bakery: "bakery",
    .lodging: "hotel",
    .mechanic: "mechanic",
    .tire: "tire repair",
    .pharmacy: "pharmacy",
    .hospital: "hospital",
    .atm: "ATM",
    .market: "supermarket",
  ]
}

@available(iOS 16.0, *)
struct FindIntent: AppIntent {
  static var title: LocalizedStringResource = "Search on the way in UauGo"
  static var description = IntentDescription("Finds a place ahead on the route (or nearby).")
  // Navegando, o app já está rodando: procura sem abrir (CarPlay, celular
  // bloqueado no suporte). Fechado, abre o "Para onde?" com os mais perto.
  static var openAppWhenRun: Bool = false

  @Parameter(title: "Place type")
  var kind: FindKind

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard SiriBridgeIOS.shared.attached else {
      return .result(dialog: SiriText.dialog(
        "Abra o UauGo e peça de novo.",
        "Abre UauGo y pídelo de nuevo.",
        "Open UauGo and ask again."))
    }
    SiriBridgeIOS.shared.send("find:\(kind.rawValue)")
    return .result(dialog: SiriText.dialog("Procurando.", "Buscando.", "Searching."))
  }
}

// MARK: - Marcar alerta

/// Os mesmos alertas do app (HazardType, lib/models/hazard.dart).
@available(iOS 16.0, *)
enum AlertKind: String, AppEnum {
  case radar, police, pothole, accident, animal, oil, roadworks, danger, kite, risk

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Alert"
  static var caseDisplayRepresentations: [AlertKind: DisplayRepresentation] = [
    .radar: "speed camera",
    .police: "police",
    .pothole: "pothole",
    .accident: "accident",
    .animal: "animal",
    .oil: "oil",
    .roadworks: "roadworks",
    .danger: "road hazard",
    .kite: "kites",
    .risk: "risk area",
  ]
}

@available(iOS 16.0, *)
struct AlertIntent: AppIntent {
  static var title: LocalizedStringResource = "Report an alert in UauGo"
  static var description = IntentDescription("Reports an alert where you are, for everyone on the road.")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "Alert")
  var kind: AlertKind

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    guard SiriBridgeIOS.shared.attached else {
      return .result(dialog: SiriText.dialog(
        "Abra o mapa no UauGo para marcar alertas.",
        "Abre el mapa en UauGo para marcar alertas.",
        "Open the map in UauGo to report alerts."))
    }
    // O app confirma falando ("Alerta de radar móvel enviado").
    SiriBridgeIOS.shared.send("alert:\(kind.rawValue)")
    return .result(dialog: SiriText.dialog("Certo.", "Listo.", "OK."))
  }
}

// MARK: - Quanto falta

@available(iOS 16.0, *)
struct TripStatusIntent: AppIntent {
  static var title: LocalizedStringResource = "How far to go in UauGo"
  static var description = IntentDescription("Says the distance and the time left on the route.")
  static var openAppWhenRun: Bool = false

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let m = CarBridgeIOS.shared.last
    let rem = (m["remainingM"] as? NSNumber)?.doubleValue ?? 0
    guard SiriBridgeIOS.shared.attached, rem > 0 else {
      return .result(dialog: SiriText.dialog(
        "Não há rota aberta no UauGo.",
        "No hay ruta abierta en UauGo.",
        "There is no route open in UauGo."))
    }
    let km = rem / 1000
    let dist = km >= 10 ? String(format: "%.0f km", km)
      : km >= 1 ? String(format: "%.1f km", km).replacingOccurrences(
          of: ".", with: SiriText.lang == "en" ? "." : ",")
      : String(format: "%.0f m", rem)
    let etaMs = (m["eta"] as? NSNumber)?.doubleValue ?? 0
    guard etaMs > 0 else {
      return .result(dialog: SiriText.dialog(
        "Faltam \(dist).", "Faltan \(dist).", "\(dist) to go."))
    }
    let eta = Date(timeIntervalSince1970: etaMs / 1000)
    let mins = max(1, Int((eta.timeIntervalSinceNow / 60).rounded()))
    let time = mins >= 60 ? "\(mins / 60) h \(mins % 60) min" : "\(mins) min"
    let f = DateFormatter()
    f.dateFormat = SiriText.lang == "en" ? "h:mm a" : "HH:mm"
    let at = f.string(from: eta)
    return .result(dialog: SiriText.dialog(
      "Faltam \(dist), cerca de \(time). Chegada às \(at).",
      "Faltan \(dist), unos \(time). Llegada a las \(at).",
      "\(dist) to go, about \(time). Arriving at \(at)."))
  }
}

// MARK: - Frases da Siri

/// Frases prontas (aparecem também no app Atalhos). Toda frase precisa do
/// nome do app; as traduções ficam em <idioma>.lproj/AppShortcuts.strings.
@available(iOS 16.0, *)
struct UauGoShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: NavigateIntent(), phrases: [
      "Navigate with \(.applicationName)",
      "Start a route in \(.applicationName)",
    ])
    AppShortcut(intent: GoHomeIntent(), phrases: [
      "Go home with \(.applicationName)",
      "Take me home with \(.applicationName)",
    ])
    AppShortcut(intent: GoToWorkIntent(), phrases: [
      "Go to work with \(.applicationName)",
    ])
    AppShortcut(intent: FindIntent(), phrases: [
      "Search for \(\.$kind) in \(.applicationName)",
      "Find \(\.$kind) in \(.applicationName)",
    ])
    AppShortcut(intent: AlertIntent(), phrases: [
      "Report \(\.$kind) in \(.applicationName)",
      "Mark \(\.$kind) in \(.applicationName)",
    ])
    AppShortcut(intent: TripStatusIntent(), phrases: [
      "How far to go in \(.applicationName)",
      "How much longer in \(.applicationName)",
    ])
  }
}
