import Foundation

/// The cookies the site itself would be sent, as one header. Those of another host are left out, those of a parent domain
/// too: the sign-in service lays such ones, and they open more than Kanevas.
public enum SiteCookies {
    public static func header(_ cookies: [HTTPCookie], for site: URL, path: String, at now: Date = Date()) -> String? {
        let mine = cookies.filter { cookie in
            cookie.domain.lowercased() == site.host?.lowercased()
                && (!cookie.isSecure || site.scheme?.lowercased() == "https")
                && (cookie.path == "/" || path == cookie.path || path.hasPrefix(cookie.path + "/"))
                && (cookie.expiresDate.map { $0 > now } ?? true)
        }
        return mine.isEmpty ? nil : mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}
