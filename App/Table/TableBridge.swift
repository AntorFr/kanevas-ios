import Network
import UIKit
import KanevasCore

/// What outlives the table's page: its base, its sound, the players' screen, and the way to speak to it. The page's process
/// may end at any time.
final class TableMode: ObservableObject {
    let base: TableBridge
    let sound: TableSound
    let players: PlayerScreen
    /// Nil when the app was built without the address of a site.
    private let sync: SyncClient?
    /// The site this app speaks to.
    let address: URL?
    /// The site refused the account: the game master is asked to sign in.
    @Published var signIn: SignIn?
    private var hasPlayers = false
    private var observers: [NSObjectProtocol] = []

    @MainActor init(universe: Int64?, players: PlayerScreen = .shared) {
        var client: SyncClient?
        let base = TableBridge(folder: TableLaunch.baseFolder, screen: { .object(players.state) }, server: { await client?.state() })
        self.base = base
        self.players = players
        sound = TableSound(media: { TableLaunch.media($0) ?? base.medium($0)?.url })
        if let site = EmbeddedSite.folder() {
            hasPlayers = players.open(site: site, media: base.medium) { [events = sound.events] in events.send($0) }
        }
        address = BaseURL.resolve(arguments: ProcessInfo.processInfo.arguments, infoDictionary: Bundle.main.infoDictionary)
        var onRefusal: (SignIn) -> Void = { _ in }
        if let site = address {
            let network = NetworkWatch()
            client = SyncClient(means: .init(site: site, cookies: SiteDoor.webCookies, universe: { universe }, device: DeviceName.own,
                                             hasNetwork: { network.isThere }, holdAwake: Self.holdAwake, onRefusal: { onRefusal($0) }),
                                base: base, send: { [events = sound.events] in events.send($0) })
        }
        sync = client
        onRefusal = { [weak self] in self?.signIn = $0 }
        // A game master who reads or listens touches nothing for minutes.
        UIApplication.shared.isIdleTimerDisabled = true
        var wasAway = false
        observe(UIApplication.didEnterBackgroundNotification) { _ in wasAway = true }
        // Not at every return to active: the control centre pulled over the page loses it nothing.
        observe(UIApplication.didBecomeActiveNotification) { mode in
            if wasAway { mode.sayResumed() }
            wasAway = false
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        sync?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        if hasPlayers { players.close() }
    }

    @MainActor func isBack(for signIn: SignIn) async -> Bool { await sync?.isBack(in: signIn.universe) ?? false }

    @MainActor func signedIn() { sync?.signedIn() }

    /// Takes the messages of the table, and leaves the others to `next`.
    func receiver(orElse next: @escaping BridgeGate.Receiver) -> BridgeGate.Receiver {
        sound.receiver(orElse: players.receiver(orElse: base.receiver(orElse: { [sync] message, reply in
            guard let sync, SyncOrder.messageTypes.contains(message.type) else { return next(message, reply) }
            sync.take(message, reply)
        })))
    }

    /// The iPad put away in the middle of a gesture: the system gives it some time to end.
    private static func holdAwake() -> () -> Void {
        var task = UIBackgroundTaskIdentifier.invalid
        let giveBack = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "kanevas.table.sync", expirationHandler: giveBack)
        return giveBack
    }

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
final class TableBridge: TableBase, @unchecked Sendable {
    private let folder: URL
    private let screen: () -> JSONValue
    private let server: @MainActor () async -> [String: JSONValue]?
    private let queue = DispatchQueue(label: "kanevas.table.base", qos: .userInitiated)
    /// Opened at the first use, on `queue` only.
    private var store: TableStore?

    /// - Parameters:
    ///   - screen: what `etat` says of the second screen; called on the main thread.
    ///   - server: what it says of the server.
    init(folder: URL, screen: @escaping () -> JSONValue, server: @escaping @MainActor () async -> [String: JSONValue]?) {
        self.folder = folder
        self.screen = screen
        self.server = server
    }

    /// Takes the messages of the base and `etat`, and leaves the others to `next`.
    func receiver(orElse next: @escaping BridgeGate.Receiver) -> BridgeGate.Receiver {
        { [self] message, reply in
            if message.type == "etat" {
                guard message.fields.isEmpty else { return reply(.failure(.malformed)) }
                Task { @MainActor in reply(.success(await self.appState())) }
                return
            }
            guard TableOrder.messageTypes.contains(message.type) else { return next(message, reply) }
            queue.async {
                let result = self.answer(message)
                DispatchQueue.main.async { reply(result) }
            }
        }
    }

    /// The medium of that print, for the local scheme and the sound. Main thread: it waits for the write under way, if any.
    func medium(_ print: String) -> LocalFile? { queue.sync { try? opened().medium(print) } }

    func use<Result>(_ work: @escaping (TableStore) throws -> Result) async throws -> Result {
        try await withCheckedThrowingContinuation { next in
            queue.async { next.resume(with: Swift.Result { try work(self.opened()) }) }
        }
    }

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

    /// What the page asks when it opens. « jeton », the word of the bridge, says that there is a universe to ask for.
    @MainActor private func appState() async -> JSONValue {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let server = await server() ?? ["reseau": .bool(false), "jeton": .bool(false), "univers": .null]
        return .object(server.merging(["app": .string(String(version.prefix(32))), "appareil": .string(DeviceName.own),
                                       "ecran": screen()]) { $1 })
    }
}

/// The name a lease carries. Since iPadOS 16 every iPad is told « iPad » and nothing more: two of them must not take each
/// other's lease for theirs, so four characters drawn once follow it.
enum DeviceName {
    static let own: String = {
        let key = "table.appareil"
        if let known = UserDefaults.standard.string(forKey: key) { return known }
        let mark = String((0..<4).map { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".randomElement()! })
        let name = "\(UIDevice.current.name.prefix(50)) \(mark)"
        UserDefaults.standard.set(name, forKey: key)
        return name
    }()
}

/// Whether the iPad has any network. At a table without one, nothing waits for a server.
final class NetworkWatch {
    private let monitor = NWPathMonitor()
    /// True until the system says otherwise. Main thread only.
    private(set) var isThere = true

    init() {
        monitor.pathUpdateHandler = { [weak self] in self?.isThere = $0.status != .unsatisfied }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}
