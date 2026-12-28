import XCTest

/// The shell of the table mode (AD-table-1 to 5), in the real web view: a page written by the test, served by the local
/// scheme, tries each promise and writes what it saw; the test reads its lines. No network, no `node`, no Kanevas stub,
/// except `testPinnedKanevasPageOpens`, which takes the page of the pinned archive.
final class TableShellTests: XCTestCase {
    private var site: URL!

    override func setUpWithError() throws {
        continueAfterFailure = true
        site = FileManager.default.temporaryDirectory.appendingPathComponent("table-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: site.appendingPathComponent("assets"), withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: site) }

    private func launchTable(site: String, path: String = "/") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE", "-KANEVAS_TABLE_SITE", site, "-KANEVAS_TABLE_PATH", path,
                                "-KANEVAS_FAKE_OPENER"]
        app.launch()
        return app
    }

    func testPageOfTheTableIsServedAndGuarded() throws {
        // A server that does answer: what the page cannot reach is refused by the app, not absent.
        let outside = StatusServer()
        try outside.start(status: 200, body: "dehors")
        addTeardownBlock { outside.stop() }
        let outsideURL = URL(string: "http://127.0.0.1:\(outside.port)/")!
        XCTAssertEqual(StubServer.fetch(outsideURL)?.status, 200)
        XCTAssertEqual(outside.accepted, 1)

        try Data(page).write(to: site.appendingPathComponent("index.html"))
        try Data(script(outside: outsideURL).utf8).write(to: site.appendingPathComponent("assets/essai.js"))
        try Data([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00]).write(to: site.appendingPathComponent("assets/vide.wasm"))
        try Data(repeating: 7, count: 4_000_000).write(to: site.appendingPathComponent("assets/gros.mp3"))

        let app = launchTable(site: site.path, path: "/table/seance/essai")
        XCTAssertTrue(app.webViews.staticTexts["fin"].waitForExistence(timeout: 60), app.debugDescription)
        for line in ["adresse: kanevas-local://localhost/table/seance/essai",
                     "balise: mj",
                     "wasm: ok",
                     "plage: 206 bytes 10-19/4000000 10",
                     "tete: 200 4000000 0",
                     "api: 404 hors_ligne",
                     "absent: 404",
                     "ecriture: 405",
                     "dehors: refuse",
                     "image dehors: refuse",
                     "annulations: 80",
                     "pont: non_pris_en_charge",
                     "pont sans version: message_invalide",
                     "pont depuis le cadre: cadre_refuse"] {
            XCTAssertTrue(app.webViews.staticTexts[line].exists, "missing line « \(line) »")
        }
        XCTAssertEqual(outside.accepted, 1, "the table's page reached the network")
        attachScreenshot("table-shell", of: app)
    }

    /// The home page of a real, built Kanevas: it mounts and says that its data is not there.
    func testPinnedKanevasPageOpens() throws {
        let app = launchTable(site: try KanevasWeb.path() + "/dist/public")
        let message = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Impossible de charger'"))
        XCTAssertTrue(message.firstMatch.waitForExistence(timeout: 60), app.debugDescription)
        attachScreenshot("table-pinned-site", of: app)
    }

    func testAppBuiltWithoutTheSiteSaysSo() {
        let app = launchTable(site: site.appendingPathComponent("absent").path)
        XCTAssertTrue(app.staticTexts["tableSiteMissing"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.webViews.count, 0)
    }

    // MARK: The page

    private var page: [UInt8] {
        Array("""
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON-->
        <meta name="viewport" content="width=device-width">
        <style>body{background:#121317;color:#eee;font:20px sans-serif}</style>
        <script type="module" src="/assets/essai.js"></script></head><body></body></html>
        """.utf8)
    }

    private func script(outside: URL) -> String {
        """
        const dire = (texte) => { const p = document.createElement('p'); p.textContent = texte; document.body.append(p); };
        const essai = async (nom, faire) => { try { dire(nom + ': ' + await faire()); } catch (e) { dire(nom + ': erreur ' + e); } };
        const pont = (message) => webkit.messageHandlers.kanevas.postMessage(message).then(() => 'pris', (e) => e.message);

        dire('adresse: ' + location.href);
        dire('balise: ' + document.querySelector('meta[name=kanevas-app]')?.content);
        await essai('wasm', async () => (await WebAssembly.instantiateStreaming(fetch('/assets/vide.wasm'))).instance ? 'ok' : 'vide');
        await essai('plage', async () => { const r = await fetch('/assets/gros.mp3', { headers: { Range: 'bytes=10-19' } });
          return r.status + ' ' + r.headers.get('Content-Range') + ' ' + (await r.arrayBuffer()).byteLength; });
        await essai('tete', async () => { const r = await fetch('/assets/gros.mp3', { method: 'HEAD' });
          return r.status + ' ' + r.headers.get('Content-Length') + ' ' + (await r.arrayBuffer()).byteLength; });
        await essai('api', async () => { const r = await fetch('/api/moi'); return r.status + ' ' + (await r.json()).code; });
        await essai('absent', async () => (await fetch('/assets/absent.js')).status);
        await essai('ecriture', async () => (await fetch('/_app/v1/parties', { method: 'POST', body: '{}' })).status);
        await essai('dehors', () => fetch('\(outside.absoluteString)', { mode: 'no-cors' }).then(() => 'passe', () => 'refuse'));
        await essai('image dehors', () => new Promise((fini) => { const i = new Image();
          i.onload = () => fini('passe'); i.onerror = () => fini('refuse'); i.src = '\(outside.absoluteString)image.png'; }));
        // Cut while the bytes flow: speaking to a stopped task would close the app.
        await essai('annulations', async () => (await Promise.allSettled(Array.from({ length: 80 }, async (_, i) => {
          const a = new AbortController(); setTimeout(() => a.abort(), i % 20);
          return (await fetch('/assets/gros.mp3?i=' + i, { signal: a.signal })).arrayBuffer(); }))).length);
        await essai('pont', () => pont({ v: 1, type: 'essai' }));
        await essai('pont sans version', () => pont({ type: 'essai' }));
        await essai('pont depuis le cadre', () => new Promise((fini) => {
          addEventListener('message', (e) => fini(e.data));
          const cadre = document.createElement('iframe'); cadre.sandbox = 'allow-scripts';
          cadre.srcdoc = `<script>webkit.messageHandlers.kanevas.postMessage({ v: 1, type: 'essai' })
            .then(() => 'pris', (e) => e.message).then((r) => parent.postMessage(r, '*'))<\\/script>`;
          document.body.append(cadre); }));
        dire('fin');
        """
    }
}
