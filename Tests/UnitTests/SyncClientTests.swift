import XCTest
@testable import KanevasCore

/// The synchronisation (AD-table-10) against a double of the server, on a real base: a session comes down, is taken away, is
/// played and goes back, and each of these is cut where it hurts.
@MainActor
final class SyncClientTests: XCTestCase {
    private final class Base: TableBase, @unchecked Sendable {
        let store: TableStore
        init(folder: URL) throws { store = try TableStore(folder: folder) }
        func use<Result>(_ work: @escaping (TableStore) throws -> Result) async throws -> Result { try work(store) }
    }

    private var folder: URL!
    private var server: FakeKanevas!
    private var base: Base!
    private var client: SyncClient!
    private var events: [BridgeMessage] = []
    private var hasNetwork = true
    private var jar: [HTTPCookie] = []
    private var universe: Int64? = 7
    private var signIns: [SignIn] = []
    private var freeSpace: Int64 = .max
    private var store: TableStore { base.store }
    private let party = "7.le-phare-1.b1"
    private let modules = JSONValue.array([.object(["cle": .string("table/fil"), "regles": .integer(1), "forme": .integer(2)])])

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("synchro-\(UUID().uuidString)")
        server = FakeKanevas()
        server.media = ["le phare", "la pluie", "la corne de brume"].map { Data($0.utf8) }
        jar = [try XCTUnwrap(cookie(server.secret))]
        base = try Base(folder: folder)
        client = newClient()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func newClient(device: String = "iPad AB12") -> SyncClient {
        SyncClient(means: .init(site: server.site, session: server.session(), cookies: { [unowned self] in jar }, universe: { [unowned self] in universe },
                                device: device, hasNetwork: { [unowned self] in hasNetwork }, freeSpace: { [unowned self] in freeSpace },
                                onRefusal: { [unowned self] in signIns.append($0) }),
                   base: base, send: { [unowned self] in events.append($0) })
    }

    // MARK: Down

    func testASessionComesDownWithItsMediaAndWithoutALease() async throws {
        let last = try await run("descendre")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(last["reponse"], .null)
        XCTAssertEqual(last["empreinte"], .string(server.fingerprint))
        let copy = try XCTUnwrap(store.sessions().first)
        XCTAssertEqual([copy.mediaExpected, copy.mediaPresent], [3, 3])
        XCTAssertNil(copy.lease)
        XCTAssertNil(server.lease)
        XCTAssertEqual(steps(), ["paquet", "medias", "verification"])
        // The package is the text of the server, not a copy of what the app understood of it.
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(store.package(copy.fingerprint).utf8)) as? NSDictionary,
                       server.package as NSDictionary)
    }

    func testADownloadCutHalfWayGoesOnFromThere() async throws {
        let second = FakeKanevas.print(server.media[1]).prefix(6)
        server.faults = [(String(second), .answerLost)]
        let cut = try await run("descendre")
        XCTAssertEqual(cut["refus"], .string("hors_reseau"))
        XCTAssertEqual(cut["empreinte"], .string(server.fingerprint), "the package is kept, and named")
        XCTAssertEqual(try store.sessions().first?.mediaPresent, 1)
        let asked = server.requests.count
        let last = try await run("descendre")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(server.requests.dropFirst(asked).filter { $0.line.contains("/fichiers/") }.count, 2, "what was there came again")
        // Bytes that were already here count as done.
        let start = events.last { $0.fields["etape"] == .string("medias") && $0.fields["fait"] == .integer(8) }
        XCTAssertNotNil(start)
    }

    func testAMediumTheServerLostKeepsNoOther() async throws {
        server.goneMedia = [FakeKanevas.print(server.media[0])]
        let last = try await run("emporter")
        XCTAssertEqual(last["refus"], .string("media_absent"))
        let copy = try XCTUnwrap(store.sessions().first)
        XCTAssertEqual(copy.mediaPresent, 2)
        XCTAssertNotNil(copy.lease, "the session is taken away all the same: it can be played")
        // Laid again on the site: « complete » brings the one that was missing, and the lease does not move.
        server.goneMedia = []
        let completed = try await run("descendre")
        XCTAssertEqual(completed["refus"], .null)
        XCTAssertEqual(try store.sessions().map(\.mediaPresent), [3])
        XCTAssertEqual(server.pens, 1)
    }

    func testAPackageOfAnotherFormatIsRefusedBeforeAnyMedium() async throws {
        server.faults = [("/paquet", .status(200, "x"))]
        let unreadable = try await run("descendre")
        XCTAssertEqual(unreadable["refus"], .string("echec"))
        XCTAssertEqual(try store.sessions(), [])
        XCTAssertEqual(server.requests.count, 1)
    }

    func testNoRoomIsSaidBeforeTheMediaComeDown() async throws {
        freeSpace = 20
        let last = try await run("descendre")
        XCTAssertEqual(last["refus"], .string("place_insuffisante"))
        XCTAssertFalse(server.requests.contains { $0.line.contains("/fichiers/") })
    }

    // MARK: The lease

    func testASessionIsTakenAwayAndThenPlays() async throws {
        let last = try await run("emporter")
        XCTAssertEqual(last["refus"], .null)
        guard case .string(let text)? = last["reponse"] else { return XCTFail("no lease") }
        XCTAssertEqual(try JSONDecoder().decode(Lease.self, from: Data(text.utf8)).bail, "b1")
        XCTAssertEqual(try store.sessions().first?.lease, text)
        XCTAssertEqual(steps(), ["paquet", "bail", "medias", "verification"])
        let demand = try XCTUnwrap(server.requests.first { $0.line.hasPrefix("POST") }).body
        XCTAssertEqual(demand["appareil"] as? String, "iPad AB12")
        XCTAssertEqual(demand["modules"] as? NSArray, [["cle": "table/fil", "regles": 1, "forme": 2]])
        try play(2)
        XCTAssertEqual(try store.party(party).toUpload, 2)
    }

    func testAPackageThatChangedMeanwhileIsTakenOnceMore() async throws {
        server.watch = { [server] in if $0.hasPrefix("POST"), server!.content == "a" { server!.content = "b" } }
        let last = try await run("emporter")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [server.fingerprint], "the stale one left the device")

        // Always changing: it is said, and nothing holds the session.
        try await giveBack()
        var turn = 0
        server.watch = { [server] in if $0.hasPrefix("POST") { turn += 1; server!.content = "c\(turn)" } }
        let stale = try await run("emporter")
        XCTAssertEqual(stale["refus"], .string("paquet_perime"))
        XCTAssertFalse(server.leaseIsActive)
        XCTAssertEqual(turn, 2)
    }

    func testARefusedLeaseIsSaidAsTheServerWordsIt() async throws {
        server.take(by: "iPad ZZ99")
        let held = try await run("emporter")
        XCTAssertEqual(held["refus"], .string("seance_emportee"))
        XCTAssertNil(try store.sessions().first?.lease)
        server.breakLease()
        for (status, code) in [(409, "page_perimee"), (409, "seance_non_ouverte")] {
            server.faults = [("POST", .status(status, code))]
            let last = try await run("emporter")
            XCTAssertEqual(last["refus"], .string(code))
        }
        server.faults = [("POST", .status(403, "lecture_seule"))]
        let readOnly = try await run("emporter")
        XCTAssertEqual(readOnly["refus"], .string("jeton_refuse"))
    }

    /// The server gave the pen and the answer was lost: asked again, it would refuse this very device.
    func testALeaseWhoseAnswerWasLostIsFoundAgain() async throws {
        server.faults = [("POST", .answerLost)]
        let taken = server.fingerprint
        let lost = try await run("emporter")
        XCTAssertEqual(lost["refus"], .string("hors_reseau"))
        XCTAssertNil(try store.sessions().first?.lease)
        // The app was killed, and the text of the scenario changed on the site: the lease is still on the first package.
        client = newClient()
        server.content = "b"
        let last = try await run("emporter")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(last["empreinte"], .string(taken))
        XCTAssertEqual(server.pens, 1)
        try play(1)
        let back = try await run("remonter", end: true)
        XCTAssertTrue(back.text("reponse").contains("\"rangees_en\":\"seance\""), "filed under another package, it would be an orphan")
    }

    func testTheLeaseOfAnotherIPadIsNeverTakenForOurs() async throws {
        server.faults = [("POST", .unreachable)]
        _ = try await run("emporter")
        server.take(by: "iPad ZZ99")
        let last = try await run("emporter")
        XCTAssertEqual(last["refus"], .string("seance_emportee"))
        XCTAssertNil(try store.sessions().first?.lease)
    }

    // MARK: The game under way

    func testDownloadingAgainNeverHidesTheGameUnderWay() async throws {
        _ = try await run("emporter")
        try play(1)
        let playing = server.fingerprint
        server.content = "b"
        let last = try await run("descendre")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(try store.sessions().map(\.party), [party])
        // Brought down by any other way, it comes after the one being played.
        try store.file(package: String(decoding: JSONSerialization.data(withJSONObject: server.package), as: UTF8.self), universe: 7,
                       at: Date().addingTimeInterval(60))
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [playing, server.fingerprint])
        XCTAssertEqual(try store.party(party).toUpload, 1)
        // Taking it away again is the same lease.
        let again = try await run("emporter")
        XCTAssertEqual(again["empreinte"], .string(playing))
        XCTAssertEqual(server.pens, 1)
        // The lease over, the most recent goes first again.
        _ = try await run("remonter", end: true)
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [server.fingerprint, playing])
    }

    // MARK: Up

    func testWhatWasPlayedGoesUpAndTheLeaseIsGivenBack() async throws {
        _ = try await run("emporter")
        try play(3)
        let halfway = try await run("remonter")
        XCTAssertEqual(halfway["refus"], .null)
        XCTAssertEqual(halfway["empreinte"], .null)
        XCTAssertEqual([halfway["fait"], halfway["total"]], [.integer(3), .integer(3)])
        XCTAssertEqual(try store.party(party).lease, .active, "the game goes on")
        XCTAssertNil(server.states)
        try play(2, from: 4)
        let last = try await run("remonter", end: true)
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(server.filed, Dictionary(uniqueKeysWithValues: (1...5).map { ($0, entry($0)) }))
        XCTAssertEqual(server.states, ["fil": "{\"tour\":5}"])
        XCTAssertEqual(server.lease?["statut"] as? String, "rendu")
        let party = try store.party(party)
        XCTAssertEqual([party.lease == .returned, party.toUpload == 0], [true, true])
        let sent = try XCTUnwrap(server.requests.last).body
        XCTAssertEqual(sent["depuis_n"] as? Int, 3)
        XCTAssertEqual((sent["empreintes"] as? [String: Any])?["apres_n"] as? Int, 5)
        XCTAssertTrue(((sent["entrees"] as? [[String: Any]])?.first?["public"]) is NSNull)
        // Wholly given back, it may leave the device.
        try store.remove(package: party.fingerprint)
        XCTAssertEqual(try store.sessions(), [])
    }

    func testAnUploadWhoseAnswerWasLostIsSentAgainWithoutADouble() async throws {
        _ = try await run("emporter")
        try play(3)
        server.faults = [("PUT", .answerLost)]
        let lost = try await run("remonter", end: true)
        XCTAssertEqual(lost["refus"], .string("hors_reseau"))
        XCTAssertEqual(server.lease?["statut"] as? String, "rendu")
        XCTAssertEqual(try store.party(party).lease, .endAsked, "the server may have it: nothing more is played")
        XCTAssertEqual(refusal { try self.play(1, from: 4) }, .lockedParty)
        // Even asked as a simple sending: the end was asked, it is asked again.
        let last = try await run("remonter")
        XCTAssertEqual(last["refus"], .null)
        XCTAssertTrue(last.text("reponse").contains("\"inchangees\":3"))
        XCTAssertEqual(server.filed.count, 3)
        XCTAssertEqual(try store.party(party).lease, .returned)
    }

    /// Locked for an end that never left, the game master could not play any more.
    func testAnEndThatNeverReachedTheServerLeavesTheGameOpen() async throws {
        _ = try await run("emporter")
        try play(1)
        for fault in [FakeKanevas.Fault.unreachable, .status(401, "jeton_invalide")] {
            server.faults = [("PUT", fault)]
            let last = try await run("remonter", end: true)
            XCTAssertNotEqual(last["refus"], .null)
            XCTAssertEqual(try store.party(party).lease, .active)
        }
        server.isDown = true
        let down = try await run("remonter", end: true)
        XCTAssertEqual(down["refus"], .string("hors_reseau"))
        XCTAssertEqual(try store.party(party).lease, .active)
        XCTAssertNoThrow(try play(1, from: 2))
        // Once an answer was lost it stays locked, whatever comes after.
        server.isDown = false
        server.faults = [("PUT", .answerLost), ("PUT", .unreachable)]
        _ = try await run("remonter", end: true)
        _ = try await run("remonter", end: true)
        XCTAssertEqual(try store.party(party).lease, .endAsked)
    }

    func testWhatTheServerLostIsSentAgain() async throws {
        _ = try await run("emporter")
        try play(4)
        _ = try await run("remonter")
        server.filed = [1: entry(1)]
        try play(1, from: 5)
        let last = try await run("remonter", end: true)
        XCTAssertEqual(last["refus"], .null)
        XCTAssertEqual(server.filed.keys.sorted(), [1, 2, 3, 4, 5])
        XCTAssertEqual(try store.party(party).toUpload, 0)
    }

    func testAnUploadGoesInSlices() throws {
        let entries = (1...5).map { TableStore.Entry(rank: $0 + 2, n: $0, id: "b1.\($0)", text: String(repeating: "x", count: 40), publicPart: nil) }
        let party = TableStore.Party(key: party, universe: 7, session: "le-phare-1", pen: "b1", fingerprint: "", version: 5, lastN: 5,
                                     startRank: 2, lastRank: 7, uploadedRank: 2, toUpload: 5, lease: .endAsked)
        let marks = [2, 4].map { TableStore.Mark(afterN: $0, prints: "{\"fil\":\"0c\"}") }
        let first = UploadSlice(of: party, waiting: entries, marks: marks, states: ["fil": "{}"], limit: 100)
        XCTAssertEqual([first.last, first.empreintes?.apres_n], [2, 2])
        XCTAssertFalse(first.fin)
        XCTAssertNil(first.etats)
        // The states do not fit beside the last entries: they leave alone, with the end.
        let heavy = ["fil": String(repeating: "x", count: 90)]
        let middle = UploadSlice(of: party, waiting: Array(entries.suffix(2)), marks: [], states: heavy, limit: 100)
        XCTAssertFalse(middle.fin)
        let end = UploadSlice(of: party, waiting: [], marks: marks, states: heavy, limit: 100)
        XCTAssertEqual([end.fin, end.etats == heavy, end.depuis_n == 5, end.empreintes == nil], [true, true, true, true])
        // Heavier than any slice: kept beside a game that went apart, they are not worth staying locked for.
        let tooHeavy = UploadSlice(of: party, waiting: [], marks: [], states: heavy, limit: 10)
        XCTAssertTrue(tooHeavy.fin)
        XCTAssertNil(tooHeavy.etats)
        XCTAssertEqual(UploadSlice(of: party, waiting: entries, marks: [], states: nil, limit: 10).last, 1, "an entry over the limit leaves alone")
    }

    // MARK: What is refused at once

    func testAGestureIsRefusedAtOnceWithoutNetworkOrParty() async throws {
        for name in ["descendre", "emporter", "seances_serveur"] {
            hasNetwork = false
            let refused = await refusal(of: message(name))
            XCTAssertEqual(refused, .offline, name)
            hasNetwork = true
        }
        let unknown = await refusal(of: message("remonter"))
        XCTAssertEqual(unknown, .unknownParty)
        // One at a time.
        _ = try await ask(message("descendre"))
        let busy = await refusal(of: message("emporter"))
        XCTAssertEqual(busy, .busy)
        _ = await ended()
        let state = await client.state()
        XCTAssertEqual(state, ["reseau": .bool(true), "jeton": .bool(true), "univers": .integer(7)])
        XCTAssertEqual(events.filter { $0.fields["fini"] == .bool(true) }.count, 1)
    }

    func testTheSessionsOfTheServerComeAsItSaysThem() async throws {
        let page = try await ask(message("seances_serveur"))
        XCTAssertEqual(page, .object(["reponse": .string("{\"curseur\":null,\"seances\":[]}")]))
        _ = try await ask(BridgeMessage(type: "seances_serveur", fields: ["univers": .integer(7), "curseur": .string("suite")]))
        XCTAssertTrue(server.requests.last?.line.hasSuffix("?curseur=suite") == true)
        jar = []
        let refused = await refusal(of: message("seances_serveur"))
        XCTAssertEqual(refused, .tokenRefused)
        server.isDown = true
        let down = await refusal(of: message("seances_serveur"))
        XCTAssertEqual(down, .offline)
    }

    /// The examples both sides read: every message of the synchronisation is taken, and refused once out of the contract.
    func testTheMessagesOfTheContractAreReadStrictly() throws {
        for name in ["seances-serveur", "descendre", "emporter", "remonter"] {
            let message = try BridgeExamples.message(name)
            XCTAssertTrue(SyncOrder.messageTypes.contains(message.type))
            XCTAssertNoThrow(try SyncOrder(message), name)
            for field in message.fields.keys {
                XCTAssertEqual(refusal { try SyncOrder(BridgeMessage(type: message.type, fields: message.fields.filter { $0.key != field })) },
                               .malformed, "\(name) without \(field)")
            }
            XCTAssertEqual(refusal { try SyncOrder(BridgeMessage(type: message.type, fields: message.fields.merging(["x": .null]) { $1 })) }, .malformed)
        }
    }

    /// The events carry the fields of the examples, no more, no less.
    func testTheEventsHaveTheShapeOfTheContract() async throws {
        _ = try await run("emporter")
        let example = try BridgeExamples.message("evenements/progression")
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertEqual(event.type, "progression")
            XCTAssertEqual(Set(event.fields.keys), Set(example.fields.keys))
        }
        XCTAssertTrue(events.allSatisfy { $0.fields["suivi"] == events[0].fields["suivi"] })
    }

    // MARK: The account

    /// The session of the site leaves in one header, to the site, and nothing that could be written in a log holds it.
    func testTheCookiesGoNowhereElse() async throws {
        let door = SiteDoor(site: server.site, session: server.session(), cookies: { [unowned self] in jar })
        var dumped = ""
        dump(door, to: &dumped)
        XCTAssertFalse(dumped.contains("secret"), dumped)
        _ = try await run("emporter")
        try play(1)
        server.faults = [("PUT", .status(500, "x"))]
        _ = try await run("remonter")
        XCTAssertTrue(server.requests.allSatisfy { $0.cookies == "kanevas_session=\(server.secret)" && $0.authorization == nil })
        for event in events { XCTAssertFalse(String(decoding: try event.json(), as: UTF8.self).contains("secret")) }
        XCTAssertFalse(server.requests.contains { $0.line.contains("secret") || "\($0.body)".contains("secret") })
        for file in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let data = FileManager.default.contents(atPath: folder.appendingPathComponent(file).path) ?? Data()
            XCTAssertNil(data.range(of: Data("secret".utf8)), file)
        }
        // A package that names a medium elsewhere does not get the cookies sent there.
        let sent = server.requests.count
        for address in ["https://ailleurs.example/api/univers/x", "//ailleurs.example/api/univers/x", "/api/v1/univers/7", "/api/compte",
                        "/api/univers/../x", "api/univers/x"] {
            do {
                _ = try await door.call(address)
                XCTFail("asked: \(address)")
            } catch { XCTAssertEqual((error as? SyncRefusal)?.code, "echec", address) }
        }
        XCTAssertEqual(server.requests.count, sent)
    }

    /// The session of the site ended while the game was played: nothing is lost, it is said, and signing in sends it all.
    func testASessionThatEndedLosesNothingAndTheSendingGoesOnOnceSignedIn() async throws {
        _ = try await run("emporter")
        try play(3)
        let kept = jar
        jar = []
        let last = try await run("remonter", end: true)
        XCTAssertEqual(last["refus"], .string("jeton_refuse"))
        XCTAssertEqual(signIns, [SignIn(universe: 7, isSignedOut: true, isUpload: true)])
        XCTAssertEqual(try store.party(party).lease, .active, "the game stays open")
        XCTAssertEqual(try store.party(party).toUpload, 3)
        XCTAssertTrue(server.filed.isEmpty)
        XCTAssertNoThrow(try play(1, from: 4))
        var isBack = await client.isBack(in: 7)
        XCTAssertFalse(isBack)

        jar = kept
        isBack = await client.isBack(in: 7)
        XCTAssertTrue(isBack)
        events = []
        client.signedIn()
        let sent = await ended()
        XCTAssertEqual(events.first?.type, "reprise", "the page reads the site again")
        XCTAssertEqual(sent["refus"], .null)
        XCTAssertEqual(server.filed.count, 4)
        XCTAssertEqual(try store.party(party).lease, .returned)
        // Done once: signing in again sends nothing more.
        let requests = server.requests.count
        client.signedIn()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(server.requests.count, requests)
    }

    func testAnAccountThatIsNotTheGameMastersIsSaid() async throws {
        server.role = "joueur"
        server.faults = [("/paquet", .status(403, "interdit"))]
        let last = try await run("descendre")
        XCTAssertEqual(last["refus"], .string("jeton_refuse"))
        XCTAssertEqual(signIns, [SignIn(universe: 7, isSignedOut: false, isUpload: false)])
        let isBack = await client.isBack(in: 7)
        XCTAssertFalse(isBack)
        // The game master's account, and a session that left the site: signing in would bring nothing.
        server.role = "mj"
        server.faults = [("/paquet", .status(404, "introuvable"))]
        _ = try await run("descendre")
        XCTAssertEqual(signIns.count, 1)
    }

    /// The page reads the list each time it comes back: the game master who only wants to play is told once.
    func testAListRefusedIsSaidOnce() async throws {
        jar = []
        for _ in 1...3 { _ = await refusal(of: message("seances_serveur")) }
        XCTAssertEqual(signIns, [SignIn(universe: 7, isSignedOut: true, isUpload: false)])
    }

    func testTheUniverseIsTheOneOfTheSiteElseOfTheLastSession() async throws {
        universe = nil
        var state = await client.state()
        XCTAssertEqual([state["univers"], state["jeton"]], [.null, .bool(false)])
        _ = try await run("descendre")
        state = await client.state()
        XCTAssertEqual([state["univers"], state["jeton"]], [.integer(7), .bool(true)])
        universe = 9
        state = await client.state()
        XCTAssertEqual(state["univers"], .integer(9))
    }

    func testOnlyTheGameMasterOfAUniverseWithTheToolMayTakeItAway() async throws {
        let door = SiteDoor(site: server.site, session: server.session(), cookies: { [unowned self] in jar })
        func ask() async -> Standing { await Standing.ask(door, universe: "les-confins") }
        var said = await ask()
        XCTAssertEqual(said, .master(universe: 7))
        server.faults = [("/seances", .status(404, "outil_inactif"))]
        said = await ask()
        XCTAssertEqual(said, .other)
        server.role = "joueur"
        said = await ask()
        XCTAssertEqual(said, .other)
        server.isDown = true
        said = await ask()
        XCTAssertEqual(said, .unknown)
        server.isDown = false
        jar = []
        said = await ask()
        XCTAssertEqual(said, .signedOut)
    }

    // MARK: Helpers

    private func cookie(_ value: String) -> HTTPCookie? {
        HTTPCookie(properties: [.name: "kanevas_session", .value: value, .domain: "kanevas.example", .path: "/", .secure: "TRUE"])
    }

    private func message(_ name: String, end: Bool = false) -> BridgeMessage {
        switch name {
        case "seances_serveur": return BridgeMessage(type: name, fields: ["univers": .integer(7)])
        case "remonter": return BridgeMessage(type: name, fields: ["partie": .string(party), "fin": .bool(end)])
        default:
            let fields: [String: JSONValue] = ["univers": .integer(7), "seance": .string("le-phare-1")]
            return BridgeMessage(type: name, fields: name == "emporter" ? fields.merging(["modules": modules]) { $1 } : fields)
        }
    }

    private func ask(_ message: BridgeMessage) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { next in client.take(message) { next.resume(with: $0) } }
    }

    private func refusal(of message: BridgeMessage) async -> BridgeRefusal? {
        do { _ = try await ask(message); return nil } catch { return error as? BridgeRefusal }
    }

    private func refusal<Result>(_ work: () throws -> Result) -> BridgeRefusal? {
        do { _ = try work(); return nil } catch { return error as? BridgeRefusal }
    }

    /// Plays one gesture of synchronisation to its last event, whose fields it returns.
    private func run(_ name: String, end: Bool = false) async throws -> [String: JSONValue] {
        events = []
        let reply = try await ask(message(name, end: end))
        let last = await ended()
        guard case .object(let fields) = reply else { throw BridgeRefusal.malformed }
        XCTAssertEqual(fields["suivi"], last["suivi"])
        return last
    }

    private func ended() async -> [String: JSONValue] {
        for _ in 0..<1000 {
            if let last = events.last, last.fields["fini"] == .bool(true) { return last.fields }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("the gesture did not end: \(events)")
        return [:]
    }

    /// The steps told, each once, in order.
    private func steps() -> [String] {
        events.reduce(into: []) { steps, event in
            if case .string(let step)? = event.fields["etape"], steps.last != step { steps.append(step) }
        }
    }

    private func giveBack() async throws {
        try play(1)
        _ = try await run("remonter", end: true)
        server.watch = nil
    }

    private func entry(_ n: Int) -> String { "{\"v\":1, \"n\":\(n), \"t\":\"é\"}" }

    /// Gestures of one entry, the party laid at the first; a mark after the fifth.
    private func play(_ count: Int64, from first: Int64 = 1) throws {
        let copy = try XCTUnwrap(store.sessions().first { $0.lease != nil })
        if first == 1 {
            _ = try store.create(.init(key: party, universe: 7, session: "le-phare-1", fingerprint: copy.fingerprint, pen: "b1", startRank: 2,
                                       lastN: 0, states: ["fil": "{\"tour\":0}"],
                                       journal: (1...2).map { .init(rank: $0, n: nil, id: "srv.\($0)", text: "{}", publicPart: nil) }))
        }
        for n in first..<first + count {
            _ = try store.write(.init(party: party, version: try store.party(party).version,
                                      entries: [.init(rank: n + 2, n: n, id: "b1.\(n)", text: entry(Int(n)), publicPart: nil)],
                                      states: ["fil": "{\"tour\":\(n)}"], mark: n == 5 ? .init(afterN: 5, prints: "{\"fil\":\"0c\"}") : nil))
        }
    }
}

private extension [String: JSONValue] {
    func text(_ name: String) -> String { if case .string(let text)? = self[name] { return text } else { return "" } }
}
