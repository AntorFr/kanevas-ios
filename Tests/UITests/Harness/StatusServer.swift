import Darwin
import Foundation

/// A tiny loopback HTTP server answering every request with a chosen status and a short HTML body, so a test
/// can make "Kanevas" answer 503 or 404, then change its mind. An address may be given its own answer, that of a page or of
/// the token door. Lives in the test process (a simulator process).
final class StatusServer {
    private(set) var port = 0
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var status = 200
    private var body = ""
    private var connections = 0
    private var pages: [String: String] = [:]
    private var token: String?

    /// How many connections it was asked for since it started.
    var accepted: Int {
        lock.lock(); defer { lock.unlock() }
        return connections
    }

    /// Answers `status` with `body` from now on.
    func respond(status: Int, body: String) {
        lock.lock(); defer { lock.unlock() }
        self.status = status
        self.body = body
    }

    /// Answers this text at this address: JSON when it starts with a brace, a page otherwise.
    func serve(_ text: String, at path: String) {
        lock.lock(); defer { lock.unlock() }
        pages[path] = text
    }

    /// Under `/api/v1/`, answers 401 to any other token.
    func require(token: String) {
        lock.lock(); defer { lock.unlock() }
        self.token = token
    }

    private func answer(to request: String) -> (status: Int, type: String, text: String) {
        lock.lock(); defer { lock.unlock() }
        let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        if let token, path.hasPrefix("/api/v1/"), !request.contains("Authorization: Bearer \(token)\r\n") {
            return (401, "application/json", "{\"code\":\"jeton_invalide\"}")
        }
        if let page = pages[path] { return (200, page.hasPrefix("{") ? "application/json" : "text/html; charset=utf-8", page) }
        return (status, "text/html; charset=utf-8", "<html><body><h1>\(body)</h1></body></html>")
    }

    /// - Parameter port: the one of a server that was stopped, to come back at the same address; any other free one by default.
    func start(status: Int, body: String, port: Int = 0) throws {
        respond(status: status, body: body)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HarnessError("socket() failed") }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = in_port_t(port).bigEndian
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 16) == 0 else { close(fd); throw HarnessError("bind/listen failed") }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        listenFD = fd
        DispatchQueue.global().async { [weak self] in self?.acceptLoop(fd) }
    }

    func stop() {
        if listenFD >= 0 { shutdown(listenFD, SHUT_RDWR); close(listenFD); listenFD = -1 }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { return }
            lock.lock(); connections += 1; lock.unlock()
            DispatchQueue.global().async { [weak self] in self?.serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var buffer = [UInt8](repeating: 0, count: 8192)
        let count = max(0, read(client, &buffer, buffer.count))
        let (code, type, text) = answer(to: String(decoding: buffer[..<count], as: UTF8.self))
        let head = "HTTP/1.1 \(code) X\r\nContent-Type: \(type)\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n"
        let out = Array((head + text).utf8)
        _ = write(client, out, out.count)
    }
}
