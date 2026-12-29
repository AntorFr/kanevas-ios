import XCTest

/// The players' screen while the game master plays on the site (AD-table-12): it shows the page of the players, and black
/// whenever that page is not there. The site is a server of the test; half of the iPad stands for the television.
final class SitePlayersTests: XCTestCase {
    private let server = StatusServer()
    private let root = "/univers/les-confins/outils/table/seance"
    private let drawn = "<title>joueurs</title><div data-ecran='seance-affichage'><main class='ts-affichage'><p>la vue des joueurs</p></main></div>"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try server.start(status: 404, body: "rien ici")
        server.serve("""
        <h1>seances</h1><script>const aller = (fin) => history.pushState(null, '', '\(root)' + fin)</script>
        <button onclick="aller('/le-phare-1/jeu')">jouer</button> <button onclick="aller('/la-pluie/jeu')">autre</button>
        <button onclick="aller('')">sortir</button><p>le secret du MJ</p>
        """, at: root)
        server.serve(drawn, at: root + "/le-phare-1/affichage")
    }

    override func tearDown() { server.stop() }

    func testTheTelevisionShowsThePlayersPageWhileTheSiteIsPlaying() {
        let app = launch()
        let view = app.webViews.staticTexts["la vue des joueurs"], secrets = app.webViews.staticTexts.matching(identifier: "le secret du MJ")
        let before = app.webViews.count
        app.buttons["fakeScreen"].tap()
        XCTAssertFalse(view.waitForExistence(timeout: 3), "the list of the sessions is not a game")
        XCTAssertEqual(app.webViews.count, before, "the television mirrors the iPad")
        XCTAssertTrue(app.staticTexts["may sleep"].exists)

        app.webViews.buttons["jouer"].tap()
        XCTAssertTrue(view.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["stays awake"].waitForExistence(timeout: 5))
        XCTAssertEqual(secrets.count, 1, "the game master's page is on the iPad alone")
        attachScreenshot("site-players", of: app)

        // Plugged again: it is back without a gesture.
        app.buttons["fakeScreen"].tap()
        XCTAssertTrue(view.waitForNonExistence(timeout: 10))
        app.buttons["fakeScreen"].tap()
        XCTAssertTrue(view.waitForExistence(timeout: 20), app.debugDescription)

        app.webViews.buttons["sortir"].tap()
        XCTAssertTrue(view.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["may sleep"].waitForExistence(timeout: 5))
    }

    /// Whatever the site answers instead of the players' view, the television is black, then finds the view by itself.
    func testTheTelevisionIsBlackUntilTheViewIsThere() {
        let page = root + "/le-phare-1/affichage"
        server.serve("<p>une panne du site</p>", at: page, status: 500)
        server.serve("<p>la page de connexion</p>", at: "/connexion")
        let app = launch()
        app.buttons["fakeScreen"].tap()
        app.webViews.buttons["jouer"].tap()
        let view = app.webViews.staticTexts["la vue des joueurs"]
        func isBlack(_ words: String, _ why: String) {
            XCTAssertFalse(app.webViews.staticTexts[words].waitForExistence(timeout: 7), why)
            XCTAssertFalse(view.exists, why)
            XCTAssertTrue(isTelevisionBlack(app), why)
        }
        isBlack("une panne du site", "an error")
        // A page of the site that is not the players' view: the shell of the site, say.
        server.serve("<style>body{background:#fff}</style><p>le secret du MJ</p>", at: page)
        XCTAssertTrue(app.webViews.staticTexts["le secret du MJ"].exists, "the iPad's own")
        Thread.sleep(forTimeInterval: 6)
        XCTAssertEqual(app.webViews.staticTexts.matching(identifier: "le secret du MJ").count, 1, "it is on the television")
        XCTAssertTrue(isTelevisionBlack(app))
        attachScreenshot("site-players-black", of: app)
        server.requireSession(behind: [page])
        app.buttons["fakeScreen"].tap()
        app.buttons["fakeScreen"].tap()
        isBlack("la page de connexion", "signed out")

        // The site is well again.
        server.requireSession()
        server.serve(drawn, at: page)
        XCTAssertTrue(view.waitForExistence(timeout: 20), app.debugDescription)
        // Another session: never the view of the one before.
        app.webViews.buttons["autre"].tap()
        XCTAssertTrue(view.waitForNonExistence(timeout: 10))
        XCTAssertTrue(isTelevisionBlack(app))
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE_FAKE_SCREEN", "-KANEVAS_SHOW_SLEEP"]
        app.launch(pointingAt: URL(string: "http://127.0.0.1:\(server.port)\(root)")!)
        XCTAssertTrue(app.webViews.buttons["jouer"].waitForExistence(timeout: 30), app.debugDescription)
        return app
    }

    /// The lower half of the iPad, but for its edges: nothing but black.
    private func isTelevisionBlack(_ app: XCUIApplication) -> Bool {
        guard let image = app.screenshot().image.cgImage else { return false }
        let width = 40, height = 40
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        for y in 24..<37 { for x in 4..<36 where (0..<3).contains(where: { pixels[(y * width + x) * 4 + $0] > 8 }) { return false } }
        return true
    }
}
