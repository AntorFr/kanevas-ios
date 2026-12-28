import XCTest
@testable import KanevasCore

final class PackageManifestTests: XCTestCase {
    private let sha = String(repeating: "9f", count: 32)

    private func package(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var body: [String: Any] = [
            "version_format": 1, "version_kanevas": "0.80.0", "empreinte": String(repeating: "5b", count: 16),
            "seance": ["cle": "le-phare-1", "titre": "Le phare", "serie": "", "statut": "ouverte", "version": 4],
            "scenes": [["cle": "quai", "html": "<p>…</p>"]], "etats": ["fil": ["etat": [:]]],
            "medias": [["sha256": sha, "taille": 482_113, "type": "image/jpeg", "extension": "jpg", "adresse": "/api/v1/x"]],
            "manques": [["quoi": "son", "cle": "sirene", "ou": "quai"]],
        ]
        change(&body)
        return try JSONSerialization.data(withJSONObject: body)
    }

    private func refusal(_ json: Data) -> PackageManifest.Refusal? {
        do { _ = try PackageManifest(json: json); return nil } catch { return error as? PackageManifest.Refusal }
    }

    func testReadsVersionsMediaAndGaps() throws {
        let manifest = try PackageManifest(json: package())
        XCTAssertEqual(manifest.format, 1)
        XCTAssertEqual(manifest.kanevasVersion, "0.80.0")
        XCTAssertEqual(manifest.fingerprint, String(repeating: "5b", count: 16))
        XCTAssertEqual(manifest.sessionKey, "le-phare-1")
        XCTAssertEqual(manifest.title, "Le phare")
        XCTAssertEqual(manifest.media, [.init(sha256: sha, size: 482_113, type: "image/jpeg", fileExtension: "jpg", address: "/api/v1/x")])
        XCTAssertEqual(manifest.gaps, [.init(what: "son", key: "sirene", place: "quai")])
    }

    func testUnknownFormatIsSaidWhateverTheRestLooksLike() throws {
        XCTAssertEqual(refusal(try package { $0["version_format"] = 2 }), .unknownFormat(2))
        XCTAssertEqual(refusal(Data(#"{"version_format":7}"#.utf8)), .unknownFormat(7))
    }

    func testUnreadablePackageIsRefused() throws {
        XCTAssertEqual(refusal(Data("{".utf8)), .unreadable)
        XCTAssertEqual(refusal(Data("{}".utf8)), .unreadable)
        XCTAssertEqual(refusal(try package { $0["seance"] = nil }), .unreadable)
        XCTAssertEqual(refusal(try package { $0["empreinte"] = "../../x" }), .unreadable)
    }

    func testAMediumCannotNameAnotherFolder() throws {
        func medium(_ sha: String, _ ext: String) throws -> Data {
            try package { $0["medias"] = [["sha256": sha, "taille": 1, "type": "t", "extension": ext, "adresse": "/a"]] }
        }
        XCTAssertNil(refusal(try medium(sha, "")))
        XCTAssertEqual(refusal(try medium(sha, "jpg/../../x")), .unreadable)
        XCTAssertEqual(refusal(try medium("../" + sha.dropFirst(3), "jpg")), .unreadable)
        XCTAssertEqual(refusal(try medium(sha.uppercased(), "jpg")), .unreadable)
    }
}
