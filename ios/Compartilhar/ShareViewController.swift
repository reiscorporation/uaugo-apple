// ============================================================================
// ShareViewController.swift — "Compartilhar → UauGo" no iPhone (23/12)
//
// O que faz: Recebe o endereço ou link de mapa compartilhado por outro app
//   (Mapas, Google Maps, WhatsApp, Safari...) e abre o UauGo com ele, pelo
//   link "uaugo://abrir?t=TEXTO". Não guarda nem envia nada.
// Quem recebe: SharedPlaceBridgeIOS (AppDelegate.swift) → canal
//   "uaugo/shared_place", o mesmo do Android (lib/logic/shared_place.dart).
// Onde mexer: O que o menu aceita: NSExtensionActivationRule no Info.plist.
// ============================================================================

import UIKit
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: UIViewController {
  private var started = false

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard !started else { return }
    started = true
    collect { [weak self] text in self?.openApp(text) }
  }

  /// Junta o nome (se vier) e o link ou o endereço escrito.
  private func collect(_ done: @escaping (String) -> Void) {
    let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
    var texts = items.compactMap { $0.attributedContentText?.string }
    var link: String?
    let group = DispatchGroup()
    for p in items.flatMap({ $0.attachments ?? [] }) {
      if p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
        group.enter()
        p.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { data, _ in
          let u = (data as? URL) ?? (data as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
          DispatchQueue.main.async {
            if link == nil, let u = u, !u.isFileURL { link = u.absoluteString }
            group.leave()
          }
        }
      } else if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
        group.enter()
        p.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
          let s = (data as? String) ?? (data as? Data).flatMap { String(data: $0, encoding: .utf8) }
          DispatchQueue.main.async {
            if let s = s { texts.append(s) }
            group.leave()
          }
        }
      }
    }
    group.notify(queue: .main) {
      var out: [String] = []
      for t in texts.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
      where !t.isEmpty && !out.contains(t) { out.append(t) }
      if let l = link, !out.contains(where: { $0.contains(l) }) { out.append(l) }
      done(String(out.joined(separator: "\n").prefix(2000)))
    }
  }

  private func openApp(_ text: String) {
    var c = URLComponents()
    c.scheme = "uaugo"
    c.host = "abrir"
    c.queryItems = [URLQueryItem(name: "t", value: text)]
    guard !text.isEmpty, let url = c.url else { return fail() }
    // A extensão não tem UIApplication.shared: acha o app pela cadeia de
    // respostas da tela (o jeito que funciona do iOS 15 em diante).
    var r: UIResponder? = self
    while let cur = r {
      if let app = cur as? UIApplication {
        app.open(url, options: [:]) { [weak self] ok in
          if ok { self?.finish() } else { self?.fail() }
        }
        return
      }
      r = cur.next
    }
    fail()
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
  }

  private func fail() {
    let lang = Locale.preferredLanguages.first ?? "en"
    let msg = lang.hasPrefix("pt") ? "Não consegui abrir o UauGo com este endereço."
      : lang.hasPrefix("es") ? "No pude abrir UauGo con esta dirección."
      : "Could not open UauGo with this address."
    let a = UIAlertController(title: "UauGo", message: msg, preferredStyle: .alert)
    a.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.finish() })
    present(a, animated: true)
  }
}
