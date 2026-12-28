import XCTest
@testable import KanevasCore

final class BridgeMessageTests: XCTestCase {
    private let page = BridgeSender(isMainFrame: true, scheme: "kanevas-local", host: "localhost")

    /// The examples shared with the site, one message per file.
    private func examples() throws -> [URL] {
        let folder = Bundle(for: Self.self).url(forResource: "Fixtures", withExtension: nil)?.appendingPathComponent("pont")
        return try FileManager.default.contentsOfDirectory(at: XCTUnwrap(folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
    }

    /// The same document with its keys sorted and its spaces gone: written by Foundation, not by the code under test.
    private func canonical(_ json: Data) throws -> String {
        let value = try JSONSerialization.jsonObject(with: json)
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    func testEveryExampleOfTheBridgeDecodesAndEncodesBackToItself() throws {
        let files = try examples()
        XCTAssertGreaterThanOrEqual(files.count, 2, "no example of the bridge in the test bundle")
        for file in files {
            let original = try Data(contentsOf: file)
            let message = try BridgeMessage(json: original)
            XCTAssertEqual(try canonical(message.json()), try canonical(original), file.lastPathComponent)
            // The same through the values WebKit hands over, and back to the page.
            let posted = try BridgeMessage(body: JSONSerialization.jsonObject(with: original), from: page)
            let returned = try JSONSerialization.data(withJSONObject: posted.envelope.foundation)
            XCTAssertEqual(try canonical(returned), try canonical(original), file.lastPathComponent)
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
