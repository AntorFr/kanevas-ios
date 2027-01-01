import Foundation
import UIKit
import WebKit

/// Shared state of the trial: the views, the report, the bridge. Main thread only, except the store's own queue.
final class Hub: NSObject {
    static let shared = Hub()

    let launch: Int
    let started = Date()
    let store = NativeStore()
    weak var gm: WKWebView?
    let players = NSHashTable<WKWebView>.weakObjects()
    var gmHandler: LocalSchemeHandler?
    private var page: [String: Any] = [:]
    private var native: [String: Any] = [:]
    private var events: [[String: Any]] = []
    private var chronicle: [Any] = []

    private override init() {
        let defaults = UserDefaults.standard
        launch = defaults.integer(forKey: "essai.lancement") + 1
        defaults.set(launch, forKey: "essai.lancement")
        super.init()
        native["os"] = UIDevice.current.systemVersion
        native["modele"] = UIDevice.current.model
        let center = NotificationCenter.default
        for (name, label) in [(UIApplication.didEnterBackgroundNotification, "arriere_plan"),
                              (UIApplication.willEnterForegroundNotification, "premier_plan"),
                              (UIApplication.didBecomeActiveNotification, "active"),
                              (UIApplication.willResignActiveNotification, "inactive")] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.event(label) }
        }
    }

    static func flag(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: name) }
    static func value(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }

    var ms: Double { Date().timeIntervalSince(started) * 1000 }

    func event(_ name: String, _ detail: [String: Any] = [:]) {
        var entry = detail
        entry["evenement"] = name
        entry["ms"] = ms.rounded()
        entry["heure"] = Date().timeIntervalSince1970 * 1000
        events.append(entry)
        write()
    }

    func note(_ key: String, _ value: Any) {
        native[key] = value
        write()
    }

    private var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private func write() {
        let report: [String: Any] = [
            "lancement": launch,
            "arguments": Array(ProcessInfo.processInfo.arguments.dropFirst()),
            "natif": native,
            "evenements": events,
            "page": page,
            "requetes": gmHandler?.records.map(\.json) ?? [],
            "taches_arretees": gmHandler?.stoppedTasks ?? 0,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: documents.appendingPathComponent("rapport-\(launch).json"), options: .atomic)
        }
    }

    private func writeChronicle() {
        if let data = try? JSONSerialization.data(withJSONObject: chronicle, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: documents.appendingPathComponent("chronique-\(launch).json"), options: .atomic)
        }
    }

    /// Sends a value to every players' view; the arguments travel as a dictionary, never pasted into JavaScript.
    func pushToPlayers(_ payload: Any) -> Int {
        var count = 0
        for view in players.allObjects {
            count += 1
            view.callAsyncJavaScript("window.__recevoir && window.__recevoir(m)", arguments: ["m": payload],
                                     in: nil, in: .page, completionHandler: nil)
        }
        return count
    }

    func pushToGM(_ payload: Any) {
        gm?.callAsyncJavaScript("window.__depuisJoueurs && window.__depuisJoueurs(m)", arguments: ["m": payload],
                                in: nil, in: .page, completionHandler: nil)
    }
}

/// The bridge of the game master's view (`essai`) and the report-only one of the players' views (`joueurs`).
extension Hub: WKScriptMessageHandlerWithReply {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
            replyHandler(nil, "bad message")
            return
        }
        if message.name == "joueurs" {
            if type == "pret" { event("joueurs_pret", ["ecran": body["ecran"] ?? ""]) }
            pushToGM(body)
            replyHandler(true, nil)
            return
        }
        switch type {
        case "contexte":
            replyHandler(["lancement": launch, "vues_joueurs": players.count, "ms_natif": ms,
                          "heure": Date().timeIntervalSince1970 * 1000,
                          "ecran_externe": UIApplication.shared.connectedScenes.contains { $0.session.role == .windowExternalDisplayNonInteractive },
                          "cadre_principal": message.frameInfo.isMainFrame,
                          "origine": "\(message.frameInfo.securityOrigin.protocol)://\(message.frameInfo.securityOrigin.host)"], nil)
        case "rapport":
            if let point = body["point"] as? String { page[point] = body["donnees"] ?? NSNull() }
            write()
            replyHandler(true, nil)
        case "chronique":
            chronicle.append(body["donnees"] ?? NSNull())
            writeChronicle()
            replyHandler(true, nil)
        case "fin":
            event("fin")
            try? Data("\(launch)".utf8).write(to: documents.appendingPathComponent("fini-\(launch)"))
            replyHandler(true, nil)
        case "joueurs":
            replyHandler(["vues": pushToPlayers(body["charge"] ?? NSNull())], nil)
        case "echo":
            replyHandler(body["charge"], nil)
        default:
            if type.hasPrefix("sql_") || type.hasPrefix("meta_") {
                store.queue.async { [store] in
                    let (reply, error) = store.handle(body)
                    DispatchQueue.main.async { replyHandler(reply, error) }
                }
            } else {
                replyHandler(nil, "unknown message \(type)")
            }
        }
    }
}
