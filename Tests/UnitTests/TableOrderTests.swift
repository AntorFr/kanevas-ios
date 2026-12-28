import XCTest
@testable import KanevasCore

/// The messages of the base against the examples both sides read: the app answers those of the page with those of the
/// contract. The examples tell one story: a session taken away, its party, four gestures.
final class TableOrderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("base-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testTheStoryOfTheExamplesIsAnsweredAsTheContractSays() throws {
        let store = try TableStore(folder: folder)
        let lines = try reply("seances").object("seances").list
        let playing = try XCTUnwrap(lines.first), reading = try XCTUnwrap(lines.last)

        // Two downloads, the first one taken away. What the app says of a package, it read in it.
        let package = try reply("lire-paquet").object("paquet").text
        try store.file(package: reducedPackage(like: reading), universe: 7, at: date(reading))
        try store.file(package: package, universe: 7, at: date(playing))
        try store.file(lease: playing.object("bail").text, of: playing.object("empreinte").text)
        try lay(try PackageManifest(json: Data(package.utf8)).media, in: store)
        try lay(try PackageManifest(json: Data(reducedPackage(like: reading).utf8)).media.dropLast(2), in: store)

        try expect("lire-paquet", from: store)
        try expect("creer-partie", from: store)
        try expect("creer-partie", from: store)
        // The examples hold gestures 3 and 4; the first two are in the journal they lead to.
        for gesture in try firstGestures() { _ = try store.answer(gesture) }
        try expect("ecrire", from: store)
        try expect("ecrire", from: store)
        try expect("ecrire--repere", from: store)
        // Read by another opening of the files, as after a kill.
        let again = try TableStore(folder: folder)
        for name in ["lire-partie", "lire-journal", "seances", "verifier", "supprimer-paquet"] { try expect(name, from: again) }
        XCTAssertEqual(try again.marks(of: "7.balise-muette-1.b3").map(\.afterN), [4])
        XCTAssertEqual(try again.sessions().count, 1)
        XCTAssertThrowsError(try expect("supprimer-paquet", from: again)) { XCTAssertEqual($0 as? BridgeRefusal, .unknownPackage) }
    }

    /// The app reads the examples as strictly as the page does: any field missing, left over or of another kind is refused.
    func testAMessageOutOfTheContractIsRefusedBeforeTheBase() throws {
        for file in try BridgeExamples.files() {
            let message = try BridgeMessage(json: Data(contentsOf: file))
            guard TableOrder.messageTypes.contains(message.type) else { continue }
            XCTAssertNoThrow(try TableOrder(message), file.lastPathComponent)
            XCTAssertEqual(refusal(message.with("de_trop", .null)), .malformed, file.lastPathComponent)
            for field in message.fields.keys where field != "repere" {
                XCTAssertEqual(refusal(message.with(field, nil)), .malformed, "\(file.lastPathComponent) without \(field)")
                XCTAssertEqual(refusal(message.with(field, .bool(true))), .malformed, "\(file.lastPathComponent), \(field)")
            }
        }
        XCTAssertEqual(refusal(BridgeMessage(type: "joueurs")), .unsupported)
    }

    func testNamesAndNumbersKeepToTheirBounds() throws {
        let read = try BridgeExamples.message("lire-journal"), write = try BridgeExamples.message("ecrire")
        for name in ["7.balise.b3\n", "07.balise.b3", "7.Balise.b3", "7.balise", "7.balise.3b", "7.\(String(repeating: "a", count: 65)).b3"] {
            XCTAssertEqual(refusal(read.with("partie", .string(name))), .malformed, name)
        }
        for limit in [JSONValue.integer(0), .integer(501), .number(1.5), .string("1")] {
            XCTAssertEqual(refusal(read.with("limite", limit)), .malformed)
        }
        XCTAssertNil(refusal(read.with("limite", .integer(500))))
        XCTAssertEqual(refusal(write.with("entrees", .array([]))), .malformed)
        guard case .array(let entries)? = write.fields["entrees"], case .object(var entry)? = entries.first else { return XCTFail("no entry") }
        entry["n"] = nil
        XCTAssertEqual(refusal(write.with("entrees", .array([.object(entry)]))), .malformed)
        entry["n"] = .integer(3)
        entry["public"] = nil
        XCTAssertEqual(refusal(write.with("entrees", .array([.object(entry)]))), .malformed)
        XCTAssertEqual(refusal(write.with("etats", .object(["": .string("{}")]))), .malformed)
        XCTAssertEqual(refusal(write.with("etats", .object(["fil": .object([:])]))), .malformed)
        XCTAssertEqual(refusal(write.with("repere", .object(["apres_n": .integer(0), "empreintes": .string("{}")]))), .malformed)
    }

    // MARK: The examples

    /// Posts an example and compares the answer with the one of the contract, texts included, byte for byte.
    private func expect(_ name: String, from store: TableStore, line: UInt = #line) throws {
        let answer = try store.answer(TableOrder(BridgeExamples.message(name)))
        XCTAssertEqual(try bytes(answer), try bytes(reply(name)), name, line: line)
    }

    private func bytes(_ value: JSONValue) throws -> Data {
        try JSONSerialization.data(withJSONObject: value.foundation, options: [.sortedKeys])
    }

    private func reply(_ name: String) throws -> JSONValue {
        try XCTUnwrap(JSONValue(JSONSerialization.jsonObject(with: BridgeExamples.json("reponses/" + name))))
    }

    /// Gestures 1 and 2, from the journal read at the end; they file the states no later example writes.
    private func firstGestures() throws -> [TableOrder] {
        let lines = try reply("lire-journal").object("entrees").list
        let start = try BridgeExamples.message("creer-partie").fields["etats"]?.fields ?? [:]
        let end = try reply("lire-partie").object("etats").fields
        let later = try ["ecrire", "ecrire--repere"].flatMap { try BridgeExamples.message($0).fields["etats"]?.fields.keys.map { $0 } ?? [] }
        let changed = end.filter { start[$0.key] != $0.value && !later.contains($0.key) }
        return try (0..<2).map { index in
            guard case .object(var entry) = lines[index + 2] else { throw BridgeRefusal.malformed }
            entry["origine"] = nil
            entry["n"] = .integer(Int64(index) + 1)
            return try TableOrder(BridgeMessage(type: "ecrire", fields: [
                "partie": .string("7.balise-muette-1.b3"), "version": .integer(Int64(index)), "entrees": .array([.object(entry)]),
                "etats": .object(index == 0 ? changed : [:]),
            ]))
        }
    }

    /// The package of the second line of `seances`, which the examples do not hold: as many media as it says, the two last
    /// ones those `verifier` finds missing.
    private func reducedPackage(like line: JSONValue) throws -> String {
        let missing = try reply("verifier").object("medias_absents").list.map { try $0.text }
        let prints = (1...7).map { String(repeating: "a\($0)", count: 32) } + missing
        let body: [String: Any] = [
            "version_format": 1, "version_kanevas": try line.object("version_kanevas").text, "empreinte": try line.object("empreinte").text,
            "seance": ["cle": try line.object("seance").text, "titre": try line.object("titre").text], "manques": [],
            "medias": prints.map { ["sha256": $0, "taille": 10, "type": "image/webp", "extension": "webp", "adresse": "/x"] },
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    /// Files of the right size where the media go: their prints are invented, no bytes have them.
    private func lay(_ media: some Sequence<PackageManifest.Medium>, in store: TableStore) throws {
        for medium in media {
            XCTAssertTrue(FileManager.default.createFile(atPath: store.mediumURL(medium.sha256).path, contents: nil))
            let file = try FileHandle(forWritingTo: store.mediumURL(medium.sha256))
            try file.truncate(atOffset: medium.size)
            try file.close()
        }
    }

    private func date(_ line: JSONValue) throws -> Date {
        try Date(line.object("descendu_le").text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private func refusal(_ message: BridgeMessage) -> BridgeRefusal? {
        do { _ = try TableOrder(message); return nil } catch { return error as? BridgeRefusal }
    }
}

private extension BridgeMessage {
    /// The same message with a field changed, or taken out.
    func with(_ field: String, _ value: JSONValue?) -> BridgeMessage {
        var fields = fields
        fields[field] = value
        return BridgeMessage(type: type, fields: fields)
    }
}

private extension JSONValue {
    var fields: [String: JSONValue] { if case .object(let fields) = self { return fields } else { return [:] } }

    func object(_ name: String) throws -> JSONValue { try XCTUnwrap(fields[name], name) }

    var list: [JSONValue] { if case .array(let values) = self { return values } else { return [] } }

    var text: String {
        get throws {
            guard case .string(let text) = self else { throw BridgeRefusal.malformed }
            return text
        }
    }
}
