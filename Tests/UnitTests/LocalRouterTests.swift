import XCTest
@testable import KanevasCore

final class LocalRouterTests: XCTestCase {
    private var folder: URL!
    private var site: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("router-\(UUID().uuidString)")
        site = folder.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: site.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try write("<html><head><!--KANEVAS_BOUCHON--></head><body>page</body></html>", "site/index.html")
        try write("export {}", "site/assets/index-abc.js")
        try write("0123456789", "site/assets/coeur_bg-abc.wasm")
        try write("{}", "site/site.webmanifest")
        try write("0.0.0", "site/VERSION")
        try write("secret", "secret.txt")
        try write("sound bytes", "sound")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(path))
    }

    private func ask(_ address: String, _ method: String = "GET", range: String? = nil, door: LocalRouter.Door = .gm,
                     media: @escaping (String) -> LocalFile? = { _ in nil }) -> LocalResponse {
        let url = URL(string: address.hasPrefix("/") ? "kanevas-local://localhost" + address : address)!
        return LocalRouter(site: site, door: door, media: media).answer(LocalRequest(method: method, url: url, range: range))
    }

    private func text(_ response: LocalResponse) -> String {
        guard case .data(let data) = response.body else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func testAnyPageAddressGetsTheIndexWithTheAppTag() {
        for address in ["/", "/index.html", "/table/seance/demo", "/VERSION"] {
            let response = ask(address)
            XCTAssertEqual(response.status, 200, address)
            XCTAssertEqual(response.headers["Content-Type"], "text/html; charset=utf-8", address)
            XCTAssertEqual(text(response),
                           "<html><head><meta name=\"kanevas-app\" content=\"mj\" /></head><body>page</body></html>", address)
            XCTAssertEqual(response.headers["Content-Length"], String(text(response).utf8.count), address)
            XCTAssertEqual(response.headers["Cache-Control"], "no-store", address)
        }
        XCTAssertTrue(text(ask("/", door: .players)).contains("content=\"joueurs\""))
    }

    func testSiteFilesCarryTheirTypeAndLength() {
        let wasm = ask("/assets/coeur_bg-abc.wasm")
        XCTAssertEqual(wasm.status, 200)
        XCTAssertEqual(wasm.headers["Content-Type"], "application/wasm")
        XCTAssertEqual(wasm.headers["Content-Length"], "10")
        XCTAssertEqual(wasm.headers["Accept-Ranges"], "bytes")
        XCTAssertEqual(wasm.body, .file(site.appendingPathComponent("assets/coeur_bg-abc.wasm"), offset: 0, length: 10))
        XCTAssertEqual(ask("/assets/index-abc.js").headers["Content-Type"], "text/javascript; charset=utf-8")
        XCTAssertEqual(ask("/site.webmanifest").headers["Content-Type"], "application/manifest+json")
    }

    func testMissingFileIsAPlain404NeverTheIndex() {
        for address in ["/assets/absent.js", "/assets/absent", "/assets", "/absent.png"] {
            let response = ask(address)
            XCTAssertEqual(response.status, 404, address)
            XCTAssertEqual(response.headers["Content-Type"], "application/json; charset=utf-8", address)
            XCTAssertFalse(text(response).contains("<html>"), address)
        }
    }

    func testRangeIsAnswered206() {
        let response = ask("/assets/coeur_bg-abc.wasm", range: "bytes=2-5")
        XCTAssertEqual(response.status, 206)
        XCTAssertEqual(response.headers["Content-Range"], "bytes 2-5/10")
        XCTAssertEqual(response.headers["Content-Length"], "4")
        XCTAssertEqual(response.body, .file(site.appendingPathComponent("assets/coeur_bg-abc.wasm"), offset: 2, length: 4))
        let outside = ask("/assets/coeur_bg-abc.wasm", range: "bytes=10-")
        XCTAssertEqual(outside.status, 416)
        XCTAssertEqual(outside.headers["Content-Range"], "bytes */10")
        XCTAssertEqual(outside.body, .none)
    }

    func testHeadHasTheHeadersOfGetAndNoBody() {
        for address in ["/", "/assets/coeur_bg-abc.wasm", "/healthz", "/assets/absent.js"] {
            let get = ask(address), head = ask(address, "HEAD")
            XCTAssertEqual(head.status, get.status, address)
            XCTAssertEqual(head.headers, get.headers, address)
            XCTAssertEqual(head.body, .none, address)
        }
        XCTAssertEqual(ask("/assets/coeur_bg-abc.wasm", "HEAD", range: "bytes=0-1").status, 200)
    }

    func testOtherMethodsAreRefusedEverywhere() {
        for method in ["POST", "PUT", "PATCH", "DELETE", "OPTIONS"] {
            for address in ["/", "/api/moi", "/assets/index-abc.js", "/healthz"] {
                let response = ask(address, method)
                XCTAssertEqual(response.status, 405, "\(method) \(address)")
                XCTAssertEqual(response.headers["Allow"], "GET, HEAD")
            }
        }
    }

    func testServerAddressesAnswerOfflineNever401() {
        for address in ["/api", "/api/moi", "/api/univers/1/fiches", "/api/plan.json"] {
            let response = ask(address)
            XCTAssertEqual(response.status, 404, address)
            XCTAssertTrue(text(response).contains("\"code\":\"hors_ligne\""), address)
        }
        XCTAssertEqual(ask("/healthz").status, 200)
        XCTAssertEqual(text(ask("/healthz")), #"{"ok":true}"#)
    }

    func testNothingOutsideTheSiteIsServed() {
        for address in ["/../secret.txt", "/assets/../../secret.txt", "/assets/%2e%2e/%2e%2e/secret.txt",
                        "/assets/..%2f..%2fsecret.txt", "/assets/x%00.js", "/./secret.txt"] {
            let response = ask(address)
            XCTAssertEqual(response.status, 400, address)
            XCTAssertFalse(text(response).contains("secret\""), address)
        }
        XCTAssertEqual(ask("kanevas-local://elsewhere/index.html").status, 404)
        XCTAssertEqual(ask("https://localhost/index.html").status, 404)
    }

    func testMediaComeFromTheLookupGivenToTheView() {
        let file = LocalFile(url: folder.appendingPathComponent("sound"), size: 11, type: "audio/mpeg")
        let media: (String) -> LocalFile? = { $0 == "known" ? file : nil }
        let response = ask("/_app/medias/known", range: "bytes=-5", media: media)
        XCTAssertEqual(response.status, 206)
        XCTAssertEqual(response.headers["Content-Type"], "audio/mpeg")
        XCTAssertEqual(response.body, .file(file.url, offset: 6, length: 5))
        XCTAssertEqual(ask("/_app/medias/unknown", media: media).status, 404)
        XCTAssertEqual(ask("/_app/v1/parties/1", media: media).status, 404)
        XCTAssertEqual(ask("/_app/medias/known", door: .players).status, 404)
    }

    func testNavigationStaysOnTheLocalPages() {
        func decide(_ address: String, main: Bool = true, new: Bool = false) -> LocalAddress.Decision {
            LocalAddress.decide(url: URL(string: address), isMainFrame: main, isNewWindow: new)
        }
        XCTAssertEqual(decide("kanevas-local://localhost/table/seance/demo"), .allow)
        XCTAssertEqual(decide("kanevas-local://elsewhere/"), .refuse)
        XCTAssertEqual(decide("https://example.org/"), .openExternally)
        XCTAssertEqual(decide("https://example.org/", main: false, new: true), .openExternally)
        XCTAssertEqual(decide("mailto:someone@example.org"), .openExternally)
        XCTAssertEqual(decide("file:///etc/hosts"), .refuse)
        XCTAssertEqual(decide("kanevas-local://localhost/joueurs", main: false, new: true), .refuse)
        XCTAssertEqual(decide("about:srcdoc", main: false), .allow)
        XCTAssertEqual(decide("https://example.org/", main: false), .refuse)
    }
}
