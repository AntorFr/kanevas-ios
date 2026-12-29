import XCTest

/// The way into the table mode (AD-table-10): the account signed in on the site decides, or a session already on the iPad, and
/// the table opens without a network. The site is a server of the test.
final class TableEntryTests: XCTestCase {
    private var folder: URL!
    private let server = StatusServer()
    private let list = "/api/univers/7/outils/table/seance/seances"

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("entree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileSession(in: folder, media: [:])
        try Data("""
        <!doctype html><html><head><!--KANEVAS_BOUCHON--></head><body><p id="t"></p><p id="s"></p><script type="module">
        const pont = (type, champs) => webkit.messageHandlers.kanevas.postMessage({ v: 1, type, ...champs });
        const lire = async () => { let dit;
          try { dit = (await pont('seances_serveur', { univers: 7 })).reponse; } catch (e) { dit = e.message; }
          document.getElementById('s').textContent = 'serveur: ' + dit; };
        window.__kanevas = { recevoir: (e) => { if (e.type === 'reprise') lire(); } };
        await pont('seances');
        document.getElementById('t').textContent = 'table: ' + (await pont('etat')).univers;
        await lire();
        </script><button onclick="history.pushState(null, '', '/table/7/une-seance')">jouer</button></body></html>
        """.utf8).write(to: folder.appendingPathComponent("index.html"))
        try server.start(status: 404, body: "rien ici")
        server.requireSession()
        server.serve("<h1>accueil</h1><a href='/univers/les-confins'>univers</a> <a href='/connexion'>connexion</a>", at: "/")
        server.serve("<h1>connexion</h1><a href='/'>retour</a>", at: "/connexion")
        server.serve("<h1>univers</h1><a href='/univers/les-confins/fiches/1'>fiche</a> <a href='/'>retour</a>", at: "/univers/les-confins")
        server.serve("<h1>fiche</h1><a href='/'>retour</a>", at: "/univers/les-confins/fiches/1")
        server.serve("{\"seances\":[],\"curseur\":null}", at: list)
        account("mj")
    }

    override func tearDown() {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    /// The role of the account in the universe, by its key and by its number.
    private func account(_ role: String) {
        for universe in ["les-confins", "7"] {
            server.serve("{\"id\":7,\"nom\":\"Les confins\",\"role\":\"\(role)\"}", at: "/api/univers/\(universe)")
        }
    }

    func testTheGameMasterPlaysWithoutAConnectionWithTheAccountOfTheSite() throws {
        var app = launch()
        let open = app.buttons["openTable"]
        expectPage("accueil", in: app, timeout: 30)
        XCTAssertTrue(app.staticTexts["may sleep"].exists, app.debugDescription)

        // Nobody signed in, then a player: nothing shows.
        follow("univers", to: "univers", in: app)
        XCTAssertFalse(open.waitForExistence(timeout: 3))
        account("joueur")
        follow("retour", to: "accueil", in: app)
        follow("connexion", to: "connexion", in: app)
        follow("retour", to: "accueil", in: app)
        follow("univers", to: "univers", in: app)
        XCTAssertFalse(open.waitForExistence(timeout: 3))

        // The game master, on the home of the universe and there only while the iPad holds no session.
        account("mj")
        follow("retour", to: "accueil", in: app)
        XCTAssertFalse(open.waitForExistence(timeout: 2))
        follow("univers", to: "univers", in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(open.label, "Table de jeu hors connexion")
        attachScreenshot("table-entry", of: app)
        follow("fiche", to: "fiche", in: app)
        XCTAssertTrue(open.waitForNonExistence(timeout: 10))
        follow("retour", to: "accueil", in: app)
        follow("univers", to: "univers", in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 10))

        // The table, without a word about a token, and back: no way out over a session.
        open.tap()
        XCTAssertTrue(app.webViews.staticTexts["table: 7"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.webViews.staticTexts["serveur: {\"seances\":[],\"curseur\":null}"].waitForExistence(timeout: 20), app.debugDescription)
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

        // The site out of reach, a session on the iPad: neither the network nor an account is needed.
        let port = server.port
        server.stop()
        app = launch(port: port)
        XCTAssertTrue(app.staticTexts["unreachableMessage"].waitForExistence(timeout: 30), app.debugDescription)
        attachScreenshot("table-entry-unreachable", of: app)
        app.buttons["openTable"].tap()
        XCTAssertTrue(app.webViews.staticTexts["serveur: hors_reseau"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.alerts.firstMatch.exists, "no network is not a refused account")

        // Back on the site, which the session of the iPad opens the table from, whoever is signed in.
        try server.start(status: 404, body: "rien ici", port: port)
        server.endSession()
        app.buttons["leaveTable"].tap()
        XCTAssertTrue(app.staticTexts["may sleep"].waitForExistence(timeout: 30), "the site keeps the iPad awake")
        expectPage("accueil", in: app, timeout: 30)
        XCTAssertTrue(app.buttons["openTable"].waitForExistence(timeout: 10), app.debugDescription)

        // The connection to the site ended: the app says it, and signs in again without leaving the table.
        app.buttons["openTable"].tap()
        let alert = app.alerts["Votre connexion au site a expiré"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20), app.debugDescription)
        attachScreenshot("table-signed-out", of: app)
        alert.buttons["Plus tard"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["serveur: jeton_refuse"].waitForExistence(timeout: 10))
        app.buttons["leaveTable"].tap()
        XCTAssertTrue(app.buttons["openTable"].waitForExistence(timeout: 30), app.debugDescription)
        app.buttons["openTable"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 20), app.debugDescription)
        alert.buttons["Se connecter"].tap()
        let link = app.webViews.links["connexion"]
        XCTAssertTrue(link.waitForExistence(timeout: 20), app.debugDescription)
        attachScreenshot("table-sign-in", of: app)
        link.tap()
        XCTAssertTrue(link.waitForNonExistence(timeout: 20), "the sheet stays once signed in")
        XCTAssertTrue(app.webViews.staticTexts["serveur: {\"seances\":[],\"curseur\":null}"].waitForExistence(timeout: 20), app.debugDescription)
    }

    private func follow(_ link: String, to page: String, in app: XCUIApplication) {
        app.webViews.links[link].tap()
        expectPage(page, in: app)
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
                                "-KANEVAS_TABLE_SEED", folder.appendingPathComponent("depart.json").path, "-KANEVAS_SHOW_SLEEP"]
        app.launch(pointingAt: URL(string: "http://127.0.0.1:\(port ?? server.port)/")!)
        return app
    }
}
