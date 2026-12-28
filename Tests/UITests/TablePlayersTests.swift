import XCTest

/// The players' screen (AD-table-9): the game master's page pushes views, the players' page writes what it was handed and
/// what it can reach. A UI test cannot plug the simulator's external display (`simctl` does not answer from inside it): half
/// of the iPad stands for it, plugged by a Debug button. The real display is checked by hand (`docs/tests.md`).
final class TablePlayersTests: XCTestCase {
    private var folder: URL!
    private let first = String(repeating: "0001", count: 16), second = String(repeating: "0002", count: 16)

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("joueurs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("site"), withIntermediateDirectories: true)
        try fileSession(in: folder, media: [first: 184_320, second: 231_424])
        try Data(page.utf8).write(to: folder.appendingPathComponent("site/index.html"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testThePlayersGetTheLastViewAndNothingElse() {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE", "-KANEVAS_TABLE_FAKE_SCREEN",
                                "-KANEVAS_TABLE_SITE", folder.appendingPathComponent("site").path,
                                "-KANEVAS_TABLE_BASE", folder.appendingPathComponent("base").path,
                                "-KANEVAS_TABLE_SEED", folder.appendingPathComponent("depart.json").path]
        app.launch()
        let texts = app.webViews.staticTexts
        func see(_ line: String) { XCTAssertTrue(texts[line].waitForExistence(timeout: 30), "missing « \(line) » in \(app.debugDescription)") }

        // Pushed twice before there is a screen, then plugged: the last view alone, and of its media the ones it names.
        see("avant: false")
        see("pousse deux: {\"branche\":false}")
        app.buttons["fakeScreen"].tap()
        see("ecran: true")
        see("porte: joueurs, pont: undefined")
        see("vue deux, medias 404 200, empreinte 404, base 404")
        see("ordre: a b c d e f g h")
        // One the device lacks, one that is no picture, then a true one in its place: never the « ? » of the browser.
        see("images: hidden hidden, puis visible")
        XCTAssertFalse(texts["vue un, medias 200 404, empreinte 404, base 404"].exists)

        // A view pushed while the screen is there.
        app.webViews.buttons["pousser un"].tap()
        see("pousse un: {\"branche\":true}")
        see("vue un, medias 200 404, empreinte 404, base 404")
        attachScreenshot("table-players", of: app)

        // Unplugged, then plugged again: the last view is back without a gesture.
        app.buttons["fakeScreen"].tap()
        see("ecran: false")
        XCTAssertFalse(texts["porte: joueurs, pont: undefined"].exists)
        app.buttons["fakeScreen"].tap()
        see("vue un, medias 200 404, empreinte 404, base 404")
        XCTAssertFalse(texts["vue deux, medias 404 200, empreinte 404, base 404"].exists)
    }

    /// One page for both doors, as the site is. The players' part listens late, as the site does.
    private var page: String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON--></head><body><script type="module">
        const dire = (texte) => { const p = document.createElement('p'); p.textContent = texte; document.body.append(p); };
        const porte = document.querySelector('meta[name=kanevas-app]').content;
        const pont = (message) => webkit.messageHandlers.kanevas.postMessage({ v: 1, ...message }).catch((e) => e.message);
        const vues = { un: { jeton1: '\(first)' }, deux: { jeton2: '\(second)' } };
        const pousser = async (nom) => dire('pousse ' + nom + ': ' + JSON.stringify(await pont({ type: 'joueurs',
          vue: { nom, par: { h: 8, c: 3, a: 1, g: 7, e: 5, b: 2, f: 6, d: 4 } }, medias: vues[nom], artefacts: {} })));
        const statut = async (adresse) => (await fetch(adresse)).status;
        if (porte === 'mj') {
          window.__kanevas = { recevoir: (e) => { if (e.type === 'ecran') dire('ecran: ' + e.branche); } };
          dire('avant: ' + (await pont({ type: 'etat' })).ecran.branche);
          await pousser('un');
          await pousser('deux');
          const bouton = document.createElement('button');
          bouton.textContent = 'pousser un';
          bouton.onclick = () => pousser('un');
          document.body.append(bouton);
        } else {
          dire('porte: ' + porte + ', pont: ' + typeof window.webkit?.messageHandlers?.kanevas);
          await new Promise((fini) => setTimeout(fini, 800));
          window.__kanevas = { recevoir: async ({ type, vue }) => {
            dire(type + ' ' + vue.nom + ', medias ' + await statut('/_app/medias/jeton1') + ' ' + await statut('/_app/medias/jeton2')
              + ', empreinte ' + await statut('/_app/medias/' + '\(first)') + ', base ' + await statut('/_app/v1/seances'));
            dire('ordre: ' + Object.keys(vue.par).join(' '));
            const image = async (adresse, i = document.body.appendChild(new Image(60, 40))) => {
              await new Promise((fini) => { i.onload = i.onerror = () => setTimeout(fini); i.alt = 'Le quai'; i.src = adresse; });
              return i;
            };
            const voit = (i) => getComputedStyle(i).visibility;
            const absente = await image('/_app/medias/absente'), autre = await image('/_app/medias/jeton2');
            const avant = voit(absente) + ' ' + voit(autre);
            await image("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='6' height='4'/>", absente);
            dire('images: ' + avant + ', puis ' + voit(absente));
          } };
        }
        </script></body></html>
        """
    }
}
