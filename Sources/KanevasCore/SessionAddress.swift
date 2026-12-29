import Foundation

/// The addresses of a session of play on the site (`frontend/src/outils/table/seance/modes.ts` of Kanevas).
public enum SessionAddress {
    private static let tool = ["outils", "table", "seance"]

    /// The players' screen of the session this page plays; nil when it is not a game screen of the site.
    public static func players(of page: URL?, site: URL) -> URL? {
        guard let parts = parts(of: page, site: site), parts.count == 7, parts[6] == "jeu",
              var address = URLComponents(url: site, resolvingAgainstBaseURL: false) else { return nil }
        address.percentEncodedPath = "/" + (parts.dropLast() + ["affichage"]).joined(separator: "/")
        address.query = nil
        address.fragment = nil
        return address.url
    }

    /// Whether the page is one of the sessions: their list, one being prepared, one being played.
    public static func isInSessions(_ page: URL?, site: URL) -> Bool { parts(of: page, site: site) != nil }

    /// Whether two addresses are of one site: scheme, host and port.
    public static func isSameSite(_ one: URL?, _ other: URL) -> Bool {
        one?.scheme?.lowercased() == other.scheme?.lowercased() && one?.host?.lowercased() == other.host?.lowercased()
            && one?.port == other.port
    }

    /// The parts of a path under `/univers/:id/outils/table/seance`, as they are written in the address.
    private static func parts(of page: URL?, site: URL) -> [String]? {
        guard let page, isSameSite(page, site), let path = URLComponents(url: page, resolvingAgainstBaseURL: false)?.percentEncodedPath
        else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 5, parts[0] == "univers", Array(parts[2..<5]) == tool else { return nil }
        return parts
    }
}
