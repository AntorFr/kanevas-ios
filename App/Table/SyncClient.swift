import Foundation
import KanevasCore

/// The base, as the synchronisation uses it: one thread, shared with the messages of the page.
protocol TableBase: AnyObject {
    func use<Result>(_ work: @escaping (TableStore) throws -> Result) async throws -> Result
}

/// Why the game master has to sign in before the table speaks to the site again.
struct SignIn: Equatable {
    let universe: Int64
    /// Nobody is signed in; otherwise the account is not the game master's.
    let isSignedOut: Bool
    /// What was played was on its way.
    let isUpload: Bool
}

/// Brings a session down, takes its lease, sends back what was played (AD-table-10). The page asks and is told the steps by the
/// event `progression`; it never sees the server nor the cookies. Nothing here reads a game: packages, entries and states pass
/// as the texts they are.
///
/// Whatever stops a gesture, asking for it again goes on from there: what came down is kept, an entry is sent until the server
/// says it holds it, and a lease whose answer was lost is found again.
@MainActor
final class SyncClient {
    /// Where the app speaks to, and what it needs of the device.
    struct Means {
        let site: URL
        var session = SiteDoor.newSession()
        /// The session of the account signed in on the site, read at each request.
        let cookies: SiteDoor.Cookies
        /// The universe whose sessions the list offers, if the game master opened the table from one.
        let universe: () -> Int64?
        /// The name of this device, the one its leases carry. No other device may have it.
        let device: String
        /// Whether the device has any network at all; the site is asked next.
        var hasNetwork: () -> Bool = { true }
        /// Asks the system for time while a gesture runs; returns what gives it back.
        var holdAwake: () -> () -> Void = { {} }
        var freeSpace: () -> Int64? = {
            (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        }
        /// Told when the site refused the account: it is signed out, or is not the game master's.
        var onRefusal: (SignIn) -> Void = { _ in }
    }

    typealias Reply = (Result<JSONValue, BridgeRefusal>) -> Void

    private let means: Means
    private let base: TableBase
    private let send: (BridgeMessage) -> Void
    private var running: Task<Void, Never>?
    /// The gesture the site refused for want of the right account, to do again once it is there.
    private var refused: SyncOrder?
    private var saidOfList = false
    /// The site did not answer, and when it was asked: the page asks often, and waiting each time would hold its screens.
    private var silentSince: Date?

    /// - Parameter send: hands an event to the page.
    init(means: Means, base: TableBase, send: @escaping (BridgeMessage) -> Void) {
        self.means = means
        self.base = base
        self.send = send
    }

    /// The table closes: the gesture under way stops where it is.
    nonisolated func stop() { Task { @MainActor in running?.cancel() } }

    // MARK: What the page asks

    /// The part of `etat` that speaks of the server.
    func state() async -> [String: JSONValue] {
        let universe = await universe()
        return ["reseau": .bool(await reachesSite()), "jeton": .bool(universe != nil), "univers": universe.map(JSONValue.integer) ?? .null]
    }

    /// The one the table was opened from; else the one of the last session brought down.
    private func universe() async -> Int64? {
        if let universe = means.universe() { return universe }
        return try? await base.use { try $0.sessions().first?.universe }
    }

    /// Whether the account signed in now is the one the refused gesture needs.
    func isBack(in universe: Int64) async -> Bool {
        await Standing.ask(door, universe: String(universe)) == .master(universe: universe)
    }

    /// The right account is back: what was refused is done again, and the page reads the list of the site again.
    func signedIn() {
        let order = refused
        refused = nil
        saidOfList = false
        send(BridgeMessage(type: "reprise"))
        guard let order else { return }
        Task { _ = try? await answer(order) }
    }

    private var door: SiteDoor { SiteDoor(site: means.site, session: means.session, cookies: means.cookies) }

    /// Answers a message of `SyncOrder.messageTypes`, once.
    nonisolated func take(_ message: BridgeMessage, _ reply: @escaping Reply) {
        Task { @MainActor in
            do {
                reply(.success(try await answer(SyncOrder(message))))
            } catch let refusal as BridgeRefusal {
                reply(.failure(refusal))
            } catch let refusal as SyncRefusal {
                reply(.failure(BridgeRefusal(rawValue: refusal.code) ?? .failed))
            } catch {
                NSLog("Kanevas table: %@ failed: %@", message.type, "\(error)")
                reply(.failure(.failed))
            }
        }
    }

    private func answer(_ order: SyncOrder) async throws -> JSONValue {
        if case .upload(let party, _) = order { _ = try await base.use { try $0.party(party) } }
        guard means.hasNetwork() else { throw BridgeRefusal.offline }
        let door = door
        switch order {
        case .serverSessions(let universe, let cursor):
            do {
                let page = try await door.call(Self.sessions(universe), query: cursor.map { [URLQueryItem(name: "curseur", value: $0)] } ?? [])
                return .object(["reponse": .string(String(decoding: page, as: UTF8.self))])
            } catch {
                await tell(error, about: order, universe)
                throw error
            }
        case .download(let universe, let session):
            return try begin(order, .init(name: "descendre", step: .package)) { try await self.download(universe, session, door, $0) }
        case .takeAway(let universe, let session, let modules):
            return try begin(order, .init(name: "emporter", step: .package)) {
                try await self.takeAway(universe, session, modules, door, $0)
            }
        case .upload(let party, let end):
            return try begin(order, .init(name: "remonter", step: .sending)) { try await self.upload(party, end: end, door, $0) }
        }
    }

    // MARK: A gesture and its steps

    private enum Step: String {
        case package = "paquet", lease = "bail", media = "medias", check = "verification", sending = "envoi"
    }

    /// What the page is told of one gesture.
    private final class Gesture {
        let follow = String((0..<8).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let name: String
        var step: Step
        var done: Int64 = 0
        var total: Int64 = 0
        /// The package on the device this gesture is about, once it is filed.
        var fingerprint: String?
        var lastSaid = Date.distantPast

        init(name: String, step: Step) {
            self.name = name
            self.step = step
        }

        func event(refusal: String? = nil, answer: String? = nil, ended: Bool = false) -> BridgeMessage {
            BridgeMessage(type: "progression", fields: [
                "suivi": .string(follow), "geste": .string(name), "etape": .string(step.rawValue), "fait": .integer(done),
                "total": .integer(total), "fini": .bool(ended), "refus": refusal.map(JSONValue.string) ?? .null,
                "reponse": answer.map(JSONValue.string) ?? .null, "empreinte": ended ? fingerprint.map(JSONValue.string) ?? .null : .null,
            ])
        }
    }

    /// Accepts a gesture, which then runs by itself. One at a time. `work` returns what the server answered last.
    private func begin(_ order: SyncOrder, _ gesture: Gesture, _ work: @escaping (Gesture) async throws -> String?) throws -> JSONValue {
        guard running == nil else { throw BridgeRefusal.busy }
        refused = nil
        let giveBack = means.holdAwake()
        running = Task {
            // The page reads the name of the gesture before its first event.
            await Task.yield()
            var last: BridgeMessage
            do {
                say(gesture)
                guard await reachesSite(again: true) else { throw SyncRefusal(.offline) }
                last = gesture.event(answer: try await work(gesture), ended: true)
            } catch {
                last = gesture.event(refusal: Self.code(of: error, in: gesture.name), ended: true)
                if let universe = try? await universe(of: order) { await tell(error, about: order, universe) }
            }
            running = nil
            giveBack()
            send(last)
        }
        return .object(["suivi": .string(gesture.follow)])
    }

    /// A refusal for want of the right account is the app's to say: the page has no way to sign in.
    private func tell(_ error: Error, about order: SyncOrder, _ universe: Int64) async {
        guard let refusal = error as? SyncRefusal, refusal.code == BridgeRefusal.tokenRefused.rawValue else { return }
        if !refusal.isSignedOut {
            // A session gone from the site answers as one out of reach: signing in again would bring nothing.
            guard await Standing.ask(door, universe: String(universe)) == .other else { return }
        }
        var isUpload = false
        if case .upload = order { isUpload = true }
        if case .serverSessions = order {
            // The page reads the list at every return: said once, the game master may want to play and nothing else.
            guard !saidOfList else { return }
            saidOfList = true
        } else {
            refused = order
        }
        means.onRefusal(SignIn(universe: universe, isSignedOut: refusal.isSignedOut, isUpload: isUpload))
    }

    private func universe(of order: SyncOrder) async throws -> Int64 {
        switch order {
        case .serverSessions(let universe, _), .download(let universe, _), .takeAway(let universe, _, _): return universe
        case .upload(let party, _): return try await base.use { try $0.party(party).universe }
        }
    }

    private func say(_ gesture: Gesture, step: Step? = nil, done: Int64 = 0, total: Int64 = 0) {
        (gesture.done, gesture.total) = (done, total)
        // Four times a second at most, but for a new step.
        if step == nil, Date().timeIntervalSince(gesture.lastSaid) < 0.25 { return }
        if let step { gesture.step = step }
        gesture.lastSaid = Date()
        send(gesture.event())
    }

    private static func code(of error: Error, in gesture: String) -> String {
        switch error {
        case let refusal as SyncRefusal: return refusal.code
        case let refusal as BridgeRefusal: return refusal.rawValue
        case PackageManifest.Refusal.unknownFormat: return "format_inconnu"
        case CocoaError.fileWriteOutOfSpace: return "place_insuffisante"
        default:
            NSLog("Kanevas table: %@ failed: %@", gesture, "\(error)")
            return BridgeRefusal.failed.rawValue
        }
    }

    private func reachesSite(again: Bool = false) async -> Bool {
        guard means.hasNetwork() else { return false }
        if !again, let silentSince, Date().timeIntervalSince(silentSince) < 10 { return false }
        let answers = await SiteDoor.answers(at: means.site, session: means.session)
        silentSince = answers ? nil : Date()
        return answers
    }

    // MARK: Down

    private func download(_ universe: Int64, _ session: String, _ door: SiteDoor, _ gesture: Gesture) async throws -> String? {
        // A session this device plays has its package, and only that one counts until the lease is over: what is brought down
        // is what it lacks. Another package beside it would be of no use, and would look like the game under way.
        let held = try await base.use { try $0.held(universe: universe, session: session)?.fingerprint }
        let fingerprint: String
        if let held { fingerprint = held } else { fingerprint = try await fetchPackage(universe, session, door).fingerprint }
        gesture.fingerprint = fingerprint
        try await fetchMedia(of: fingerprint, door, gesture)
        return nil
    }

    private func takeAway(_ universe: Int64, _ session: String, _ modules: [SyncOrder.Module], _ door: SiteDoor,
                          _ gesture: Gesture) async throws -> String? {
        let (fingerprint, lease) = try await lease(universe, session, modules, door, gesture)
        gesture.fingerprint = fingerprint
        try await fetchMedia(of: fingerprint, door, gesture)
        return lease
    }

    /// The lease of a session and the package it is on: the one this device holds, the one whose answer was lost, or a new one.
    private func lease(_ universe: Int64, _ session: String, _ modules: [SyncOrder.Module], _ door: SiteDoor,
                       _ gesture: Gesture) async throws -> (fingerprint: String, lease: String) {
        let held = try await base.use { store in
            try store.held(universe: universe, session: session).map { (copy: $0, party: try $0.party.map(store.party)) }
        }
        if let held, let lease = held.copy.lease {
            guard held.party?.lease != .endAsked else { throw BridgeRefusal.lockedParty }
            return (held.copy.fingerprint, lease)
        }
        if let found = try await lostLease(universe, session, door) { return found }

        struct Demand: Encodable { let empreinte: String; let appareil: String; let modules: [SyncOrder.Module] }
        var again = true
        while true {
            let package = try await fetchPackage(universe, session, door)
            gesture.fingerprint = package.fingerprint
            say(gesture, step: .lease)
            // Filed before it is asked: the upload must name the very package the lease was taken on.
            try await base.use { try $0.note(leaseAskedOn: package.fingerprint, universe: universe, session: session) }
            do {
                let demand = Demand(empreinte: package.fingerprint, appareil: means.device, modules: modules)
                let answer = try await door.call(Self.session(universe, session) + "/bail", "POST", body: JSONEncoder().encode(demand))
                let lease = String(decoding: answer, as: UTF8.self)
                try await base.use { try $0.file(lease: lease, of: package.fingerprint) }
                return (package.fingerprint, lease)
            } catch let refusal as SyncRefusal where refusal.certain {
                try await base.use { try $0.note(leaseAskedOn: nil, universe: universe, session: session) }
                guard refusal.code == "paquet_perime", again else { throw refusal }
                // The session changed on the site between the two requests: once more, then the game master is told.
                again = false
                if package.isNew { try? await base.use { try $0.remove(package: package.fingerprint) } }
                gesture.fingerprint = nil
                say(gesture, step: .package)
            }
        }
    }

    /// A lease was asked and its answer never came: the server says whether it was given.
    private func lostLease(_ universe: Int64, _ session: String, _ door: SiteDoor) async throws -> (fingerprint: String, lease: String)? {
        guard let asked = try await base.use({ try $0.leaseAsked(universe: universe, session: session) }) else { return nil }
        struct Said: Decodable { let bail: Lease? }
        let answer = try await door.call(Self.session(universe, session))
        guard let lease = try JSONDecoder().decode(Said.self, from: answer).bail, lease.isActive, lease.appareil == means.device,
              case .object(let fields)? = JSONValue(try JSONSerialization.jsonObject(with: answer)), let whole = fields["bail"] else {
            try await base.use { try $0.note(leaseAskedOn: nil, universe: universe, session: session) }
            return nil
        }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: whole.foundation, options: [.sortedKeys, .withoutEscapingSlashes]),
                          as: UTF8.self)
        try await base.use { try $0.file(lease: text, of: asked) }
        return (asked, text)
    }

    private func fetchPackage(_ universe: Int64, _ session: String, _ door: SiteDoor) async throws -> (fingerprint: String, isNew: Bool) {
        let data = try await door.call(Self.session(universe, session) + "/paquet", timeout: 120)
        // Its format is judged before anything else comes down.
        let manifest = try PackageManifest(json: data)
        return try await base.use { store in
            let isNew = try !store.sessions().contains { $0.fingerprint == manifest.fingerprint }
            try store.file(package: String(decoding: data, as: UTF8.self), universe: universe, at: Date())
            return (manifest.fingerprint, isNew)
        }
    }

    /// Brings down the media the device lacks, one by one: each is kept as soon as it is whole.
    private func fetchMedia(of fingerprint: String, _ door: SiteDoor, _ gesture: Gesture) async throws {
        let (media, missing) = try await base.use { store in
            (try PackageManifest(json: Data(store.package(fingerprint).utf8)).media, Set(try store.missingMedia(of: fingerprint)))
        }
        let wanted = media.filter { missing.contains($0.sha256) }
        let size = { (some: [PackageManifest.Medium]) in some.reduce(Int64(0)) { $0 + Int64($1.size) } }
        let total = size(media)
        var done = total - size(wanted)
        say(gesture, step: .media, done: done, total: total)
        if !wanted.isEmpty, let free = means.freeSpace(), free < size(wanted) { throw SyncRefusal("place_insuffisante") }
        for medium in wanted {
            do {
                let before = done
                let file = try await door.download(SiteDoor.address(ofMedium: medium.address)) { received in
                    Task { @MainActor in
                        guard gesture.step == .media, before + received > gesture.done else { return }
                        self.say(gesture, done: before + min(received, Int64(medium.size)), total: total)
                    }
                }
                defer { try? FileManager.default.removeItem(at: file) }
                try await base.use { try $0.keep(mediumAt: file, as: medium.sha256) }
            } catch let refusal as SyncRefusal where refusal.code == BridgeRefusal.missingMedium.rawValue {
                // Gone from the server: the others still come, and the check says that one is missing.
            } catch CocoaError.fileReadCorruptFile {
                // Not the bytes the package names: the same.
            }
            done += Int64(medium.size)
            say(gesture, done: done, total: total)
        }
        say(gesture, step: .check)
        guard try await base.use({ try $0.missingMedia(of: fingerprint).isEmpty }) else { throw BridgeRefusal.missingMedium }
    }

    // MARK: Up

    /// Sends what the server lacks. With `end` the party is locked first, so that nothing is played under a lease the server may
    /// have taken back; it is unlocked only when the end surely never reached the server.
    private func upload(_ key: String, end: Bool, _ door: SiteDoor, _ gesture: Gesture) async throws -> String? {
        let start = try await base.use { try $0.party(key) }
        // An end already asked is asked again: the server may hold it.
        let ends = (end || start.lease == .endAsked) && !start.lease.isOver
        let locksHere = ends && start.lease == .active
        if locksHere { try await base.use { try $0.follow(key, lease: .endAsked) } }
        var endMayBeThere = !locksHere
        do {
            say(gesture, step: .sending, done: 0, total: start.toUpload)
            var reached: Int64 = -1
            while true {
                let (party, slice) = try await base.use { store in
                    let party = try store.party(key)
                    return (party, UploadSlice(of: party, waiting: try store.waiting(of: key, limit: .max), marks: try store.marks(of: key),
                                               states: ends ? try store.states(of: key) : nil))
                }
                if slice.fin { endMayBeThere = true }
                let answer: Data
                do {
                    answer = try await door.call(Self.session(party.universe, party.session) + "/remontee", "PUT",
                                                 body: JSONEncoder().encode(slice), timeout: 180)
                } catch let refusal as SyncRefusal where refusal.certain && locksHere {
                    endMayBeThere = false
                    throw refusal
                }
                let held = try JSONDecoder().decode(UploadAnswer.self, from: answer).dernier_n
                // The server takes nothing any more: better to stop and say it than to send the same slice for ever.
                guard slice.last == nil || held > reached else { throw SyncRefusal(.failed, certain: false) }
                reached = held
                let now = try await base.use { store in
                    try store.follow(key, acknowledged: held)
                    let now = try store.party(key)
                    if slice.fin, now.toUpload == 0 { try store.follow(key, lease: .returned) }
                    return now
                }
                gesture.total = max(gesture.total, now.toUpload)
                say(gesture, step: .sending, done: gesture.total - now.toUpload, total: gesture.total)
                if now.toUpload == 0, slice.fin || !ends { return String(decoding: answer, as: UTF8.self) }
            }
        } catch {
            if locksHere, !endMayBeThere { try? await base.use { try $0.follow(key, lease: .active) } }
            throw error
        }
    }

    // MARK: Addresses

    private static func sessions(_ universe: Int64) -> String { "/api/univers/\(universe)/outils/table/seance/seances" }
    private static func session(_ universe: Int64, _ key: String) -> String { sessions(universe) + "/" + key }
}
