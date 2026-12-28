import XCTest

/// The local base of the table mode (AD-table-8) through the real bridge: a page written by the test posts the messages of
/// the contract, the app is killed while it writes, and another page reads what is left.
final class TableBaseTests: XCTestCase {
    private var folder: URL!
    private let medium = String(repeating: "0001", count: 16)

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("partie-\(UUID().uuidString)")
        for name in ["site/assets", "base/medias"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        // The session of the examples, as a download leaves it, with one of its media.
        let package = try example("reponses/lire-paquet"), sessions = try example("reponses/seances")
        let line = try XCTUnwrap((sessions["seances"] as? [[String: Any]])?.first)
        let seed: [String: Any] = ["univers": try XCTUnwrap(line["univers"]), "paquet": try XCTUnwrap(package["paquet"]),
                                   "bail": try XCTUnwrap(line["bail"])]
        try JSONSerialization.data(withJSONObject: seed).write(to: folder.appendingPathComponent("depart.json"))
        try Data(repeating: 7, count: 184_320).write(to: folder.appendingPathComponent("base/medias/" + medium))
        for name in ["creer-partie", "lire-partie", "lire-paquet", "supprimer-paquet"] {
            try JSONSerialization.data(withJSONObject: example(name))
                .write(to: folder.appendingPathComponent("site/assets/\(name).json"))
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testWhatWasAnsweredSurvivesAKillOfTheApp() throws {
        var app = try launchTable(seeded: true, """
        const avant = await seance();
        dire('avant: ' + avant.partie + ' ' + avant.medias.presents + '/' + avant.medias.attendus);
        const media = await fetch('/_app/medias/\(medium)');
        dire('media: ' + media.status + ' ' + media.headers.get('Content-Type') + ' ' + (await media.arrayBuffer()).byteLength);
        dire('creee: ' + JSON.stringify(await pont(await exemple('creer-partie'))));
        // Twenty gestures leave at once, each on the version the one before will give: they must be taken in their order.
        const ecrits = dire('ecrits: 0');
        for (let n = 1; ; n += 20) {
          const reponses = await Promise.all(Array.from({ length: 20 }, (_, i) => ecrire(n + i)));
          if (reponses.some((r, i) => r.version !== n + i)) { dire('refus: ' + JSON.stringify(reponses)); break; }
          ecrits.textContent = 'ecrits: ' + (n + 19);
        }
        """)
        XCTAssertTrue(app.webViews.staticTexts["avant: null 1/20"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.webViews.staticTexts["media: 200 image/webp 184320"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.webViews.staticTexts["creee: {\"version\":0}"].waitForExistence(timeout: 10), app.debugDescription)
        let written = app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'ecrits: '")).firstMatch
        let some = expectation(for: NSPredicate(format: "NOT (label IN {'ecrits: 0', 'ecrits: 20', 'ecrits: 40'})"), evaluatedWith: written)
        wait(for: [some], timeout: 30)
        let answered = try XCTUnwrap(Int(written.label.dropFirst("ecrits: ".count)), app.debugDescription)
        app.terminate()

        app = try launchTable(seeded: false, """
        const { partie, etats } = await pont(await exemple('lire-partie'));
        let lignes = [], lues;
        do {
          lues = (await pont({ v: 1, type: 'lire_journal', partie: partie.cle, apres_rang: lignes.at(-1)?.rang ?? 0, limite: 500 })).entrees;
          lignes = lignes.concat(lues);
        } while (lues.length);
        const ici = lignes.filter((l) => l.origine === 'ici');
        const suite = ici.every((l, i) => l.id === 'b3.' + (i + 1) && l.rang === 73 + i && l.entree === entree(i + 1));
        dire('relu: ' + [partie.version, partie.dernier_n, partie.a_remonter, ici.length, JSON.parse(etats.fil).tour].join(' '));
        dire('suite: ' + suite + ' ' + partie.dernier_rang + ' ' + lignes.length);
        dire('listee: ' + (await seance()).partie);
        dire('encore: ' + JSON.stringify(await ecrire(partie.version + 1)));
        dire('double: ' + JSON.stringify(await ecrire(partie.version + 1)));
        dire('perimee: ' + await ecrire(partie.version + 3, partie.version));
        dire('supprimer: ' + await pont({ ...await exemple('supprimer-paquet'), empreinte: partie.empreinte_paquet }));
        dire('supprimer un absent: ' + await pont(await exemple('supprimer-paquet')));
        dire('hors contrat: ' + await pont({ v: 1, type: 'lire_partie' }));
        dire('etat: ' + Object.keys(await pont({ v: 1, type: 'etat' })).sort().join(' '));
        """)
        let read = app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'relu: '")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 30), app.debugDescription)
        let numbers = read.label.dropFirst("relu: ".count).split(separator: " ").compactMap { Int($0) }
        let filed = try XCTUnwrap(numbers.first)
        XCTAssertGreaterThanOrEqual(filed, answered, "a gesture was answered and is not there")
        XCTAssertEqual(numbers, Array(repeating: filed, count: 5), "the journal, the state and the party do not say the same")
        for line in ["suite: true \(72 + filed) \(72 + filed)", "listee: 7.balise-muette-1.b3", "encore: {\"version\":\(filed + 1)}",
                     "double: {\"version\":\(filed + 1)}", "perimee: perimee", "supprimer: partie_existante",
                     "supprimer un absent: paquet_inconnu", "hors contrat: message_invalide",
                     "etat: app appareil ecran jeton reseau univers"] {
            XCTAssertTrue(app.webViews.staticTexts[line].waitForExistence(timeout: 10), "missing line « \(line) » in \(app.debugDescription)")
        }
        attachScreenshot("table-base", of: app)
    }

    func testThePageIsToldWhenTheAppIsBack() throws {
        let app = try launchTable(seeded: false, """
        window.__kanevas = { recevoir: (e) => dire('recu: ' + JSON.stringify(e)) };
        dire('pret: ' + (await pont({ v: 1, type: 'seances' })).seances.length);
        """)
        XCTAssertTrue(app.webViews.staticTexts["pret: 0"].waitForExistence(timeout: 30), app.debugDescription)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        let told = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS '\"reprise\"'")).firstMatch
        XCTAssertTrue(told.waitForExistence(timeout: 20), app.debugDescription)
    }

    /// The copy of the site's examples of this repository (`Tests/UnitTests/Fixtures/README.md`).
    private func example(_ name: String) throws -> [String: Any] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("UnitTests/Fixtures/pont/\(name).json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func launchTable(seeded: Bool, _ script: String) throws -> XCUIApplication {
        let page = """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON--></head><body><script type="module">
        const dire = (texte) => { const p = document.createElement('p'); p.textContent = texte; document.body.append(p); return p; };
        const pont = (message) => webkit.messageHandlers.kanevas.postMessage(message).catch((e) => e.message);
        const exemple = async (nom) => (await fetch('/assets/' + nom + '.json')).json();
        const seance = async () => (await pont({ v: 1, type: 'seances' })).seances[0];
        const entree = (n) => `{"v":1, "n":${n}, "t":"e\\u0301 é"}`;
        const ecrire = (n, version = n - 1) => pont({ v: 1, type: 'ecrire', partie: '7.balise-muette-1.b3', version,
          entrees: [{ rang: 72 + n, n, id: 'b3.' + n, entree: entree(n), public: null }], etats: { fil: JSON.stringify({ tour: n }) } });
        \(script)
        </script></body></html>
        """
        try Data(page.utf8).write(to: folder.appendingPathComponent("site/index.html"))
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE", "-KANEVAS_TABLE_SITE", folder.appendingPathComponent("site").path,
                                "-KANEVAS_TABLE_BASE", folder.appendingPathComponent("base").path]
        if seeded { app.launchArguments += ["-KANEVAS_TABLE_SEED", folder.appendingPathComponent("depart.json").path] }
        app.launch()
        return app
    }
}
