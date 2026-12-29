import XCTest
@testable import KanevasCore

/// Which page of the site plays a session, and the address of its players' screen (AD-table-12).
final class SessionAddressTests: XCTestCase {
    private let site = URL(string: "https://kanevas.example")!

    private func players(_ page: String) -> String? { SessionAddress.players(of: URL(string: page), site: site)?.absoluteString }

    func testTheGameScreenHasItsPlayersScreen() {
        let session = "https://kanevas.example/univers/les-confins/outils/table/seance/le-phare-1"
        XCTAssertEqual(players(session + "/jeu"), session + "/affichage")
        XCTAssertEqual(players(session + "/jeu?panneau=fil#suite"), session + "/affichage", "what the game master looks at stays theirs")
        XCTAssertEqual(players("https://kanevas.example/univers/7/outils/table/seance/caf%C3%A9%2F1/jeu"),
                       "https://kanevas.example/univers/7/outils/table/seance/caf%C3%A9%2F1/affichage")
    }

    func testNoOtherPageHasOne() {
        let root = "https://kanevas.example/univers/7/outils/table/seance"
        for page in [root, root + "/le-phare-1", root + "/le-phare-1/preparation", root + "/le-phare-1/affichage", root + "/le-phare-1/jeu/x",
                     "https://kanevas.example/", "https://kanevas.example/univers/7/outils/autre/seance/x/jeu",
                     "https://ailleurs.example/univers/7/outils/table/seance/x/jeu", "http://kanevas.example/univers/7/outils/table/seance/x/jeu",
                     "https://kanevas.example:8443/univers/7/outils/table/seance/x/jeu"] {
            XCTAssertNil(players(page), page)
        }
        XCTAssertNil(SessionAddress.players(of: nil, site: site))
    }

    func testTheSessionsAreTheirListAndWhatIsUnderIt() {
        let root = "https://kanevas.example/univers/7/outils/table/seance"
        for page in [root, root + "/", root + "/le-phare-1", root + "/le-phare-1/jeu"] {
            XCTAssertTrue(SessionAddress.isInSessions(URL(string: page), site: site), page)
        }
        for page in ["https://kanevas.example/univers/7", "https://kanevas.example/univers/7/outils/table", "https://ailleurs.example/univers/7/outils/table/seance"] {
            XCTAssertFalse(SessionAddress.isInSessions(URL(string: page), site: site), page)
        }
    }

    // MARK: The cookies

    private func cookie(_ name: String, domain: String = "kanevas.example", path: String = "/", secure: Bool = true,
                        expires: Date? = nil) throws -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v", .domain: domain, .path: path]
        if secure { properties[.secure] = "TRUE" }
        if let expires { properties[.expires] = expires }
        return try XCTUnwrap(HTTPCookie(properties: properties))
    }

    func testOnlyTheCookiesOfThisSiteLeave() throws {
        let now = Date()
        let jar = [try cookie("mien"), try cookie("parent", domain: ".example"), try cookie("ailleurs", domain: "ailleurs.example"),
                   try cookie("sous", domain: "x.kanevas.example"), try cookie("perime", expires: now.addingTimeInterval(-1)),
                   try cookie("a-venir", expires: now.addingTimeInterval(60)), try cookie("chemin", path: "/api"),
                   try cookie("autre-chemin", path: "/ap")]
        XCTAssertEqual(SiteCookies.header(jar, for: site, path: "/api/univers/7", at: now), "mien=v; a-venir=v; chemin=v")
        XCTAssertNil(SiteCookies.header([], for: site, path: "/api/univers/7"))
        // A secure cookie never leaves in clear.
        let clear = try XCTUnwrap(URL(string: "http://kanevas.example"))
        XCTAssertEqual(SiteCookies.header([try cookie("sur"), try cookie("clair", secure: false)], for: clear, path: "/"), "clair=v")
    }
}
