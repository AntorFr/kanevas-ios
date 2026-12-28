import WebKit
import XCTest
import KanevasCore

final class AppSchemeHandlerTests: XCTestCase {
    /// A task that remembers what it was told, and whether it was told anything once stopped or finished: with WebKit's
    /// own task, that closes the app.
    private final class FakeTask: NSObject, WKURLSchemeTask {
        let request: URLRequest
        private(set) var response: HTTPURLResponse?
        private(set) var data = Data()
        private(set) var error: Error?
        private(set) var isOver = false
        private(set) var spokenToAfterTheEnd = false
        var onData: (() -> Void)?
        var onEnd: (() -> Void)?

        init(_ path: String, range: String? = nil) {
            var request = URLRequest(url: URL(string: "kanevas-local://localhost" + path)!)
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            self.request = request
        }

        private func speak() { if isOver || !Thread.isMainThread { spokenToAfterTheEnd = true } }
        func stopped() { isOver = true }
        func didReceive(_ response: URLResponse) { speak(); self.response = response as? HTTPURLResponse }
        func didReceive(_ data: Data) { speak(); self.data.append(data); onData?() }
        func didFinish() { speak(); isOver = true; onEnd?() }
        func didFailWithError(_ error: Error) { speak(); isOver = true; self.error = error; onEnd?() }
    }

    private var site: URL!
    private var big = Data()

    override func setUpWithError() throws {
        site = FileManager.default.temporaryDirectory.appendingPathComponent("scheme-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: site.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("<head><!--KANEVAS_BOUCHON--></head>".utf8).write(to: site.appendingPathComponent("index.html"))
        big = Data((0..<(3 * AppSchemeHandler.chunkSize + 17)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
        try big.write(to: site.appendingPathComponent("assets/big.wasm"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: site) }

    private func handler() -> AppSchemeHandler { AppSchemeHandler(router: LocalRouter(site: site, door: .gm)) }

    private func play(_ task: FakeTask, with handler: AppSchemeHandler) {
        let end = expectation(description: "end of the task")
        task.onEnd = { end.fulfill() }
        handler.start(task)
        wait(for: [end], timeout: 10)
    }

    func testFileArrivesWholeInSeveralParts() {
        let handler = handler(), task = FakeTask("/assets/big.wasm")
        var parts = 0
        task.onData = { parts += 1 }
        play(task, with: handler)
        XCTAssertEqual(task.response?.statusCode, 200)
        XCTAssertEqual(task.response?.value(forHTTPHeaderField: "Content-Type"), "application/wasm")
        XCTAssertEqual(task.data, big)
        XCTAssertEqual(parts, 4)
        XCTAssertNil(task.error)
        XCTAssertFalse(task.spokenToAfterTheEnd)
    }

    func testRangeOfTheRequestReachesTheFile() {
        let handler = handler(), task = FakeTask("/assets/big.wasm", range: "bytes=262140-262150")
        play(task, with: handler)
        XCTAssertEqual(task.response?.statusCode, 206)
        XCTAssertEqual(task.data, big[262_140...262_150])
    }

    func testStoppedTaskIsNeverSpokenToAgain() {
        let handler = handler(), task = FakeTask("/assets/big.wasm")
        let first = expectation(description: "first part")
        task.onData = {
            handler.stop(task)
            task.stopped()
            first.fulfill()
        }
        handler.start(task)
        wait(for: [first], timeout: 10)
        // A later task on the same queue, played to its end: the stopped one had every chance to be spoken to.
        play(FakeTask("/assets/big.wasm"), with: handler)
        XCTAssertFalse(task.spokenToAfterTheEnd)
        XCTAssertEqual(task.data.count, AppSchemeHandler.chunkSize)
    }

    func testManyStoppedTasksLeaveTheOthersIntact() {
        let handler = handler()
        var kept: [FakeTask] = []
        for round in 0..<60 {
            autoreleasepool {
                let task = FakeTask("/assets/big.wasm")
                handler.start(task)
                if round % 3 == 0 {
                    let end = expectation(description: "task \(round)")
                    task.onEnd = { end.fulfill() }
                    kept.append(task)
                } else {
                    handler.stop(task)      // its memory is free for the next task, while its reader may still run
                }
            }
        }
        waitForExpectations(timeout: 30)
        for task in kept {
            XCTAssertEqual(task.data, big)
            XCTAssertFalse(task.spokenToAfterTheEnd)
        }
    }

    func testFileGoneAfterTheAnswerFailsTheTask() throws {
        let gone = LocalFile(url: site.appendingPathComponent("gone"), size: 10, type: "audio/mpeg")
        let handler = AppSchemeHandler(router: LocalRouter(site: site, door: .gm, media: { _ in gone }))
        let task = FakeTask("/_app/medias/x")
        play(task, with: handler)
        XCTAssertNotNil(task.error)
        XCTAssertFalse(task.spokenToAfterTheEnd)
    }
}
