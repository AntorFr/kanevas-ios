import XCTest
@testable import KanevasCore

/// The local base (AD-table-8), on real files: what it files, what it refuses, and what a kill leaves of it.
final class TableStoreTests: XCTestCase {
    private var folder: URL!
    private let fingerprint = String(repeating: "5b", count: 16)
    private let key = "7.le-phare-1.b3"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("base-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: A gesture

    func testAGestureFilesItsEntriesAndItsStatesTogether() throws {
        let store = try storeWithParty()
        XCTAssertEqual(try store.write(gesture(1, states: ["fil": "{\"tour\":1}"])), 1)
        XCTAssertEqual(try store.write(gesture(2, count: 3, states: ["fil": "{\"tour\":2}", "episode:c1": "{}"])), 2)
        let party = try store.party(key)
        XCTAssertEqual([party.version, party.lastN, party.startRank, party.lastRank, party.uploadedRank, party.toUpload],
                       [2, 4, 2, 6, 2, 4])
        XCTAssertEqual(try store.states(of: key), ["fil": "{\"tour\":2}", "entite:pj.a": "{\"pv\":9}", "episode:c1": "{}"])
        XCTAssertEqual(try store.journal(of: key, after: 0, limit: 500).map(\.id), ["srv.1", "srv.2", "b3.1", "b3.2", "b3.3", "b3.4"])
        XCTAssertEqual(try store.journal(of: key, after: 1, limit: 2).map(\.origin), [.package, .here])
    }

    func testAGestureSentTwiceIsFiledOnce() throws {
        let store = try storeWithParty()
        let first = gesture(1, count: 2, mark: .init(afterN: 2, prints: "{\"fil\":\"0c\"}"))
        XCTAssertEqual(try store.write(first), 1)
        XCTAssertEqual(try store.write(first), 1)
        XCTAssertEqual(try store.write(gesture(3, version: 1)), 2)
        // Late, and once the party is locked: it is still an answer that was lost.
        try store.follow(key, lease: .endAsked)
        XCTAssertEqual(try store.write(first), 2)
        XCTAssertEqual(try store.party(key).lastRank, 5)
        XCTAssertEqual(try store.journal(of: key, after: 0, limit: 500).count, 5)
        XCTAssertEqual(try store.marks(of: key), [.init(afterN: 2, prints: "{\"fil\":\"0c\"}")])
    }

    func testARefusedGestureWritesNothing() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1))
        let states = ["fil": "{\"perdu\":true}"]
        // Another writer, or a page that read the party too long ago.
        XCTAssertEqual(refusal { try store.write(self.gesture(2, version: 0, states: states)) }, .staleParty)
        XCTAssertEqual(refusal { try store.write(self.gesture(2, version: 2, states: states)) }, .staleParty)
        // The same place, another text: an accent spelled in two ways is another text.
        XCTAssertEqual(refusal { try store.write(self.gesture(1, text: "{\"t\":\"e\u{301}\"}", states: states)) }, .staleParty)
        // A gap, a wrong pen.
        XCTAssertEqual(refusal { try store.write(self.gesture(3, version: 1, states: states)) }, .failed)
        XCTAssertEqual(refusal { try store.write(self.gesture(2, version: 1, pen: "b4", states: states)) }, .failed)
        for lease in [TableStore.LeaseStatus.endAsked, .returned, .broken] {
            try store.follow(key, lease: lease)
            XCTAssertEqual(refusal { try store.write(self.gesture(2, version: 1, states: states)) }, .lockedParty)
        }
        XCTAssertEqual(refusal { try store.write(.init(party: "7.autre.b3", version: 0, entries: [], states: [:], mark: nil)) },
                       .unknownParty)
        XCTAssertEqual(try store.party(key).version, 1)
        XCTAssertEqual(try store.states(of: key)["fil"], "{\"tour\":0}")
        XCTAssertEqual(try store.journal(of: key, after: 0, limit: 500).count, 3)
    }

    func testAFailureHalfWayLeavesNothing() throws {
        let store = try storeWithParty()
        // The mark of the second gesture takes the place of one already there: its last step fails.
        _ = try store.write(gesture(1, mark: .init(afterN: 5, prints: "{}")))
        XCTAssertThrowsError(try store.write(gesture(2, states: ["fil": "{\"perdu\":true}"], mark: .init(afterN: 5, prints: "{}")))) {
            XCTAssertTrue($0 is Database.Failure, "\($0)")
        }
        XCTAssertEqual(try store.party(key).version, 1)
        XCTAssertEqual(try store.states(of: key)["fil"], "{\"tour\":0}")
        XCTAssertEqual(try store.write(gesture(2)), 2, "the base must still write")
    }

    /// The files are copied while the transaction is open: what a kill of the app at that very moment leaves on the disk.
    func testAKillInTheMiddleOfAGestureLeavesTheOneBefore() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1, states: ["fil": "{\"tour\":1}"]))
        let killed = folder.appendingPathExtension("tuee")
        defer { try? FileManager.default.removeItem(at: killed) }
        // Larger than SQLite's cache: part of it is already in the log when the copy is taken.
        let large = "{\"t\":\"" + String(repeating: "x", count: 100_000) + "\"}"
        store.beforeCommit = { [folder] in try? FileManager.default.copyItem(at: folder!, to: killed) }
        _ = try store.write(gesture(2, count: 400, text: large, states: ["fil": large]))
        store.beforeCommit = nil

        let log = try FileManager.default.attributesOfItem(atPath: killed.appendingPathComponent("table.sqlite-wal").path)
        XCTAssertGreaterThan(try XCTUnwrap(log[.size] as? Int), 1_000_000, "nothing of the gesture was on the disk")
        let after = try TableStore(folder: killed)
        XCTAssertEqual(try after.party(key).version, 1)
        XCTAssertEqual(try after.party(key).lastRank, 3)
        XCTAssertEqual(try after.states(of: key)["fil"], "{\"tour\":1}")
        XCTAssertEqual(try after.journal(of: key, after: 0, limit: 500).map(\.id), ["srv.1", "srv.2", "b3.1"])
        // The page sends it again and goes on.
        XCTAssertEqual(try after.write(gesture(2, count: 400, text: large)), 2)
        // The one that was answered is there, whole, for whoever opens the files next.
        XCTAssertEqual(try TableStore(folder: folder).party(key).lastRank, 403)
    }

    func testTextsComeBackByteForByte() throws {
        // Key order, spaces, "1.50", two spellings of an accent, an escape, a NUL and a character outside the first plane.
        let text = "{\"b\": 1.50,\"a\":\"e\u{301} \u{e9}\",\"c\":\"\\u00e9\\/\n\u{0}\u{1F3B2}\"}"
        let store = try storeWithParty()
        _ = try store.write(gesture(1, text: text, publicPart: text, states: ["fil": text], mark: .init(afterN: 1, prints: text)))
        let line = try XCTUnwrap(TableStore(folder: folder).journal(of: key, after: 2, limit: 1).first)
        let waiting = try XCTUnwrap(store.waiting(of: key, limit: 10).first)
        for back in [line.entry, line.publicPart, waiting.text, waiting.publicPart, try store.states(of: key)["fil"],
                     try store.marks(of: key).first?.prints] {
            XCTAssertEqual(back.map { Array($0.utf8) }, Array(text.utf8))
        }
    }

    // MARK: A party

    func testAPartyIsCreatedOnce() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1))
        XCTAssertEqual(try store.create(party()), 1, "asked again, it is found as it is")
        XCTAssertEqual(try store.states(of: key)["fil"], "{\"tour\":0}")
        let other = String(repeating: "6c", count: 16)
        XCTAssertEqual(refusal { try store.create(self.party(on: other)) }, .partyExists)
        XCTAssertEqual(refusal { try store.create(self.party("7.le-phare-1.b4", on: other)) }, .unknownPackage)
        XCTAssertEqual(refusal { try store.party("7.le-phare-1.b4") }, .unknownParty)
    }

    /// A device that lost its base takes the same lease again: the server holds two of its entries, ranks 3 and 4.
    func testAPartyGoesOnFromTheNumberTheServerHolds() throws {
        let store = try TableStore(folder: folder)
        try store.file(package: package(), universe: 7, at: Date())
        let journal = [("srv.1", 1), ("srv.2", 2), ("b3.1", 3), ("b3.2", 4)].map {
            TableStore.Entry(rank: $0.1, n: nil, id: $0.0, text: "{}", publicPart: nil)
        }
        _ = try store.create(.init(key: key, universe: 7, session: "le-phare-1", fingerprint: fingerprint, pen: "b3", startRank: 2,
                                   lastN: 2, states: [:], journal: journal))
        XCTAssertEqual(try store.party(key).lastRank, 4)
        XCTAssertEqual(try store.party(key).toUpload, 0)
        let next = TableStore.Entry(rank: 5, n: 3, id: "b3.3", text: "{}", publicPart: nil)
        XCTAssertEqual(try store.write(.init(party: key, version: 0, entries: [next], states: [:], mark: nil)), 1)
        XCTAssertEqual(try store.waiting(of: key, limit: 10).map(\.id), ["b3.3"])
    }

    func testAnUploadMovesOnWithoutLosingAnything() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1, count: 3))
        XCTAssertEqual(try store.waiting(of: key, limit: 2).map(\.n), [1, 2])
        try store.follow(key, uploadedRank: 4)
        XCTAssertEqual(try store.waiting(of: key, limit: 10).map(\.n), [3])
        XCTAssertEqual(try store.party(key).toUpload, 1)
        XCTAssertEqual(try store.party(key).lease, .active)
        XCTAssertEqual(try store.journal(of: key, after: 0, limit: 500).count, 5)
    }

    // MARK: Packages and media

    func testRemovingAPackageTakesTheMediaNoOtherPackageLists() throws {
        let store = try TableStore(folder: folder)
        let own = try medium("un"), shared = try medium("deux"), other = String(repeating: "6c", count: 16)
        try store.file(package: package(media: [own, shared]), universe: 7, at: Date())
        try store.file(package: package(other, session: "autre", media: [shared]), universe: 7, at: Date())
        for one in [own, shared] { try store.keep(mediumAt: one.file, as: one.print) }
        XCTAssertEqual(try store.medium(own.print)?.type, "image/webp")

        try store.remove(package: fingerprint)
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [other])
        XCTAssertNil(try store.medium(own.print))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.mediumURL(own.print).path))
        XCTAssertNotNil(try store.medium(shared.print))
        XCTAssertEqual(refusal { try store.remove(package: self.fingerprint) }, .unknownPackage)
        XCTAssertEqual(refusal { try store.package(self.fingerprint) }, .unknownPackage)
        // The last one leaves nothing behind, its missing medium included.
        try FileManager.default.removeItem(at: store.mediumURL(shared.print))
        try store.remove(package: other)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("medias").path), [])
    }

    /// A game leaves this device only once the server has all of it, and its lease back.
    func testAPackageSomethingWasPlayedOnStaysUntilAllOfItIsGivenBack() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1, count: 2, mark: .init(afterN: 2, prints: "{}")))
        for (lease, sent) in [(TableStore.LeaseStatus.active, 2), (.endAsked, 2), (.returned, 1), (.broken, 1)] as [(TableStore.LeaseStatus, Int64)] {
            try store.follow(key, acknowledged: sent)
            try store.follow(key, lease: lease)
            XCTAssertEqual(refusal { try store.remove(package: self.fingerprint) }, .partyExists, "\(lease)")
            XCTAssertEqual(try store.party(key).version, 1)
        }
        try store.follow(key, acknowledged: 2)
        // A new lease nothing was played under yet holds it too.
        try store.file(lease: "{\"bail\":\"b4\"}", of: fingerprint)
        XCTAssertEqual(refusal { try store.remove(package: self.fingerprint) }, .partyExists)
        try store.file(lease: "{\"bail\":\"b3\"}", of: fingerprint)
        try store.remove(package: fingerprint)
        XCTAssertEqual(try store.sessions(), [])
        XCTAssertEqual(refusal { try store.party(self.key) }, .unknownParty)
        // Taken away again under the same names, it starts from nothing.
        try store.file(package: package(), universe: 7, at: Date())
        XCTAssertEqual(try store.create(party()), 0)
        XCTAssertEqual(try store.journal(of: key, after: 0, limit: 500).map(\.id), ["srv.1", "srv.2"])
        XCTAssertEqual(try store.marks(of: key), [])
    }

    func testTheCopyUnderALeaseGoesBeforeAMoreRecentOne() throws {
        let store = try storeWithParty()
        let newer = String(repeating: "6c", count: 16), other = String(repeating: "7d", count: 16)
        try store.file(lease: "{\"bail\":\"b3\"}", of: fingerprint)
        try store.file(package: package(other, session: "autre"), universe: 7, at: Date().addingTimeInterval(20))
        try store.file(package: package(newer), universe: 7, at: Date().addingTimeInterval(10))
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [other, fingerprint, newer])
        XCTAssertEqual(try store.held(universe: 7, session: "le-phare-1")?.fingerprint, fingerprint)
        XCTAssertNil(try store.held(universe: 8, session: "le-phare-1"))
        XCTAssertNil(try store.held(universe: 7, session: "autre"))
        try store.follow(key, lease: .returned)
        XCTAssertEqual(try store.sessions().map(\.fingerprint), [other, newer, fingerprint])
        XCTAssertNil(try store.held(universe: 7, session: "le-phare-1"))
    }

    func testTheServerSaysHowFarItHoldsAParty() throws {
        let store = try storeWithParty()
        _ = try store.write(gesture(1, count: 4))
        for (n, rank, left) in [(3, 5, 1), (4, 6, 0), (9, 6, 0), (1, 3, 3), (0, 2, 4)] as [(Int64, Int64, Int64)] {
            try store.follow(key, acknowledged: n)
            let party = try store.party(key)
            XCTAssertEqual([party.uploadedRank, party.toUpload], [rank, left], "up to \(n)")
        }
    }

    func testAnAskedLeaseIsRememberedUntilItsAnswer() throws {
        let store = try storeWithParty()
        try store.note(leaseAskedOn: fingerprint, universe: 7, session: "le-phare-1")
        XCTAssertEqual(try TableStore(folder: folder).leaseAsked(universe: 7, session: "le-phare-1"), fingerprint)
        try store.note(leaseAskedOn: nil, universe: 7, session: "le-phare-1")
        XCTAssertNil(try store.leaseAsked(universe: 7, session: "le-phare-1"))
        try store.note(leaseAskedOn: fingerprint, universe: 7, session: "le-phare-1")
        try store.file(lease: "{\"bail\":\"b3\"}", of: fingerprint)
        XCTAssertNil(try store.leaseAsked(universe: 7, session: "le-phare-1"))
    }

    /// The base of the app before the synchronisation opens with what it holds.
    func testABaseOfTheFirstVersionIsBroughtForward() throws {
        _ = try storeWithParty()
        let file = folder.appendingPathComponent("table.sqlite")
        try Database(file: file).script("ALTER TABLE paquets DROP COLUMN bail_demande; PRAGMA user_version = 1")
        let store = try TableStore(folder: folder)
        XCTAssertNil(try store.leaseAsked(universe: 7, session: "le-phare-1"))
        XCTAssertEqual(try store.sessions().map(\.party), [key])
    }

    func testAMediumIsThereOnlyWhole() throws {
        let store = try TableStore(folder: folder)
        let one = try medium("les octets"), cut = try medium("coupe")
        try store.file(package: package(media: [one]), universe: 7, at: Date())
        XCTAssertEqual(try store.missingMedia(of: fingerprint), [one.print])
        XCTAssertThrowsError(try store.keep(mediumAt: cut.file, as: one.print))
        XCTAssertEqual(try store.missingMedia(of: fingerprint), [one.print])
        try store.keep(mediumAt: one.file, as: one.print)
        XCTAssertEqual(try store.missingMedia(of: fingerprint), [])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.medium(one.print)).url), Data("les octets".utf8))
        // Cut on the disk since, or listed by nobody.
        try Data("les oct".utf8).write(to: store.mediumURL(one.print))
        XCTAssertNil(try store.medium(one.print))
        try store.keep(mediumAt: cut.file, as: cut.print)
        XCTAssertNil(try store.medium(cut.print))
        XCTAssertEqual(refusal { try store.missingMedia(of: "absent") }, .unknownPackage)
    }

    func testAPackageFiledAgainKeepsItsLeaseAndItsParty() throws {
        let store = try storeWithParty()
        try store.file(lease: "{\"bail\":\"b3\"}", of: fingerprint)
        try store.file(package: package(), universe: 7, at: Date())
        XCTAssertEqual(try store.sessions().map(\.lease), ["{\"bail\":\"b3\"}"])
        XCTAssertEqual(try store.sessions().map(\.party), [key])
        // The same package under a new lease: the party of the lease given back is not its own.
        try store.file(lease: "{\"bail\":\"b4\"}", of: fingerprint)
        XCTAssertEqual(try store.sessions().map(\.party), [nil])
        _ = try store.create(party("7.le-phare-1.b4", pen: "b4"))
        XCTAssertEqual(try store.sessions().map(\.party), ["7.le-phare-1.b4"])
        XCTAssertEqual(refusal { try store.file(lease: "{\"bail\":\"b3\"}", of: "absent") }, .unknownPackage)
    }

    func testABaseOfANewerAppIsLeftAlone() throws {
        _ = try storeWithParty()
        let file = folder.appendingPathComponent("table.sqlite")
        try Database(file: file).script("PRAGMA user_version = 3")
        XCTAssertThrowsError(try TableStore(folder: folder)) { XCTAssertEqual(($0 as? TableStore.NewerBase)?.version, 3) }
        XCTAssertEqual(try Database(file: file).first("SELECT count(*) FROM parties") { $0.integer(0) }, 1)
    }

    // MARK: What the tests start from

    private func storeWithParty() throws -> TableStore {
        let store = try TableStore(folder: folder)
        try store.file(package: package(), universe: 7, at: Date())
        XCTAssertEqual(try store.create(party()), 0)
        return store
    }

    /// A party on a package whose journal has two entries.
    private func party(_ key: String? = nil, on fingerprint: String? = nil, pen: String = "b3") -> TableStore.NewParty {
        .init(key: key ?? self.key, universe: 7, session: "le-phare-1", fingerprint: fingerprint ?? self.fingerprint, pen: pen,
              startRank: 2, lastN: 0, states: ["fil": "{\"tour\":0}", "entite:pj.a": "{\"pv\":9}"],
              journal: (1...2).map { .init(rank: $0, n: nil, id: "srv.\($0)", text: "{}", publicPart: nil) })
    }

    /// The gesture whose first entry is number `n`, written by a page that read every gesture before it (one entry each).
    private func gesture(_ n: Int64, count: Int64 = 1, version: Int64? = nil, pen: String = "b3", text: String = "{\"v\":1}",
                         publicPart: String? = nil, states: [String: String] = [:],
                         mark: TableStore.Mark? = nil) -> TableStore.Gesture {
        .init(party: key, version: version ?? n - 1,
              entries: (n..<n + count).map { .init(rank: $0 + 2, n: $0, id: "\(pen).\($0)", text: text, publicPart: publicPart) },
              states: states, mark: mark)
    }

    private typealias Medium = (print: String, size: Int, file: URL)

    private func medium(_ content: String) throws -> Medium {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(content.utf8).write(to: file)
        // `printf <content> | shasum -a 256`: not computed by the code under test.
        let prints = [
            "un": "68bca10eea2ba33f6f15a6ab0c7df2a49051a6541f9118d468b0585d5d60398b",
            "deux": "62007886b7f3c83235bfb71b2d5139a7df5bfbecff06be550c5e45ef9bcb509f",
            "les octets": "2c585f6a049898b04359226a876efec890c2857b61dbe89cfe0d0dc46b1ecfe3",
            "coupe": "c09d8dd763bc2f0145a6737853cb7979828f2ff91e23b7ce15f6bafa6b8d6b64",
        ]
        return (try XCTUnwrap(prints[content]), content.utf8.count, file)
    }

    private func package(_ fingerprint: String? = nil, session: String = "le-phare-1", media: [Medium] = []) throws -> String {
        let body: [String: Any] = [
            "version_format": 1, "version_kanevas": "0.80.0", "empreinte": fingerprint ?? self.fingerprint,
            "seance": ["cle": session, "titre": "Le phare"], "manques": [],
            "medias": media.map { ["sha256": $0.print, "taille": $0.size, "type": "image/webp", "extension": "webp", "adresse": "/x"] },
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private func refusal<Result>(_ work: () throws -> Result) -> BridgeRefusal? {
        do { _ = try work(); return nil } catch { return error as? BridgeRefusal }
    }
}
