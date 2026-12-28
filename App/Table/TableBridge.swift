import UIKit
import KanevasCore

/// What outlives the table's page: its base, its sound, and the way to speak to it. The page's process may end at any time.
final class TableMode: ObservableObject {
    let base = TableBridge(folder: TableLaunch.baseFolder)
    let sound: TableSound
    private var observers: [NSObjectProtocol] = []

    init() {
        sound = TableSound(media: { [base] in TableLaunch.media($0) ?? base.medium($0)?.url })
        var wasAway = false
        observe(UIApplication.didEnterBackgroundNotification) { _ in wasAway = true }
        // Not at every return to active: the control centre pulled over the page loses it nothing.
        observe(UIApplication.didBecomeActiveNotification) { mode in
            if wasAway { mode.sayResumed() }
            wasAway = false
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Events may have been lost: the page asks again for what it shows.
    func sayResumed() { sound.events.send(BridgeMessage(type: "reprise")) }

    private func observe(_ name: Notification.Name, _ act: @escaping (TableMode) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            if let self { act(self) }
        })
    }
}

/// The local base behind the bridge (AD-table-8). Its messages are answered one at a time, in the order they came, off the
/// main thread: a gesture is on the disk when its answer leaves.
final class TableBridge {
    private let folder: URL
    private let queue = DispatchQueue(label: "kanevas.table.base", qos: .userInitiated)
    /// Opened at the first use, on `queue` only.
    private var store: TableStore?

    init(folder: URL) { self.folder = folder }

    /// Takes the messages of the base and `etat`, and leaves the others to `next`.
    func receiver(orElse next: @escaping BridgeGate.Receiver) -> BridgeGate.Receiver {
        { [self] message, reply in
            if message.type == "etat" { return reply(message.fields.isEmpty ? .success(Self.appState) : .failure(.malformed)) }
            guard TableOrder.messageTypes.contains(message.type) else { return next(message, reply) }
            queue.async {
                let result = self.answer(message)
                DispatchQueue.main.async { reply(result) }
            }
        }
    }

    /// The medium of that print, for the local scheme and the sound. Main thread: it waits for the write under way, if any.
    func medium(_ print: String) -> LocalFile? { queue.sync { try? opened().medium(print) } }

    private func answer(_ message: BridgeMessage) -> Result<JSONValue, BridgeRefusal> {
        do {
            return .success(try opened().answer(TableOrder(message)))
        } catch let refusal as BridgeRefusal {
            return .failure(refusal)
        } catch {
            NSLog("Kanevas table: %@ failed: %@", message.type, "\(error)")
            return .failure(.failed)
        }
    }

    /// Tried again at the next message when it fails. A base that does not open is never replaced: it holds what was played.
    private func opened() throws -> TableStore {
        if let store { return store }
        let opened = try TableStore(folder: folder)
        #if DEBUG
        try TableLaunch.seed(opened)
        #endif
        store = opened
        return opened
    }

    /// What the page asks when it opens. No second screen, no token and no server yet: each comes with the slice that brings it.
    private static var appState: JSONValue {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return .object(["app": .string(String(version.prefix(32))), "appareil": .string(String(UIDevice.current.name.prefix(60))),
                        "ecran": .object(["branche": .bool(false), "largeur": .null, "hauteur": .null]),
                        "reseau": .bool(false), "jeton": .bool(false), "univers": .null])
    }
}
