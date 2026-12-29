import XCTest

/// The whole evening against a real Kanevas (AD-table-10): the token, a session brought down and taken away, the site out of
/// reach, the app killed, what was played sent back, and the lease with it. A page written by the test stands for the site's.
///
/// It needs a Kanevas that has the table; the pinned one may be older, and the test is then skipped. Another build is named by
/// `KANEVAS_TABLE_WEB` (`docs/tests.md`).
final class TableSyncTests: XCTestCase {
    private var folder: URL!
    private var stub: StubServer!
    private var token = ""
    private let door = "/api/v1/univers/1/outils/table/seance", session = "le-phare-1"

    override func setUpWithError() throws {
        continueAfterFailure = false
        let source = try ProcessInfo.processInfo.environment["KANEVAS_TABLE_WEB"] ?? KanevasWeb.path()
        try XCTSkipUnless(FileManager.default.fileExists(atPath: source + "/dist/outils/table/routes-hors-ligne.js"),
                          "this Kanevas has no table: \(source)")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("synchro-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("site"), withIntermediateDirectories: true)
        try Data(page.utf8).write(to: folder.appendingPathComponent("site/index.html"))
        stub = StubServer(port: try XCTUnwrap(StubServer.freePort()), source: source)
        addTeardownBlock { [stub, folder] in
            stub?.stop()
            try? FileManager.default.removeItem(at: folder!)
        }
        try stub.start()
        try prepareSession()
    }

    func testAnEveningWithoutTheSite() throws {
        // « Mes jetons d'API », signed in: the token goes in the Keychain.
        var app = launch("compte/jetons")
        app.signIn(account: "Antor")
        XCTAssertTrue(app.webViews.buttons["Se connecter en tant que Antor"].waitForNonExistence(timeout: 20))
        app.terminate()
        app = launch("compte/jetons")
        XCTAssertTrue(app.buttons["tableToken"].waitForExistence(timeout: 30), app.debugDescription)
        attachScreenshot("sync-tokens-page", of: app)
        app.buttons["tableToken"].tap()
        app.secureTextFields["tokenField"].tap()
        app.secureTextFields["tokenField"].typeText(token)
        app.textFields["universeField"].tap()
        app.textFields["universeField"].typeText("1")
        app.buttons["saveToken"].tap()
        XCTAssertTrue(app.textFields["universeField"].waitForNonExistence(timeout: 20), app.debugDescription)
        app.terminate()

        // The day before: down, then taken away.
        app = launch("")
        XCTAssertTrue(app.buttons["openTable"].waitForExistence(timeout: 30), app.debugDescription)
        attachScreenshot("sync-home", of: app)
        app.buttons["openTable"].tap()
        see("serveur: le-phare-1", in: app)
        act("descendre", in: app, says: "descendre: null")
        see("ici: medias 1/1, bail non, partie null", in: app)
        XCTAssertTrue(try lease() is NSNull)
        act("emporter", in: app, says: "emporter: null")
        see("ici: medias 1/1, bail oui, partie 1.le-phare-1.b1", in: app)
        XCTAssertEqual((try lease() as? [String: Any])?["statut"] as? String, "actif")
        act("jouer", in: app, says: "joue: 1")

        // The site goes away. What is asked of it says so, the game goes on, and the app is killed.
        stub.pause()
        act("rendre", in: app, says: "rendre: hors_reseau")
        act("jouer", in: app, says: "joue: 2")
        act("jouer", in: app, says: "joue: 3")
        app.terminate()
        app = launch("")
        XCTAssertTrue(app.staticTexts["unreachableMessage"].waitForExistence(timeout: 30), app.debugDescription)
        app.buttons["openTable"].tap()
        see("serveur: hors_reseau", in: app)
        see("ici: medias 1/1, bail oui, partie 1.le-phare-1.b1", in: app)
        act("jouer", in: app, says: "joue: 4")

        // It is back: sent halfway, played again, brought down again without hiding the game, given back.
        try stub.start()
        act("remonter", in: app, says: "remonter: null")
        act("jouer", in: app, says: "joue: 5")
        act("descendre", in: app, says: "descendre: null")
        see("ici: medias 1/1, bail oui, partie 1.le-phare-1.b1", in: app)
        act("rendre", in: app, says: "rendre: null")
        see("rangees_en seance, avertissements [], dernier_n 5", in: app)
        attachScreenshot("sync-given-back", of: app)
        XCTAssertTrue(try lease() is NSNull)
        let journal = try ask("GET", "\(door)/seances/\(session)/journal")
        let filed = String(decoding: try JSONSerialization.data(withJSONObject: journal), as: UTF8.self)
        for n in 1...5 { XCTAssertEqual(filed.components(separatedBy: "\"b1.\(n)\"").count - 1, 1, "entry \(n) in \(filed)") }
        act("retirer", in: app, says: "retire: {\"ok\":true}")

        // The token is nowhere in what the app keeps beside the Keychain.
        for file in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            let data = FileManager.default.contents(atPath: folder.appendingPathComponent(file).path) ?? Data()
            XCTAssertNil(data.range(of: Data(token.utf8)), file)
        }
    }

    private func launch(_ path: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE_SITE", folder.appendingPathComponent("site").path,
                                "-KANEVAS_TABLE_BASE", folder.appendingPathComponent("base").path]
        app.launch(pointingAt: stub.baseURL.appendingPathComponent(path))
        return app
    }

    private func see(_ line: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts[line].firstMatch.waitForExistence(timeout: 30), "missing « \(line) » in \(app.debugDescription)")
    }

    /// Each gesture clears the lines of the one before.
    private func act(_ button: String, in app: XCUIApplication, says line: String) {
        app.webViews.buttons[button].tap()
        see(line, in: app)
    }

    // MARK: The site

    private func lease() throws -> Any? { try ask("GET", "\(door)/seances/\(session)")["bail"] }

    /// A session with one picture, prepared by the token door, then opened by the GM.
    private func prepareSession() throws {
        _ = try ask("PUT", "/api/univers/1/outils/table/seance/activation", ["active": true])
        let made = try ask("POST", "/api/compte/jetons", [
            "nom": "Table", "dureeJours": 30, "contenu": true, "outils": ["table/seance"],
            "acces": ["tous": false, "univers": [["universId": 1, "niveau": "ecriture"]]] as [String: Any]])
        token = try XCTUnwrap(made["valeur"] as? String)
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        var form = Data("--k\r\nContent-Disposition: form-data; name=\"nom\"\r\n\r\nPlan\r\n--k\r\n".utf8)
        form += Data("Content-Disposition: form-data; name=\"fichier\"; filename=\"plan.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
        form += png + Data("\r\n--k--\r\n".utf8)
        _ = try ask("PUT", "/api/v1/univers/1/fichiers/plan-du-phare", data: form, type: "multipart/form-data; boundary=k")
        _ = try ask("PUT", "/api/v1/univers/1/fiches/le-phare", [
            "type": "aventure", "titre": "Le phare", "sections": [["cle": "la-lanterne", "titre": "La lanterne", "contenu": "Une lumière."]]])
        _ = try ask("PUT", "\(door)/scenarios/le-phare/elements", ["elements": [
            ["cle": "plan", "genre": "image", "forme": 1, "section": "la-lanterne",
             "donnees": ["fichier": "plan-du-phare", "titre": "Plan", "surprise": false] as [String: Any]] as [String: Any]]])
        let place = "\(door)/seances/\(session)"
        _ = try ask("PUT", place, ["titre": "Le phare", "serie": "Essai"])
        _ = try ask("PUT", place + "/scenarios", ["version_lue": 1, "scenarios": [["fiche": "le-phare"]]])
        _ = try ask("PUT", place + "/scenes", ["version_lue": 2, "scenes": [
            ["cle": "lanterne", "titre": "La lanterne", "fiche": "le-phare", "section": "la-lanterne"]]])
        // a token prepares and reads back, it never plays: the opening is the GM's, by the site's own door
        _ = try ask("POST", "/api/univers/1/outils/table/seance/seances/\(session)/commandes", ["geste": "geste-000001", "commandes": [
            ["sorte": "table/socle:ouvrir", "forme": 1, "donnees": [String: Any]()] as [String: Any]]])
    }

    private func ask(_ method: String, _ path: String, _ body: [String: Any]? = nil, data: Data? = nil,
                     type: String = "application/json") throws -> [String: Any] {
        var request = URLRequest(url: try XCTUnwrap(URL(string: path, relativeTo: stub.baseURL)))
        request.httpMethod = method
        request.httpBody = try data ?? body.map { try JSONSerialization.data(withJSONObject: $0) }
        if request.httpBody != nil { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        if path.hasPrefix("/api/v1/") { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        else { try signIn() }
        let (status, answer) = try send(request)
        XCTAssertTrue((200..<300).contains(status), "\(method) \(path): \(status) \(String(decoding: answer, as: UTF8.self))")
        return (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] ?? [:]
    }

    /// The session of the site, in the cookies of the test's own process.
    private func signIn() throws {
        var request = URLRequest(url: stub.baseURL.appendingPathComponent("connexion-bouchon"))
        request.httpMethod = "POST"
        request.httpBody = Data("compte=antor".utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try send(request)
    }

    private func send(_ request: URLRequest) throws -> (Int, Data) {
        let done = expectation(description: "\(request.httpMethod ?? "") \(request.url?.path ?? "")")
        var result: (Int, Data)?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            result = (response as? HTTPURLResponse).map { ($0.statusCode, data ?? Data()) }
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 20)
        return try XCTUnwrap(result)
    }

    // MARK: The page

    /// It plays notes: entries the server folds, and whose state it computes for itself.
    private var page: String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON-->
        <meta name="viewport" content="width=device-width"></head><body><div id="lignes"></div><script type="module">
        const lignes = document.getElementById('lignes');
        const dire = (texte) => { const p = document.createElement('p'); p.textContent = texte; lignes.append(p); };
        const pont = (type, champs = {}) => webkit.messageHandlers.kanevas.postMessage({ v: 1, type, ...champs });
        const univers = 1, seance = '\(session)';
        const ici = async () => (await pont('seances')).seances[0];
        const montrer = async () => { const s = await ici();
          if (s) dire(`ici: medias ${s.medias.presents}/${s.medias.attendus}, bail ${s.bail ? 'oui' : 'non'}, partie ${s.partie}`); };
        const evenements = [];
        let suivre = () => {};
        window.__kanevas = { recevoir: (e) => { evenements.push(e); suivre(); } };
        const mener = async (nom, type, champs) => {
          let suivi;
          try { ({ suivi } = await pont(type, champs)); } catch (e) { return dire(nom + ': ' + e.message); }
          const fini = await new Promise((rendre) => { suivre = () => {
            const e = evenements.find((x) => x.type === 'progression' && x.suivi === suivi && x.fini);
            if (e) rendre(e); }; suivre(); });
          if (type === 'emporter' && fini.empreinte) await creer(fini.empreinte);
          await montrer();
          const r = type === 'remonter' && fini.reponse ? JSON.parse(fini.reponse) : null;
          if (r) dire(`rangees_en ${r.rangees_en}, avertissements ${JSON.stringify(r.avertissements)}, dernier_n ${r.dernier_n}`);
          dire(nom + ': ' + fini.refus);
        };
        const creer = async (empreinte) => {
          const paquet = JSON.parse((await pont('lire_paquet', { empreinte })).paquet), { bail } = await ici();
          const plume = JSON.parse(bail).bail;
          await pont('creer_partie', { partie: `${univers}.${seance}.${plume}`, univers, seance, empreinte, plume, rang_depart: paquet.journal.dernier_rang,
            dernier_n: 0, etats: Object.fromEntries(Object.entries(paquet.etats).map(([k, v]) => [k, JSON.stringify(v)])),
            journal: paquet.journal.entrees.map((l) => ({ rang: l.rang, id: l.entree.id, entree: JSON.stringify(l.entree), public: null })) });
        };
        const jouer = async () => {
          const cle = (await ici()).partie, { partie, etats } = await pont('lire_partie', { partie: cle });
          const n = partie.dernier_n + 1, note = `n-note000${n}`, fil = JSON.parse(etats.fil), apres = { texte: `Note ${n}`, scene: null, soiree: null };
          fil.etat.notes[note] = apres;
          fil.version += 1;
          const entree = { v: 1, id: `${partie.plume}.${n}`, le: new Date().toISOString(), sorte: 'table/fil:noter', forme: 1, regles: 1,
            acteur: { compte: 1, role: 'mj', porte: 'app' }, donnees: { texte: apres.texte }, cles: [note.slice(2)],
            ecarts: [{ espace: 'fil', chemin: `/notes/${note}`, g: 'valeur', apres }], dit: { modele: 'fil.noter', donnees: { note, texte: apres.texte } }, annulable: 'toujours' };
          await pont('ecrire', { partie: cle, version: partie.version, entrees: [{ rang: partie.dernier_rang + 1, n, id: entree.id,
            entree: JSON.stringify(entree), public: null }], etats: { fil: JSON.stringify(fil) } });
          dire('joue: ' + n);
        };
        const gestes = {
          descendre: () => mener('descendre', 'descendre', { univers, seance }),
          emporter: () => mener('emporter', 'emporter', { univers, seance, modules: ['socle', 'fil'].map((m) => ({ cle: 'table/' + m, regles: 1, forme: 1 })) }),
          jouer,
          remonter: async () => mener('remonter', 'remonter', { partie: (await ici()).partie, fin: false }),
          rendre: async () => mener('rendre', 'remonter', { partie: (await ici()).partie, fin: true }),
          retirer: async () => dire('retire: ' + JSON.stringify(await pont('supprimer_paquet', { empreinte: (await ici()).empreinte }))),
        };
        for (const [nom, faire] of Object.entries(gestes)) {
          const bouton = document.createElement('button');
          bouton.textContent = nom;
          bouton.style = 'font-size: 20px; margin: 8px';
          bouton.onclick = async () => { lignes.replaceChildren(); try { await faire(); } catch (e) { dire(nom + ' erreur: ' + e.message); } };
          document.body.prepend(bouton);
        }
        try { dire('serveur: ' + JSON.parse((await pont('seances_serveur', { univers })).reponse).seances.map((s) => s.cle)); }
        catch (e) { dire('serveur: ' + e.message); }
        await montrer();
        </script></body></html>
        """
    }
}
