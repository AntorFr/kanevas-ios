import Foundation
import WebKit

/// One request seen by the scheme handler; kept so the report can prove what WebKit asked for (Range above all).
struct RequestRecord {
    let method: String
    let path: String
    let query: String
    let range: String?
    let status: Int
    let bytes: Int

    var json: [String: Any] {
        ["methode": method, "chemin": path, "requete": query, "plage": range as Any? ?? NSNull(),
         "statut": status, "octets": bytes]
    }
}

/// Serves an embedded folder at the root of `kanevas-local://<host>/`, with no network at all.
/// Trial code: the routing rules follow the i1 map (§ 5.2), the live-task registry its § 5.3.
final class LocalSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "kanevas-local"

    private let root: URL
    private let injectIntoIndex: String?
    private var live: [ObjectIdentifier: WKURLSchemeTask] = [:]   // main thread only
    private let io = DispatchQueue(label: "essai.scheme.io", qos: .userInitiated)
    private(set) var records: [RequestRecord] = []                // main thread only
    private(set) var stoppedTasks = 0

    init(root: URL, injectIntoIndex: String? = nil) {
        self.root = root
        self.injectIntoIndex = injectIntoIndex
    }

    private static let mime: [String: String] = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8", "wasm": "application/wasm",
        "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "webp": "image/webp",
        "ico": "image/x-icon", "woff2": "font/woff2", "woff": "font/woff",
        "webmanifest": "application/manifest+json", "mp3": "audio/mpeg", "m4a": "audio/mp4",
        "wav": "audio/wav", "txt": "text/plain; charset=utf-8", "map": "application/json",
    ]

    private enum Body {
        case none
        case data(Data)
        case file(URL, offset: UInt64, length: UInt64)
    }

    private struct Answer {
        var status: Int
        var headers: [String: String]
        var body: Body
        var length: Int
    }

    // MARK: WKURLSchemeHandler

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        live[id] = task
        let request = task.request
        guard let url = request.url else {
            live[id] = nil
            task.didFailWithError(URLError(.badURL))
            return
        }
        let answer = route(request, url: url)
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        records.append(RequestRecord(method: request.httpMethod ?? "GET", path: url.path,
                                     query: components?.query ?? "",
                                     range: request.value(forHTTPHeaderField: "Range"),
                                     status: answer.status, bytes: answer.length))
        var headers = answer.headers
        headers["Content-Length"] = String(answer.length)
        headers["X-Content-Type-Options"] = "nosniff"
        // Asked for by SharedArrayBuffer; the page reports whether a custom scheme gets cross-origin isolation.
        headers["Cross-Origin-Opener-Policy"] = "same-origin"
        headers["Cross-Origin-Embedder-Policy"] = "require-corp"
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: headers) else {
            live[id] = nil
            task.didFailWithError(URLError(.cannotParseResponse))
            return
        }
        task.didReceive(response)
        let head = (request.httpMethod ?? "GET") == "HEAD"
        switch head ? .none : answer.body {
        case .none:
            finish(id)
        case .data(let data):
            task.didReceive(data)
            finish(id)
        case .file(let file, let offset, let length):
            stream(file, offset: offset, length: length, to: id)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        // After this call, talking to the task raises an exception: forget it first.
        live[ObjectIdentifier(task)] = nil
        stoppedTasks += 1
    }

    private func finish(_ id: ObjectIdentifier) {
        guard let task = live.removeValue(forKey: id) else { return }
        task.didFinish()
    }

    /// Reads off the main thread by chunks; every chunk is handed over on the main thread, where liveness is checked.
    private func stream(_ file: URL, offset: UInt64, length: UInt64, to id: ObjectIdentifier) {
        io.async { [weak self] in
            guard let handle = try? FileHandle(forReadingFrom: file) else {
                DispatchQueue.main.sync { self?.finish(id) }
                return
            }
            defer { try? handle.close() }
            try? handle.seek(toOffset: offset)
            var left = length
            while left > 0 {
                let want = Int(min(left, 256 * 1024))
                guard let chunk = try? handle.read(upToCount: want), !chunk.isEmpty else { break }
                left -= UInt64(chunk.count)
                var alive = false
                DispatchQueue.main.sync {
                    if let task = self?.live[id] {
                        task.didReceive(chunk)
                        alive = true
                    }
                }
                if !alive { return }
            }
            DispatchQueue.main.sync { self?.finish(id) }
        }
    }

    // MARK: Routing

    private func json(_ status: Int, _ object: Any) -> Answer {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return Answer(status: status,
                      headers: ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store"],
                      body: .data(data), length: data.count)
    }

    private func route(_ request: URLRequest, url: URL) -> Answer {
        let method = request.httpMethod ?? "GET"
        let path = url.path.isEmpty ? "/" : url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { query.first { $0.name == name }?.value }

        // Trial-only doors.
        if path == "/_essai/corps" {
            var count = request.httpBody?.count ?? -1
            var source = request.httpBody == nil ? "aucun" : "httpBody"
            if request.httpBody == nil, let stream = request.httpBodyStream {
                source = "httpBodyStream"
                count = 0
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    count += read
                }
                stream.close()
            }
            return json(200, ["methode": method, "octets": count, "source": source,
                              "type": request.value(forHTTPHeaderField: "Content-Type") ?? ""])
        }
        if path == "/_essai/journal" {
            let wanted = item("chemin") ?? ""
            return json(200, records.filter { $0.path == wanted }.map(\.json))
        }
        if path == "/healthz" { return json(200, ["ok": true]) }
        if path.hasPrefix("/api/") { return json(404, ["message": "offline trial", "code": "hors_ligne"]) }

        guard method == "GET" || method == "HEAD" else {
            return json(405, ["message": "method not allowed"])
        }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.contains("..") else { return json(400, ["message": "bad path"]) }

        var file = root
        for part in parts { file.appendPathComponent(part) }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        var servedIndex = false
        if !exists {
            // Single-page routing: an address with no extension gets index.html; a missing file stays a frank 404.
            if (parts.last ?? "").contains(".") { return json(404, ["message": "not found", "chemin": path]) }
            file = root.appendingPathComponent("index.html")
            servedIndex = true
        }
        let ext = file.pathExtension.lowercased()
        var type = Self.mime[ext] ?? "application/octet-stream"
        if item("mime") == "octet" { type = "application/octet-stream" }   // trial: the wrong type on purpose
        var headers = ["Content-Type": type, "Accept-Ranges": "bytes"]
        if ext == "html" { headers["Cache-Control"] = "no-store" }

        if (servedIndex || file.lastPathComponent == "index.html"), let injection = injectIntoIndex,
           var html = try? String(contentsOf: file, encoding: .utf8) {
            html = html.replacingOccurrences(of: "<!--KANEVAS_BOUCHON-->", with: injection)
            let data = Data(html.utf8)
            return Answer(status: 200, headers: headers, body: .data(data), length: data.count)
        }

        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.uint64Value ?? 0
        if item("sansplage") != "1", let range = request.value(forHTTPHeaderField: "Range") {
            guard let (start, end) = Self.byteRange(range, size: size) else {
                return Answer(status: 416, headers: ["Content-Range": "bytes */\(size)"], body: .none, length: 0)
            }
            headers["Content-Range"] = "bytes \(start)-\(end)/\(size)"
            let length = end - start + 1
            return Answer(status: 206, headers: headers, body: .file(file, offset: start, length: length), length: Int(length))
        }
        if item("sansplage") == "1" { headers["Accept-Ranges"] = "none" }
        return Answer(status: 200, headers: headers, body: .file(file, offset: 0, length: size), length: Int(size))
    }

    /// `bytes=a-b`, `bytes=a-`, `bytes=-n`; nil when the range is outside the file or unreadable.
    static func byteRange(_ header: String, size: UInt64) -> (UInt64, UInt64)? {
        guard header.hasPrefix("bytes="), size > 0 else { return nil }
        let spec = header.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let sides = spec.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard sides.count == 2 else { return nil }
        if sides[0].isEmpty {
            guard let suffix = UInt64(sides[1]), suffix > 0 else { return nil }
            return (size - min(suffix, size), size - 1)
        }
        guard let start = UInt64(sides[0]), start < size else { return nil }
        if sides[1].isEmpty { return (start, size - 1) }
        guard let end = UInt64(sides[1]), end >= start else { return nil }
        return (start, min(end, size - 1))
    }
}
