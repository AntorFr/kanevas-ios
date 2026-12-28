import Foundation
import KanevasCore

/// Why a gesture of synchronisation stopped, in the word the page is told.
struct SyncRefusal: Error, Equatable {
    let code: String
    /// The server did nothing of what was asked, for sure: it refused, or was never reached. Otherwise only the answer may
    /// be missing.
    var certain = true

    init(_ code: String, certain: Bool = true) {
        self.code = code
        self.certain = certain
    }

    init(_ refusal: BridgeRefusal, certain: Bool = true) { self.init(refusal.rawValue, certain: certain) }
}

/// The token door of Kanevas, `/api/v1` (AD-table-10), native: no page ever goes through it. The token leaves in one header, to
/// the site it was given for and nowhere else, and is in nothing this type throws.
struct SiteDoor {
    let site: URL
    let access: TableAccess
    let session: URLSession

    /// No cookie, no cache, nothing on the disk: the child's session on the site is not this one's.
    static func newSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }

    /// Whether the site answers, whatever it says. Asked without the token.
    static func answers(at site: URL, session: URLSession) async -> Bool {
        guard let url = URL(string: "/healthz", relativeTo: site) else { return false }
        let request = URLRequest(url: url, timeoutInterval: 3)
        guard let (_, response) = try? await session.data(for: request, delegate: NoRedirect.shared) else { return false }
        return ((response as? HTTPURLResponse)?.statusCode ?? 599) < 500
    }

    func call(_ path: String, _ method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil,
              timeout: TimeInterval = 30) async throws -> Data {
        var request = try request(method, path, query: query, timeout: timeout)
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
        let request = try request("GET", path)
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

    /// An address of the token door on this very site. A package names its media by such addresses: one that led elsewhere
    /// would take the token with it.
    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 30) throws -> URLRequest {
        guard path.hasPrefix("/api/v1/"), !path.contains(".."), let asked = URLComponents(string: path),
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
        request.setValue("Bearer \(access.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json, */*;q=0.5", forHTTPHeaderField: "Accept")
        return request
    }

    private static func check(_ response: URLResponse?, body: Data?) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw SyncRefusal(.failed, certain: false) }
        switch status {
        case 200..<300: return
        case 401, 403: throw SyncRefusal(.tokenRefused)
        case 502, 503, 504: throw SyncRefusal(.offline, certain: false)
        case 500...: throw SyncRefusal(.failed, certain: false)
        // Out of reach of the token, or gone: the door answers the same to both.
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

/// The token door redirects nobody: whatever does would be handed the token.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    static let shared = NoRedirect()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
