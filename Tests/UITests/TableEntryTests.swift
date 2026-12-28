import XCTest

/// The way into the table mode (AD-table-10), with the real Keychain: without a token nothing shows, a token the site refuses
/// is not kept, and with one the table opens, without a network too. The site is a server of the test.
final class TableEntryTests: XCTestCase {
    private var folder: URL!
    private let server = StatusServer()
    private let token = "kvs_essai_un-secret-bien-garde"

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("entree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
        <!doctype html><html><head><!--KANEVAS_BOUCHON--></head><body><p id="t"></p><script type="module">
        const e = await webkit.messageHandlers.kanevas.postMessage({ v: 1, type: 'etat' });
        document.getElementById('t').textContent = 'table: ' + e.jeton + ' ' + e.univers;
        </script><button onclick="history.pushState(null, '', '/table/7/une-seance')">jouer</button></body></html>
        """.utf8).write(to: folder.appendingPathComponent("index.html"))
        try server.start(status: 404, body: "rien ici")
        server.require(token: token)
        server.serve("<h1>accueil</h1><a href='/univers/les-confins'>univers</a>", at: "/")
        server.serve("<h1>univers</h1><a href='/univers/les-confins/fiches/1'>fiche</a> <a href='/compte/jetons'>jetons</a>", at: "/univers/les-confins")
        server.serve("<h1>fiche</h1><a href='/'>retour</a>", at: "/univers/les-confins/fiches/1")
        server.serve("<h1>jetons</h1><a href='/'>retour</a>", at: "/compte/jetons")
        server.serve("{\"univers\":{\"id\":7,\"nom\":\"Les confins\"}}", at: "/api/v1/univers/les-confins")
    }

    override func tearDown() {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheTableOpensOnceATokenIsKept() throws {
        var app = launch()
        let open = app.buttons["openTable"], tokens = app.buttons["tableToken"]
        expectPage("accueil", in: app, timeout: 30)
        XCTAssertTrue(app.staticTexts["may sleep"].exists, app.debugDescription)
        // A test cut before its end left its token: another port is another site, so it does not show here.
        XCTAssertFalse(open.exists)
        XCTAssertFalse(tokens.exists)
        app.webViews.links["univers"].tap()
        expectPage("univers", in: app)
        app.webViews.links["jetons"].tap()
        XCTAssertTrue(tokens.waitForExistence(timeout: 10), app.debugDescription)
        attachScreenshot("table-token-button", of: app)

        // The universe is the one the game master was in; a token the site refuses is not kept, nor one without the tool.
        tokens.tap()
        XCTAssertTrue(app.textFields["universeField"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.textFields["universeField"].value as? String, "les-confins")
        try save("kvs_faux", in: app, says: "refuse ce jeton")
        try save(token, in: app, says: "l’outil « Séance »")
        attachScreenshot("table-token-refused", of: app)
        server.serve("{\"seances\":[],\"curseur\":null}", at: "/api/v1/univers/7/outils/table/seance/seances")
        app.buttons["saveToken"].tap()
        XCTAssertTrue(app.textFields["universeField"].waitForNonExistence(timeout: 10), app.debugDescription)

        // On the home of the site and of a universe, not over the buttons of a page.
        expectPage("jetons", in: app)
        app.webViews.links["retour"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        expectPage("accueil", in: app)
        app.webViews.links["univers"].tap()
        expectPage("univers", in: app)
        app.webViews.links["fiche"].tap()
        XCTAssertTrue(open.waitForNonExistence(timeout: 10))
        expectPage("fiche", in: app)
        app.webViews.links["retour"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)

        // The table, and back: no way out over a session.
        attachScreenshot("table-entry", of: app)
        open.tap()
        XCTAssertTrue(app.webViews.staticTexts["table: true 7"].waitForExistence(timeout: 20), app.debugDescription)
        let leave = app.buttons["leaveTable"]
        XCTAssertTrue(leave.waitForExistence(timeout: 10))
        attachScreenshot("table-home", of: app)
        app.webViews.buttons["jouer"].tap()
        XCTAssertTrue(leave.waitForNonExistence(timeout: 10))
        // As long as the table is open the iPad does not go to sleep, back from another app too.
        XCTAssertTrue(app.staticTexts["stays awake"].waitForExistence(timeout: 5), app.debugDescription)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.staticTexts["stays awake"].waitForExistence(timeout: 10), app.debugDescription)
        app.terminate()

        // The site out of reach: the way in stays, over « Kanevas is unreachable ».
        let port = server.port
        server.stop()
        app = launch(port: port)
        XCTAssertTrue(app.staticTexts["unreachableMessage"].waitForExistence(timeout: 30), app.debugDescription)
        attachScreenshot("table-entry-unreachable", of: app)
        app.buttons["openTable"].tap()
        XCTAssertTrue(app.webViews.staticTexts["table: true 7"].waitForExistence(timeout: 20), app.debugDescription)

        // Back on the site, the token leaves the device, and the way in with it.
        try server.start(status: 404, body: "rien ici", port: port)
        app.buttons["leaveTable"].tap()
        XCTAssertTrue(app.staticTexts["may sleep"].waitForExistence(timeout: 30), "the site keeps the iPad awake")
        expectPage("accueil", in: app, timeout: 30)
        app.webViews.links["univers"].tap()
        expectPage("univers", in: app)
        app.webViews.links["jetons"].tap()
        XCTAssertTrue(app.buttons["tableToken"].waitForExistence(timeout: 10))
        app.buttons["tableToken"].tap()
        XCTAssertTrue(app.buttons["removeToken"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.debugDescription.contains(token), "the token is shown again")
        app.buttons["removeToken"].tap()
        XCTAssertTrue(app.buttons["removeToken"].waitForNonExistence(timeout: 10))
        expectPage("jetons", in: app)
        app.webViews.links["retour"].tap()
        XCTAssertTrue(app.webViews.staticTexts["accueil"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["openTable"].exists)
    }

    /// Waits for the page of this title, at the place where it is drawn: do it before touching a link. Just after a page has
    /// loaded, the web view can report its elements without the top safe area inset, above where they show, and a tap aimed
    /// there lands beside the link. The label of `-KANEVAS_SHOW_SLEEP` starts at that inset, and no page content is above it.
    private func expectPage(_ title: String, in app: XCUIApplication, timeout: TimeInterval = 10,
                            file: StaticString = #filePath, line: UInt = #line) {
        let heading = app.webViews.otherElements[title].firstMatch, inset = app.staticTexts["may sleep"]
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            heading.exists && inset.exists && heading.frame.minY >= inset.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: timeout), .completed, app.debugDescription, file: file, line: line)
    }

    private func launch(port: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE_SITE", folder.path, "-KANEVAS_TABLE_BASE", folder.appendingPathComponent("base").path,
                                "-KANEVAS_SHOW_SLEEP"]
        app.launch(pointingAt: URL(string: "http://127.0.0.1:\(port ?? server.port)/")!)
        return app
    }

    private func save(_ value: String, in app: XCUIApplication, says words: String) throws {
        let field = app.secureTextFields["tokenField"]
        field.tap()
        if let typed = field.value as? String, typed.contains("•") {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
        }
        field.typeText(value)
        app.buttons["saveToken"].tap()
        let said = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 20), app.debugDescription)
    }
}
