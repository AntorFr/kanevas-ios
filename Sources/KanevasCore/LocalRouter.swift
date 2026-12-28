import Foundation

/// The one address space of the table's pages (AD-table-2): `kanevas-local://localhost/`.
public enum LocalAddress {
    public static let scheme = "kanevas-local"
    public static let host = "localhost"

    public static func url(path: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path.hasPrefix("/") ? path : "/" + path
        return components.url
    }

    public static func contains(_ url: URL?) -> Bool {
        url?.scheme?.lowercased() == scheme && url?.host?.lowercased() == host
    }

    /// What the table's view does with a navigation.
    public enum Decision: Equatable {
        case allow
        case openExternally
        case refuse
    }

    /// The main frame never leaves the local pages: a web, mail or phone link goes to the system. A new window is never
    /// opened, not even in the same view: it would replace the game master's page, with no way back. A sub-frame holds
    /// local or inline content only.
    public static func decide(url: URL?, isMainFrame: Bool, isNewWindow: Bool) -> Decision {
        let scheme = url?.scheme?.lowercased() ?? ""
        if !isMainFrame && !isNewWindow {
            return contains(url) || scheme == "about" || scheme == "blob" ? .allow : .refuse
        }
        if ["https", "http", "mailto", "tel"].contains(scheme) { return .openExternally }
        return contains(url) && !isNewWindow ? .allow : .refuse
    }
}

/// A request made to the local scheme, without WebKit.
public struct LocalRequest {
    public let method: String
    public let url: URL
    public let range: String?

    public init(method: String, url: URL, range: String? = nil) {
        self.method = method
        self.url = url
        self.range = range
    }
}

/// A file the app holds, ready to be served.
public struct LocalFile: Equatable {
    public let url: URL
    public let size: UInt64
    public let type: String

    public init(url: URL, size: UInt64, type: String) {
        self.url = url
        self.size = size
        self.type = type
    }
}

/// The answer to a local request: always an HTTP status and headers, the body described rather than read.
public struct LocalResponse: Equatable {
    public enum Body: Equatable {
        case none
        case data(Data)
        case file(URL, offset: UInt64, length: UInt64)
    }

    public let status: Int
    public var headers: [String: String]
    public var body: Body
}

/// Turns a request on `kanevas-local://localhost/` into an answer (AD-table-3). GET and HEAD only; it never answers 401
/// (the site would leave its page) and a missing file is a plain 404, never `index.html`.
public struct LocalRouter {
    /// Whose view is asking: the page reads it in the `kanevas-app` tag, to choose its data source.
    public enum Door: String {
        case gm = "mj"
        case players = "joueurs"
    }

    /// The mark the built site leaves in `index.html` for whoever serves it.
    public static let indexMark = "<!--KANEVAS_BOUCHON-->"

    private let site: URL
    private let door: Door
    private let media: (String) -> LocalFile?
    private let display: (String) -> LocalFile?

    /// - Parameters:
    ///   - site: the folder of the built site (its `index.html` at the root).
    ///   - media: the medium filed under a SHA-256 print, if this view may see it. The players' view is given a lookup
    ///     limited to what it was shown.
    ///   - display: the archive of an animated display, by its print for the game master, by its key for the players.
    public init(site: URL, door: Door, media: @escaping (String) -> LocalFile? = { _ in nil },
                display: @escaping (String) -> LocalFile? = { _ in nil }) {
        self.site = site
        self.door = door
        self.media = media
        self.display = display
    }

    public func answer(_ request: LocalRequest) -> LocalResponse {
        let method = request.method.uppercased()
        guard method == "GET" || method == "HEAD" else {
            var refusal = Self.json(405, message: "Seule la lecture passe par cette adresse.", code: "methode_refusee")
            refusal.headers["Allow"] = "GET, HEAD"
            return refusal
        }
        // A range has no meaning on HEAD (RFC 9110, 14.2).
        var response = read(request.url, range: method == "GET" ? request.range : nil)
        if method == "HEAD" { response.body = .none }
        return response
    }

    private func read(_ url: URL, range: String?) -> LocalResponse {
        guard LocalAddress.contains(url) else { return Self.notFound }
        // `path` is percent-decoded: an encoded slash or an encoded `..` is judged here like a plain one.
        let parts = url.path.split(separator: "/").map(String.init)
        guard !parts.contains(where: { $0 == ".." || $0 == "." || $0.contains("\0") }) else {
            return Self.json(400, message: "Adresse refusée.", code: "adresse_refusee")
        }
        switch parts.first {
        case "healthz" where parts.count == 1:
            return Self.json(200, body: Data(#"{"ok":true}"#.utf8))
        case "api":
            return Self.json(404, message: "Cette donnée n’est pas disponible hors ligne.", code: "hors_ligne")
        case "_app":
            guard parts.count >= 3 else { return Self.notFound }
            if parts[1] == "artefacts" { return displayFile(parts[2], path: parts.dropFirst(3).joined(separator: "/")) }
            guard parts.count == 3, parts[1] == "medias", let file = media(parts[2]) else { return Self.notFound }
            return Self.serve(file, range: range)
        default:
            break
        }
        let isFileAddress = parts.first == "assets" || parts.last?.contains(".") == true
        guard isFileAddress, parts != ["index.html"] else { return index() }
        guard let file = siteFile(parts) else { return Self.notFound }
        return Self.serve(file, range: range)
    }

    /// One file of an animated display, read out of its archive. An address that ends at the display opens its first page.
    private func displayFile(_ key: String, path: String) -> LocalResponse {
        // Without a word: the frame would write it on the television.
        let absent = Self.respond(404, type: MimeType.forExtension("html"), data: Data())
        guard let archive = display(key).flatMap({ DisplayArchive(at: $0.url) }) else { return absent }
        // The manifest names the fields reserved to the game master, and may hold what they start with.
        guard door == .gm || path != DisplayArchive.manifestName else { return absent }
        let wanted = path.isEmpty ? archive.entry ?? "" : path
        var response: LocalResponse
        if path.isEmpty, wanted.contains("/") {
            // In a folder: the files beside the page are found from the page's own address, so the frame goes there.
            let address = wanted.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            let page = "<!doctype html><script>location.replace(\"./\(address)\")</script>"
            response = Self.respond(200, type: MimeType.forExtension("html"), data: Data(page.utf8))
        } else {
            guard let data = archive.file(wanted) else { return absent }
            response = Self.respond(200, type: MimeType.forExtension((wanted as NSString).pathExtension), data: data)
        }
        response.headers.merge(Self.displayHeaders) { $1 }
        return response
    }

    /// What the site serves a display with (`politiqueArtefact`), its own origin replaced by this scheme: a frame without an
    /// origin has no « self ». It draws, and reaches nothing: no connection, no form, no storage, not the page around it.
    private static let displayHeaders: [String: String] = {
        let own = LocalAddress.scheme + ":"
        return ["Content-Security-Policy": """
            sandbox allow-scripts; default-src 'none'; script-src \(own) 'unsafe-inline'; style-src \(own) 'unsafe-inline'; \
            img-src \(own) data: blob:; font-src \(own) data:; connect-src 'none'; form-action 'none'; base-uri 'none'; \
            frame-ancestors \(own)
            """,
            // A module, a font or a picture for a canvas is asked for with `Origin: null`.
            "Access-Control-Allow-Origin": "*", "Referrer-Policy": "no-referrer"]
    }()

    /// The page itself, with the tag that tells the site it runs in the app.
    private func index() -> LocalResponse {
        guard let html = try? String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8) else {
            return Self.notFound
        }
        let tag = "<meta name=\"kanevas-app\" content=\"\(door.rawValue)\" />"
        let page = html.contains(Self.indexMark)
            ? html.replacingOccurrences(of: Self.indexMark, with: tag)
            : html.replacingOccurrences(of: "<head>", with: "<head>" + tag)
        return Self.respond(200, type: MimeType.forExtension("html"), data: Data(page.utf8))
    }

    private func siteFile(_ parts: [String]) -> LocalFile? {
        let url = parts.reduce(site) { $0.appendingPathComponent($1) }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.uint64Value else { return nil }
        return LocalFile(url: url, size: size, type: MimeType.forExtension(url.pathExtension))
    }

    private static func serve(_ file: LocalFile, range: String?) -> LocalResponse {
        var headers = ["Content-Type": file.type, "Accept-Ranges": "bytes", "X-Content-Type-Options": "nosniff"]
        switch RangeRequest.read(range, size: file.size) {
        case .whole:
            headers["Content-Length"] = String(file.size)
            return LocalResponse(status: 200, headers: headers, body: .file(file.url, offset: 0, length: file.size))
        case .part(let part):
            // 206, not 200: given the whole file for each probe, WebKit reads it again and again.
            headers["Content-Length"] = String(part.length)
            headers["Content-Range"] = "bytes \(part.first)-\(part.last)/\(file.size)"
            return LocalResponse(status: 206, headers: headers,
                                 body: .file(file.url, offset: part.first, length: part.length))
        case .unsatisfiable:
            headers["Content-Length"] = "0"
            headers["Content-Range"] = "bytes */\(file.size)"
            return LocalResponse(status: 416, headers: headers, body: .none)
        }
    }

    // MARK: Small answers

    private static var notFound: LocalResponse { json(404, message: "Introuvable dans l’app.", code: "introuvable") }

    private static func json(_ status: Int, message: String, code: String) -> LocalResponse {
        let data = try? JSONSerialization.data(withJSONObject: ["message": message, "code": code], options: [.sortedKeys])
        return json(status, body: data ?? Data("{}".utf8))
    }

    private static func json(_ status: Int, body: Data) -> LocalResponse {
        respond(status, type: MimeType.forExtension("json"), data: body)
    }

    private static func respond(_ status: Int, type: String, data: Data) -> LocalResponse {
        LocalResponse(status: status,
                      headers: ["Content-Type": type, "Content-Length": String(data.count),
                                "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"],
                      body: .data(data))
    }
}
