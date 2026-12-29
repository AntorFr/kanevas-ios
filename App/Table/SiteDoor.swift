import Foundation
import KanevasCore

/// Why a gesture of synchronisation stopped, in the word the page is told.
struct SyncRefusal: Error, Equatable {
    let code: String
    /// The server did nothing of what was asked, for sure: it refused, or was never reached. Otherwise only the answer may
    /// be missing.
    var certain = true
    /// The site knows no session: it ended, or nobody signed in.
    var isSignedOut = false

    init(_ code: String, certain: Bool = true) {
        self.code = code
        self.certain = certain
    }

    init(_ refusal: BridgeRefusal, certain: Bool = true, isSignedOut: Bool = false) {
        self.init(refusal.rawValue, certain: certain)
        self.isSignedOut = isSignedOut
    }
}

/// The site's own door, `/api/univers` (AD-table-10), with the session of the account signed in on this iPad: the cookies of
/// the site's view, read at each request. They leave in one header, to the site and nowhere else, and are in nothing this
/// type throws or prints.
struct SiteDoor {
    typealias Cookies = () async -> [HTTPCookie]

    let site: URL
    let session: URLSession
    let cookies: Cookies

    /// No jar, no cache, nothing on the disk: the cookies stay the web view's.
    static func newSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }

    /// Whether the site answers, whatever it says. Asked without a cookie.
    static func answers(at site: URL, session: URLSession) async -> Bool {
        guard let url = URL(string: "/healthz", relativeTo: site) else { return false }
        let request = URLRequest(url: url, timeoutInterval: 3)
        guard let (_, response) = try? await session.data(for: request, delegate: NoRedirect.shared) else { return false }
        return ((response as? HTTPURLResponse)?.statusCode ?? 599) < 500
    }

    func call(_ path: String, _ method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
              timeout: TimeInterval = 30) async throws -> Data {
        var request = try await request(method, path, query: query, timeout: timeout)
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request, delegate: NoRedirect.shared)
            try Self.check(response, body: data)
            return data
        } catch let error as URLError {
            throw Self.refusal(of: error)
        }
    }

    /// Takes the bytes of a medium into a file of the caller's, which it moves or removes. `progress` counts the bytes received.
    func download(_ path: String, progress: @escaping (Int64) -> Void) async throws -> URL {
        let request = try await request("GET", path)
        let running = Running()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { next in
                    let task = session.downloadTask(with: request) { file, response, error in
                        running.watch = nil
                        next.resume(with: Result {
                            if let error { throw error }
                            guard let file else { throw URLError(.unknown) }
                            try Self.check(response, body: nil)
                            // The system removes its own file when this returns.
                            let kept = FileManager.default.temporaryDirectory.appendingPathComponent("medium-\(UUID().uuidString)")
                            try FileManager.default.moveItem(at: file, to: kept)
                            return kept
                        })
                    }
                    task.delegate = NoRedirect.shared
                    running.watch = task.observe(\.countOfBytesReceived) { task, _ in progress(task.countOfBytesReceived) }
                    running.task = task
                    task.resume()
                }
            } onCancel: {
                running.task?.cancel()
            }
        } catch let error as URLError {
            throw Self.refusal(of: error)
        }
    }

    /// Written before the task starts and when it ends, never at the same time.
    private final class Running: @unchecked Sendable {
        var task: URLSessionTask?
        var watch: NSKeyValueObservation?
    }

    /// The address of a medium on this door. A package names its media by their address on the door of the tokens: the same
    /// path, but for its first words.
    static func address(ofMedium path: String) -> String {
        let tokens = "/api/v1/univers/"
        return path.hasPrefix(tokens) ? "/api/univers/" + path.dropFirst(tokens.count) : path
    }

    /// An address on this very site. A package names its media: one that led elsewhere would take the cookies with it.
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 30) async throws -> URLRequest {
        guard path.hasPrefix("/api/univers/"), !path.contains(".."), let asked = URLComponents(string: path),
              asked.host == nil, var whole = URLComponents(url: site, resolvingAgainstBaseURL: false) else {
            throw SyncRefusal(.failed)
        }
        whole.percentEncodedPath = asked.percentEncodedPath
        whole.percentEncodedQuery = asked.percentEncodedQuery
        if !query.isEmpty { whole.queryItems = (whole.queryItems ?? []) + query }
        whole.fragment = nil
        guard let url = whole.url, url.host == site.host, url.port == site.port, url.scheme == site.scheme else {
            throw SyncRefusal(.failed)
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(SiteCookies.header(await cookies(), for: site, path: url.path), forHTTPHeaderField: "Cookie")
        request.setValue("application/json, */*;q=0.5", forHTTPHeaderField: "Accept")
        return request
    }

    private static func check(_ response: URLResponse?, body: Data?) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SyncRefusal(.failed, certain: false) }
        switch status {
        case 200..<300: return
        // The words of the bridge, older than this door: no token is meant.
        case 401, 403: throw SyncRefusal(.tokenRefused, isSignedOut: status == 401)
        case 502, 503, 504: throw SyncRefusal(.offline, certain: false)
        case 500...: throw SyncRefusal(.failed, certain: false)
        // Out of reach of the account, or gone: the door answers the same to both.
        case 404: throw SyncRefusal(body == nil ? .missingMedium : .tokenRefused)
        case 409, 423:
            struct Said: Decodable { let code: String }
            let code = body.flatMap { try? JSONDecoder().decode(Said.self, from: $0) }?.code ?? ""
            throw SyncRefusal((1...64).contains(code.utf16.count) ? code : BridgeRefusal.failed.rawValue)
        default: throw SyncRefusal(.failed)
        }
    }

    private static func refusal(of error: URLError) -> SyncRefusal {
        let neverLeft: Set<URLError.Code> = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                                             .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed,
                                             .serverCertificateUntrusted, .serverCertificateHasBadDate,
                                             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot]
        return SyncRefusal(.offline, certain: neverLeft.contains(error.code))
    }
}

/// This door redirects nobody: whatever does would be handed the cookies.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirect()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// Whether the account signed in on this iPad may take the sessions of a universe away.
enum Standing: Equatable {
    /// The game master of this universe, whose tool « Séance » is on.
    case master(universe: Int64)
    /// Nobody is signed in, or no longer.
    case signedOut
    /// Another account, a player, or a universe without the tool.
    case other
    /// The site did not say.
    case unknown

    /// - Parameter universe: its number or its key, as an address of the site writes it.
    static func ask(_ door: SiteDoor, universe: String) async -> Standing {
        struct Said: Decodable { let id: Int64; let role: String }
        do {
            let said = try JSONDecoder().decode(Said.self, from: await door.call("/api/univers/\(universe)", timeout: 15))
            guard said.role == "mj" else { return .other }
            _ = try await door.call("/api/univers/\(said.id)/outils/table/seance/seances", timeout: 15)
            return .master(universe: said.id)
        } catch let refusal as SyncRefusal {
            guard refusal.code == BridgeRefusal.tokenRefused.rawValue else { return .unknown }
            return refusal.isSignedOut ? .signedOut : .other
        } catch {
            return .unknown
        }
    }
}
