import XCTest

/// An animated display (AD-table-11) in the real web views, on both screens: its page, its module and its picture come out of
/// the archive of the session, and its frame reaches nothing else.
final class TableDisplayTests: XCTestCase {
    private var folder: URL!
    /// The archive the package of the examples lists, under the name its views give it.
    private let print = String(repeating: "000d", count: 16), size = 61_440

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("affichage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("site"), withIntermediateDirectories: true)
        try fileSession(in: folder, media: [:])
        try archive([("manifeste.json", "{\"entree\":\"pages/écran.html\"}"), ("pages/écran.html", display), ("pages/style.css", "body{margin:7px}"),
                     ("scripts/ecran.js", script), ("images/point.svg", "<svg xmlns='http://www.w3.org/2000/svg' width='30' height='20'/>")])
            .write(to: folder.appendingPathComponent("base/medias/\(print)"))
        try Data(page.utf8).write(to: folder.appendingPathComponent("site/index.html"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testADisplayPlaysInItsCageOnBothScreens() {
        let app = XCUIApplication()
        app.launchArguments += ["-KANEVAS_TABLE", "-KANEVAS_TABLE_FAKE_SCREEN",
                                "-KANEVAS_TABLE_SITE", folder.appendingPathComponent("site").path,
                                "-KANEVAS_TABLE_BASE", folder.appendingPathComponent("base").path,
                                "-KANEVAS_TABLE_SEED", folder.appendingPathComponent("depart.json").path]
        app.launch()
        for door in ["mj", "joueurs"] {
            if door == "joueurs" { app.buttons["fakeScreen"].tap() }
            // A picture the archive lacks: the game master sees that it is missing, the television shows nothing.
            for line in ["origine null, marge 7px, image 30", "absente: \(door == "mj" ? "visible" : "hidden")", "page autour: refuse",
                         "pont: refuse", "medias: refuse", "dehors: refuse", "rangement: refuse", "tour 3"] {
                XCTAssertTrue(app.webViews.staticTexts["\(door) \(line)"].waitForExistence(timeout: 30),
                              "missing « \(door) \(line) » in \(app.debugDescription)")
            }
        }
        // The players name it by its key; the print is an address for the game master only, and so is the manifest.
        XCTAssertTrue(app.webViews.staticTexts["par empreinte: 404, manifeste: 404"].waitForExistence(timeout: 10), app.debugDescription)
        attachScreenshot("table-display", of: app)
    }

    private var display: String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><link rel="stylesheet" href="style.css">
        <script type="module" src="../scripts/ecran.js"></script></head><body><img src="../images/point.svg"></body></html>
        """
    }

    /// It is told by a message who looks and what to show, as a real one is.
    private var script: String {
        """
        addEventListener('message', async ({ data }) => {
          const dire = (texte) => { const p = document.createElement('p'); p.textContent = data.pour + ' ' + texte; document.body.append(p); };
          const essai = async (nom, faire) => { try { dire(nom + ': ' + await faire()); } catch { dire(nom + ': refuse'); } };
          dire('origine ' + origin + ', marge ' + getComputedStyle(document.body).marginTop + ', image ' + document.images[0].naturalWidth);
          const absente = document.body.appendChild(new Image());
          await new Promise((fini) => { absente.onerror = () => setTimeout(fini); absente.src = '../images/absente.svg'; });
          dire('absente: ' + getComputedStyle(absente).visibility);
          await essai('page autour', () => parent.document.title);
          await essai('pont', () => webkit.messageHandlers.kanevas.postMessage({ v: 1, type: 'seances' }));
          await essai('medias', async () => (await fetch('/_app/medias/\(print)')).status);
          await essai('dehors', async () => (await fetch('https://example.org/', { mode: 'no-cors' })).type);
          await essai('rangement', () => localStorage.length);
          dire('tour ' + data.etat.tour);
        }, { once: true });
        """
    }

    private var page: String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><!--KANEVAS_BOUCHON--></head><body><script type="module">
        const porte = document.querySelector('meta[name=kanevas-app]').content;
        const montrer = (nom, etat) => {
          const cadre = document.createElement('iframe');
          cadre.sandbox = 'allow-scripts';
          cadre.style = 'width: 90%; height: 420px';
          cadre.src = '/_app/artefacts/' + nom + '/';
          cadre.onload = () => cadre.contentWindow.postMessage({ pour: porte, etat }, '*');
          document.body.append(cadre);
        };
        if (porte === 'mj') {
          await webkit.messageHandlers.kanevas.postMessage({ v: 1, type: 'joueurs', vue: { tour: 3 }, medias: {},
            artefacts: { 'tableau-de-course': '\(print)' } });
          montrer('\(print)', { tour: 3 });
        } else {
          window.__kanevas = { recevoir: async ({ vue }) => {
            montrer('tableau-de-course', vue);
            const p = document.createElement('p');
            const statut = async (suite) => (await fetch('/_app/artefacts/' + suite)).status;
            p.textContent = 'par empreinte: ' + await statut('\(print)/') + ', manifeste: ' + await statut('tableau-de-course/manifeste.json');
            document.body.append(p);
          } };
        }
        </script></body></html>
        """
    }

    /// A ZIP archive of the size the package says, its files stored, a note filling the rest. The app does not read the control
    /// sums: the whole archive has a print.
    private func archive(_ files: [(name: String, text: String)]) -> Data {
        func number(_ value: Int, _ length: Int) -> [UInt8] { (0..<length).map { UInt8(value >> ($0 * 8) & 0xff) } }
        var bytes = Data(), directory = Data()
        for (name, text) in files {
            let size = text.utf8.count, sizes = number(size, 4) + number(size, 4) + number(name.utf8.count, 2)
            // Version, names in UTF-8, stored, no date, no sum.
            let common = number(20, 2) + number(0x800, 2) + number(0, 2) + number(0, 8)
            directory += number(0x0201_4b50, 4) + number(20, 2) + common + sizes + number(0, 12) + number(bytes.count, 4) + Array(name.utf8)
            bytes += number(0x0403_4b50, 4) + common + sizes + number(0, 2) + Array(name.utf8) + Array(text.utf8)
        }
        let start = bytes.count, note = size - start - directory.count - 22
        bytes += directory
        bytes += number(0x0605_4b50, 4) + number(0, 4) + number(files.count, 2) + number(files.count, 2) + number(directory.count, 4)
        bytes += number(start, 4) + number(note, 2)
        return bytes + Data(repeating: 32, count: note)
    }
}
