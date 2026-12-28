import XCTest
import KanevasCore

/// What the players' screen is given, from the examples of the contract.
final class PlayersViewTests: XCTestCase {
    private func example(_ name: String) throws -> BridgeMessage {
        let fixtures = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Fixtures", withExtension: nil))
        return try BridgeMessage(json: Data(contentsOf: fixtures.appendingPathComponent("pont/\(name).json")))
    }

    private func changed(_ field: String, to value: JSONValue?) throws -> BridgeMessage {
        var fields = try example("joueurs").fields
        fields[field] = value
        return BridgeMessage(type: "joueurs", fields: fields)
    }

    func testTheEventIsTheOneOfTheContract() throws {
        for name in ["joueurs", "joueurs--artefact"] {
            let event = try example("evenements/" + name.replacingOccurrences(of: "joueurs", with: "vue"))
            XCTAssertEqual(try PlayersView(example(name)).event, event, name)
        }
    }

    func testNoPrintIsEverHandedToThePage() throws {
        let text = String(decoding: try PlayersView(example("joueurs")).event.json(), as: UTF8.self)
        XCTAssertTrue(text.contains("jlm3tvui0"))
        XCTAssertFalse(text.contains(String(repeating: "0003", count: 16)))
    }

    func testOnlyTheTokensOfTheViewLeadToAMedium() throws {
        let view = try PlayersView(example("joueurs"))
        XCTAssertEqual(view.print(ofToken: "jlm3tvui0"), String(repeating: "0003", count: 16))
        XCTAssertNil(view.print(ofToken: String(repeating: "0003", count: 16)), "a print is an address for the game master only")
        XCTAssertNil(view.print(ofToken: "jinconnu0"))
        XCTAssertNil(try PlayersView(example("joueurs--artefact")).print(ofToken: "jlm3tvui0"), "the view before")
    }

    func testOnlyTheDisplayOfTheViewLeadsToItsArchive() throws {
        let view = try PlayersView(example("joueurs--artefact")), print = String(repeating: "000d", count: 16)
        XCTAssertEqual(view.print(ofDisplay: "tableau-de-course"), print)
        for other in [print, "autre-tableau", ""] { XCTAssertNil(view.print(ofDisplay: other), other) }
        XCTAssertNil(view.print(ofToken: "tableau-de-course"))
        XCTAssertNil(try PlayersView(example("joueurs")).print(ofDisplay: "tableau-de-course"), "the view before")
    }

    func testAMessageOutOfTheContractIsRefused() throws {
        let print = JSONValue.string(String(repeating: "a", count: 64))
        let wrong: [(String, JSONValue?)] = [
            ("vue", nil), ("vue", .string("{}")), ("vue", .null), ("medias", nil), ("medias", .array([])),
            ("medias", .object(["../secret": print])), ("medias", .object(["": print])), ("medias", .object(["jeton\n": print])),
            ("medias", .object(["jeton": .string("../../table.sqlite")])), ("medias", .object(["jeton": .null])),
            ("artefacts", nil), ("artefacts", .object(["tableau": .string("A")])), ("artefacts", .object(["": print])),
            ("artefacts", .object([String(repeating: "x", count: 65): print])), ("partie", .string("7.essai.b3")),
        ]
        for (field, value) in wrong {
            XCTAssertThrowsError(try PlayersView(changed(field, to: value)), "\(field): \(String(describing: value))") {
                XCTAssertEqual($0 as? BridgeRefusal, .malformed)
            }
        }
        XCTAssertNoThrow(try PlayersView(changed("medias", to: .object([:]))))
    }
}
