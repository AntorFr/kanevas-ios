import XCTest

/// The sound of the table mode (AD-table-7) through the real bridge and the real engine of a simulator: the page gives the
/// orders and writes what it is told. The sounds are made here, 60 dB under full scale: nobody has to hear a test.
final class TableSoundTests: XCTestCase {
    private var folder: URL!
    private let long = String(repeating: "1", count: 64)
    private let short = String(repeating: "2", count: 64)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("son-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("medias"), withIntermediateDirectories: true)
        try wave(seconds: 4).write(to: folder.appendingPathComponent("medias/" + long))
        try wave(seconds: 0.5).write(to: folder.appendingPathComponent("medias/" + short))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testThePagePlaysAndIsTold() throws {
        let app = try launchTable("""
        dire('fond: ' + await son('demarrer', { id: 'fond', media: '\(long)', nom: 'Fond', lecture: 'fond', boucle: true, gain_db: -9.5, fondu: 0.2 }));
        dire('absent: ' + await son('demarrer', { id: 'x', media: '\(String(repeating: "f", count: 64))', nom: 'X', lecture: 'fond', boucle: true, gain_db: 0, fondu: 0 }));
        dire('hors contrat: ' + await son('demarrer', { id: 'x' }));
        dire('bruitage: ' + await son('demarrer', { id: 'alarme', media: '\(short)', nom: 'Alarme', lecture: 'bruitage', boucle: false, gain_db: 0, fondu: 0 }));
        dire('jouent: ' + await jouent());
        dire('evenement: ' + JSON.stringify(await fini));
        dire('jouent apres: ' + await jouent());
        dire('couper: ' + await son('tout_couper', { fondu: 0 }));
        dire('jouent a la fin: ' + await jouent());
        """)
        for line in ["fond: {\"ok\":true}", "absent: media_absent", "hors contrat: message_invalide", "bruitage: {\"ok\":true}",
                     "jouent: fond alarme false", "evenement: {\"id\":\"alarme\",\"type\":\"son_fini\",\"v\":1}",
                     "jouent apres: fond false", "couper: {\"ok\":true}", "jouent a la fin: rien false"] {
            XCTAssertTrue(app.webViews.staticTexts[line].waitForExistence(timeout: 20), "missing line « \(line) »")
        }
        attachScreenshot("table-sound", of: app)
    }

    /// A sound of four seconds, the app left for eight: it is over when the app is back only if it went on meanwhile, where
    /// the page's own audio is interrupted. It does NOT prove `UIBackgroundModes`: a simulator does not suspend the app, and
    /// this passes without it. Only a real iPad tells.
    func testLeavingTheAppDoesNotInterruptTheSound() throws {
        let app = try launchTable("""
        document.addEventListener('visibilitychange', async () => {
          if (!document.hidden) dire('au retour: ' + await jouent());
        });
        dire('long: ' + await son('demarrer', { id: 'long', media: '\(long)', nom: 'Long', lecture: 'musique', boucle: false, gain_db: 0, fondu: 0 }));
        dire('au depart: ' + await jouent());
        """)
        XCTAssertTrue(app.webViews.staticTexts["au depart: long false"].waitForExistence(timeout: 20), app.debugDescription)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        Thread.sleep(forTimeInterval: 8)
        app.activate()
        let back = app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'au retour'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(back.label, "au retour: rien false")
    }

    private func launchTable(_ script: String) throws -> XCUIApplication {
        let page = """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON--></head><body><script type="module">
        const dire = (texte) => { const p = document.createElement('p'); p.textContent = texte; document.body.append(p); };
        const trie = (o) => Object.fromEntries(Object.entries(o).sort());
        let finir; const fini = new Promise((f) => { finir = f; });
        window.__kanevas = { recevoir: (e) => { if (e.type === 'son_fini') finir(trie(e)); } };
        const pont = (ordre, champs) => webkit.messageHandlers.kanevas.postMessage({ v: 1, type: 'son', ordre, ...champs });
        const son = (ordre, champs) => pont(ordre, champs).then((r) => JSON.stringify(r), (e) => e.message);
        const jouent = async () => { const e = await pont('etat'); return (e.sons.map((s) => s.id).join(' ') || 'rien') + ' ' + e.interrompu; };
        \(script)
        </script></body></html>
        """
        try Data(page.utf8).write(to: folder.appendingPathComponent("index.html"))
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE", "-KANEVAS_TABLE_SITE", folder.path,
                                "-KANEVAS_TABLE_MEDIA", folder.appendingPathComponent("medias").path]
        app.launch()
        return app
    }

    /// A WAV file, mono, 16 bits, 8 kHz: a tone 60 dB under full scale.
    private func wave(seconds: Double) -> Data {
        let rate = 8_000, count = Int(seconds * Double(rate))
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data += Data("RIFF".utf8); add(UInt32(36 + 2 * count)); data += Data("WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(2 * rate)); add(UInt16(2)); add(UInt16(16))
        data += Data("data".utf8); add(UInt32(2 * count))
        for index in 0..<count { add(Int16(32 * sin(Double(index) * 2 * .pi * 440 / Double(rate)))) }
        return data
    }
}
