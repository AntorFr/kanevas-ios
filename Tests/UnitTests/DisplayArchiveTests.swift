import XCTest
@testable import KanevasCore

/// The archives of the animated displays (AD-table-11): read as they are, and served to a frame that reaches nothing.
final class DisplayArchiveTests: XCTestCase {
    // Written by the `zipfile` of Python, not by this repository: the page packed, the script stored, a note at the end.
    static let flat = Data(base64Encoded: """
        UEsDBBQAAAAIAACoZl73ocSwKAAAACoAAAAOAAAAbWFuaWZlc3RlLmpzb26rVirJLClKVbJS8klUSE4sKklV0lFKzQMKgcQy81JSK/QySnJzlG\
        oBUEsDBBQAAAAIAACoZl4kuG8mEgAAAPkAAAAKAAAAaW5kZXguaHRtbLPJMLRLKirNTVUYOaSNPtDTAFBLAwQUAAAAAAAAqGZe/Fj/JwkAAAAJ\
        AAAACwAAAGpzL2VjcmFuLmpzZXhwb3J0IHt9UEsDBBQAAAgAAACoZl5J+7msBgAAAAYAAAAQAAAAaW1hZ2VzL8OpdMOpLnN2ZzxzdmcvPlBLAw\
        QUAAAACAAAqGZeAAAAAAIAAAAAAAAACAAAAHZpZGUuY3NzAwBQSwECFAMUAAAACAAAqGZe96HEsCgAAAAqAAAADgAAAAAAAAAAAAAAgAEAAAAA\
        bWFuaWZlc3RlLmpzb25QSwECFAMUAAAACAAAqGZeJLhvJhIAAAD5AAAACgAAAAAAAAAAAAAAgAFUAAAAaW5kZXguaHRtbFBLAQIUAxQAAAAAAA\
        CoZl78WP8nCQAAAAkAAAALAAAAAAAAAAAAAACAAY4AAABqcy9lY3Jhbi5qc1BLAQIUAxQAAAgAAACoZl5J+7msBgAAAAYAAAAQAAAAAAAAAAAA\
        AACAAcAAAABpbWFnZXMvw6l0w6kuc3ZnUEsBAhQDFAAAAAgAAKhmXgAAAAACAAAAAAAAAAgAAAAAAAAAAAAAAIAB9AAAAHZpZGUuY3NzUEsFBg\
        AAAAAFAAUAIQEAABwBAAAIAHVuZSBub3Rl
        """)!
    // Its first page is in a folder, and its name has a space.
    static let deep = Data(base64Encoded: """
        UEsDBBQAAAAAAACoZl7wSLKDIAAAACAAAAAOAAAAbWFuaWZlc3RlLmpzb257ImVudHJlZSI6InBhZ2VzL2xhIGNhcnRlLmh0bWwifVBLAwQUAA\
        AAAAAAqGZe2gMj8w4AAAAOAAAAEwAAAHBhZ2VzL2xhIGNhcnRlLmh0bWw8aDE+Y2FydGU8L2gxPlBLAQIUAxQAAAAAAACoZl7wSLKDIAAAACAA\
        AAAOAAAAAAAAAAAAAACAAQAAAABtYW5pZmVzdGUuanNvblBLAQIUAxQAAAAAAACoZl7aAyPzDgAAAA4AAAATAAAAAAAAAAAAAACAAUwAAABwYW\
        dlcy9sYSBjYXJ0ZS5odG1sUEsFBgAAAAACAAIAfQAAAIsAAAAAAA==
        """)!

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("display-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.flat.write(to: folder.appendingPathComponent("flat"))
        try Self.deep.write(to: folder.appendingPathComponent("deep"))
        try Data("not an archive".utf8).write(to: folder.appendingPathComponent("sound"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testAnArchiveIsReadPackedOrNot() throws {
        let archive = try XCTUnwrap(DisplayArchive(Self.flat))
        XCTAssertEqual(archive.entry, "index.html")
        XCTAssertEqual(archive.file("index.html"), Data(("<h1>" + String(repeating: "brume ", count: 40) + "</h1>").utf8))
        XCTAssertEqual(archive.file("js/ecran.js"), Data("export {}".utf8))
        XCTAssertEqual(archive.file("vide.css"), Data())
        XCTAssertEqual(archive.file("images/e\u{301}te\u{301}.svg"), Data("<svg/>".utf8), "the accent, spelled the other way")
        for absent in ["", "js", "js/", "../index.html", "/index.html", "INDEX.HTML"] { XCTAssertNil(archive.file(absent), absent) }
    }

    /// Cut or altered anywhere, it is read in part or not at all, and never brings the app down.
    func testADamagedArchiveIsOnlyAbsent() {
        XCTAssertNil(DisplayArchive(Data()))
        for length in 0..<Self.flat.count { XCTAssertNil(DisplayArchive(Self.flat.prefix(length)), "\(length)") }
        for place in 0..<Self.flat.count {
            for value: UInt8 in [0, 0x7f, 0xff] {
                var bytes = Self.flat
                bytes[place] = value
                guard let archive = DisplayArchive(bytes) else { continue }
                for name in ["index.html", "js/ecran.js", "vide.css"] { XCTAssertLessThan(archive.file(name)?.count ?? 0, 100_000) }
            }
        }
        // A slice does not start at zero.
        let shifted = (Data([1, 2, 3]) + Self.flat).dropFirst(3)
        XCTAssertEqual(DisplayArchive(shifted)?.entry, "index.html")
    }

    func testTheRouterServesTheFilesOfADisplayInItsCage() throws {
        let page = ask("/_app/artefacts/flat/")
        XCTAssertEqual(page.status, 200)
        XCTAssertEqual(page.headers["Content-Type"], "text/html; charset=utf-8")
        XCTAssertEqual(ask("/_app/artefacts/flat").body, page.body)
        XCTAssertEqual(ask("/_app/artefacts/flat/index.html").body, page.body)
        let script = ask("/_app/artefacts/flat/js/ecran.js")
        XCTAssertEqual(script.headers["Content-Type"], "text/javascript; charset=utf-8")
        XCTAssertEqual(script.headers["Access-Control-Allow-Origin"], "*")
        let policy = try XCTUnwrap(page.headers["Content-Security-Policy"])
        for part in ["sandbox allow-scripts;", "default-src 'none'", "connect-src 'none'", "frame-ancestors kanevas-local:"] {
            XCTAssertTrue(policy.contains(part), part)
        }
        XCTAssertFalse(policy.contains("allow-same-origin"))
        XCTAssertFalse(policy.contains("\n"))
        // Nothing else is served this way, nor this way anything else.
        for address in ["/_app/artefacts", "/_app/artefacts/absent/", "/_app/artefacts/sound/", "/_app/artefacts/flat/absent.js",
                        "/_app/medias/flat"] {
            XCTAssertEqual(ask(address).status, 404, address)
        }
        XCTAssertEqual(ask("/_app/artefacts/flat/../../VERSION").status, 400)
    }

    func testAFirstPageInAFolderIsReachedAtItsOwnAddress() {
        guard case .data(let data) = ask("/_app/artefacts/deep/").body else { return XCTFail("no page") }
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("location.replace(\"./pages/la%20carte.html\")"))
        XCTAssertEqual(ask("/_app/artefacts/deep/pages/la%20carte.html").body, .data(Data("<h1>carte</h1>".utf8)))
    }

    private func ask(_ address: String) -> LocalResponse {
        let router = LocalRouter(site: folder, door: .players, display: { [folder] in
            LocalFile(url: folder!.appendingPathComponent($0), size: 0, type: "application/zip")
        })
        return router.answer(LocalRequest(method: "GET", url: URL(string: "kanevas-local://localhost" + address)!, range: nil))
    }
}
