import XCTest
@testable import KanevasCore

/// The dated copy of the site's examples (`Fixtures/README.md`).
enum BridgeExamples {
    static func files(in folder: String? = nil) throws -> [URL] {
        var url = try XCTUnwrap(Bundle(for: BridgeMessageTests.self).url(forResource: "Fixtures", withExtension: nil))
            .appendingPathComponent("pont")
        if let folder { url.appendPathComponent(folder) }
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.path < $1.path }
    }

    /// One example by its path under `pont/`, without its extension.
    static func json(_ path: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: BridgeMessageTests.self).url(forResource: "Fixtures", withExtension: nil))
        return try Data(contentsOf: url.appendingPathComponent("pont/\(path).json"))
    }

    static func message(_ path: String) throws -> BridgeMessage { try BridgeMessage(json: json(path)) }
}

final class BridgeMessageTests: XCTestCase {
    private let page = BridgeSender(isMainFrame: true, scheme: "kanevas-local", host: "localhost")

    /// The examples shared with the site: messages at the root, `reponses`, `evenements`.
    private func examples(_ folder: String? = nil) throws -> [URL] {
        let files = try BridgeExamples.files(in: folder)
        XCTAssertFalse(files.isEmpty, "no example of the bridge in the test bundle")
        return files
    }

    /// The same document with its keys sorted and its spaces gone: written by Foundation, not by the code under test.
    private func canonical(_ json: Data) throws -> String {
        let value = try JSONSerialization.jsonObject(with: json)
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    func testEveryMessageOfTheContractDecodesAndEncodesBackToItself() throws {
        for file in try examples() {
            let original = try Data(contentsOf: file)
            let message = try BridgeMessage(json: original)
            XCTAssertEqual(try canonical(message.json()), try canonical(original), file.lastPathComponent)
            // The same through the values WebKit hands over, and back to the page.
            let posted = try BridgeMessage(body: JSONSerialization.jsonObject(with: original), from: page)
            let returned = try JSONSerialization.data(withJSONObject: posted.envelope.foundation)
            XCTAssertEqual(try canonical(returned), try canonical(original), file.lastPathComponent)
        }
    }

    func testEveryEventOfTheContractDecodesAndEncodesBackToItself() throws {
        for file in try examples("evenements") {
            let original = try Data(contentsOf: file)
            XCTAssertEqual(try canonical(BridgeMessage(json: original).json()), try canonical(original), file.lastPathComponent)
        }
    }

    /// A reply is a bare object, without an envelope. Every message has one, under its name or under its key's.
    func testEveryReplyOfTheContractDecodesAndEncodesBackToItself() throws {
        let replies = try examples("reponses")
        for file in replies {
            let original = try Data(contentsOf: file)
            let value = try XCTUnwrap(JSONValue(JSONSerialization.jsonObject(with: original)), file.lastPathComponent)
            guard case .object = value else { XCTFail("\(file.lastPathComponent) is not an object"); continue }
            let returned = try JSONSerialization.data(withJSONObject: value.foundation)
            XCTAssertEqual(try canonical(returned), try canonical(original), file.lastPathComponent)
        }
        let names = Set(replies.map(\.lastPathComponent))
        for message in try examples().map({ $0.deletingPathExtension().lastPathComponent }) {
            let key = message.components(separatedBy: "--")[0]
            XCTAssertTrue(names.contains(message + ".json") || names.contains(key + ".json"), "no reply to \(message)")
        }
    }

    func testTextsCrossTheBridgeByteForByte() throws {
        // Key order, spaces, "1.50" and a decomposed accent: a re-read entry would lose each of them.
        let entry = "{\"b\": 1.50,\"a\":\"e\u{301}\",\"c\":\"/\\u00e9\\n\"}"
        let message = try BridgeMessage(body: ["v": 1, "type": "ecrire", "entree": entry], from: page)
        guard case .string(let kept)? = message.fields["entree"] else { return XCTFail("entree is not a text") }
        XCTAssertEqual(Array(kept.utf8), Array(entry.utf8))
        let back = try XCTUnwrap(try JSONSerialization.jsonObject(with: message.json()) as? [String: Any])
        XCTAssertEqual(try Array(XCTUnwrap(back["entree"] as? String).utf8), Array(entry.utf8))
    }

    func testTrueIsNotOne() throws {
        let message = try BridgeMessage(json: Data(#"{"v":1,"type":"t","a":true,"b":1,"c":1.5,"d":null}"#.utf8))
        XCTAssertEqual(message.fields, ["a": .bool(true), "b": .integer(1), "c": .number(1.5), "d": .null])
    }

    func testMessageFromAForeignFrameIsRefused() {
        let foreign = [BridgeSender(isMainFrame: false, scheme: "kanevas-local", host: "localhost"),
                       BridgeSender(isMainFrame: false, scheme: "", host: ""),
                       BridgeSender(isMainFrame: true, scheme: "https", host: "localhost"),
                       BridgeSender(isMainFrame: true, scheme: "kanevas-local", host: "elsewhere")]
        for sender in foreign {
            // Refused as foreign even when malformed: the sender is judged before the message.
            for body in [["v": 1, "type": "ecrire"], ["nothing": true]] as [[String: Any]] {
                XCTAssertThrowsError(try BridgeMessage(body: body, from: sender)) {
                    XCTAssertEqual($0 as? BridgeRefusal, .foreignFrame, "\(sender)")
                }
            }
        }
        XCTAssertNoThrow(try BridgeMessage(body: ["v": 1, "type": "ecrire"], from: page))
    }

    func testUnknownVersionAndBadEnvelopesAreRefused() {
        func refusal(_ body: Any) -> BridgeRefusal? {
            do { _ = try BridgeMessage(body: body, from: page); return nil } catch { return error as? BridgeRefusal }
        }
        XCTAssertEqual(refusal(["v": 2, "type": "ecrire"]), .unknownVersion)
        XCTAssertEqual(refusal(["v": "1", "type": "ecrire"]), .unknownVersion)
        XCTAssertEqual(refusal(["v": true, "type": "ecrire"]), .unknownVersion)
        XCTAssertEqual(refusal(["type": "ecrire"]), .malformed)
        XCTAssertEqual(refusal(["v": 1]), .malformed)
        XCTAssertEqual(refusal(["v": 1, "type": ""]), .malformed)
        XCTAssertEqual(refusal(["v": 1, "type": 3]), .malformed)
        XCTAssertEqual(refusal("ecrire"), .malformed)
        XCTAssertEqual(refusal(["v": 1, "type": "ecrire", "le": Date()]), .malformed)
        XCTAssertEqual(refusal(["v": 1, "type": "ecrire", "x": Double.nan]), .malformed)
        XCTAssertThrowsError(try BridgeMessage(json: Data("{".utf8)))
    }
}
