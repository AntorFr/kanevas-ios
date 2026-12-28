import WebKit
import KanevasCore

/// Serves `kanevas-local://localhost/` to one web view (AD-table-2): the decisions are `LocalRouter`'s, this class only
/// carries the bytes. Main thread only, except the disk reads.
///
/// Talking to a `WKURLSchemeTask` after `webView(_:stop:)` raises an exception and closes the app. So each task lives in
/// a `Transfer`, emptied on the main thread as soon as WebKit stops it, and every part is delivered on the main thread
/// after a look at it. A reader holds its own `Transfer`, never a task identifier: WebKit reuses the memory of a stopped
/// task, and an old reader would then write into a new answer.
final class AppSchemeHandler: NSObject, WKURLSchemeHandler {
    private final class Transfer {
        var task: WKURLSchemeTask?
        init(_ task: WKURLSchemeTask) { self.task = task }
    }

    static let chunkSize = 256 * 1024

    private let router: LocalRouter
    private var transfers: [ObjectIdentifier: Transfer] = [:]
    private let reads: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "kanevas.table.reads"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4      // a long sound must not hold back the page's own files
        return queue
    }()

    init(router: LocalRouter) { self.router = router }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) { start(urlSchemeTask) }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) { stop(urlSchemeTask) }

    func start(_ task: WKURLSchemeTask) {
        let request = task.request
        guard let url = request.url else { return task.didFailWithError(URLError(.badURL)) }
        let answer = router.answer(LocalRequest(method: request.httpMethod ?? "GET", url: url,
                                                range: request.value(forHTTPHeaderField: "Range")))
        // An HTTPURLResponse, always: the Wasm loader and `fetch` read a status.
        guard let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                             headerFields: answer.headers) else {
            return task.didFailWithError(URLError(.cannotParseResponse))
        }
        let transfer = Transfer(task)
        transfers[ObjectIdentifier(task)] = transfer
        task.didReceive(response)
        switch answer.body {
        case .none:
            end(transfer)
        case .data(let data):
            transfer.task?.didReceive(data)
            end(transfer)
        case .file(let file, let offset, let length):
            reads.addOperation { [weak self] in
                let error = Self.read(file, offset: offset, length: length, into: transfer)
                DispatchQueue.main.async { self?.end(transfer, error: error) }
            }
        }
    }

    func stop(_ task: WKURLSchemeTask) {
        transfers.removeValue(forKey: ObjectIdentifier(task))?.task = nil
    }

    private func end(_ transfer: Transfer, error: Error? = nil) {
        guard let task = transfer.task else { return }
        transfer.task = nil
        transfers[ObjectIdentifier(task)] = nil
        if let error { task.didFailWithError(error) } else { task.didFinish() }
    }

    /// Reads by chunks, off the main thread, until the end or until WebKit stops the task; never a whole file in memory.
    private static func read(_ file: URL, offset: UInt64, length: UInt64, into transfer: Transfer) -> Error? {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            try handle.seek(toOffset: offset)
            var left = length
            while left > 0 {
                let goOn: Bool = try autoreleasepool {
                    guard let chunk = try handle.read(upToCount: Int(min(left, UInt64(chunkSize)))), !chunk.isEmpty else {
                        throw URLError(.networkConnectionLost)      // shorter than announced: say it, never end early
                    }
                    left -= UInt64(chunk.count)
                    return DispatchQueue.main.sync {
                        transfer.task?.didReceive(chunk)
                        return transfer.task != nil
                    }
                }
                if !goOn { return nil }
            }
            return nil
        } catch {
            return error
        }
    }
}
