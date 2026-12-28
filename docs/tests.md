# Tests

## Levels

- **Unit** (`KanevasUnitTests`): pure logic of `KanevasCore`. Local level: `-only-testing:KanevasUnitTests`.
- **UI** (`KanevasUITests`, iPad simulator): the app launched with `-KANEVAS_URL` against the Kanevas stub; screenshots are
  attached to the report (`XCTAttachment`, `keepAlways`) and land in `.banc/captures/`.

`UnreachableStatesTests` (UI) starts a loopback `StatusServer` (`Tests/UITests/Harness/StatusServer.swift`, no `node`, no Kanevas stub) that always answers a chosen HTTP status, and checks E-2, Retry (also while the server is still down) and that a 404 stays on its page.

`UnreachableBoundariesTests` (UI, written from need B-6) uses its own private `RouteServer` (loopback, per-path status, no `node`, no Kanevas stub), which can also accept a connection and close it unanswered. It checks the bounds of the 5xx range (500 and 599 show E-2; 401, 403, 499 do not), a connection cut with no answer, Retry reloading the address that failed rather than the base one, and that a 500 on a sub-resource does not show E-2.

`LinksTests` (UI) serves its own page with an external link from a loopback HTTP server started by the test (no Kanevas stub),
launches the app with `-KANEVAS_URL` on it and `-KANEVAS_FAKE_OPENER` (Debug double recording the opened URL, read through the
`externalOpenCount` / `lastExternalURL` accessibility elements), and checks the view stays on its page.

`SessionTests` (UI, P-1 to P-3) starts the Kanevas stub and plays: first launch (account choice, sign-in, the stub's default landing page, then the map and a character sheet through the page's own links), relaunch after the process is terminated (no sign-in again: the stub's session cookie survives a kill, so nothing to work around in the app), and an expired session (relaunch with the Debug argument `-KANEVAS_CLEAR_SESSION`: sign-in shows again, then the landing page). One screenshot per journey.

All UI tests play on the bench with `xcodebuild test -scheme Kanevas -destination 'platform=iOS Simulator,name=iPad'`.
One UI class alone: add `-only-testing:KanevasUITests/<Class>` (e.g. `UnreachableBoundariesTests`). Other UI classes: `StubHarnessUITests` (the harness starts the stub), `StubSignInPageUITests` (account choice page), `OfflineTests` (P-4: nothing listens, then the stub starts and Retry loads its page).
Kanevas page: the UI tests serve a pinned, prebuilt release of Kanevas (nothing of it is built here). The pin is the one line of `KANEVAS_WEB_VERSION` at the repository root (a Release tag of `AntorFr/kanevas` that carries `kanevas-web-<version>.tar.gz`, e.g. `v0.50.0`); changing that line, and nothing else, changes the page the tests run against. The suite the chain plays is `xcodebuild test -scheme Kanevas -destination 'platform=iOS Simulator,name=iPad'`; the report lands in `.banc/rapport-tests/junit.xml`.
The bench needs `node` (>= 20), `curl`, `tar`, a SHA-256 tool and network (the first stub of a run also runs `npm ci --omit=dev` in the archive). Bench unreachable, or network/`node` missing: code 3 (not a red test); the harness then throws and the UI test fails (it is the bench, not the app, that is at fault).

`TableShellTests` (UI, table mode) serves a page written by the test through the real web view (`-KANEVAS_TABLE`, `-KANEVAS_TABLE_SITE <folder>`,
`-KANEVAS_TABLE_PATH <path>`, `/table` by default, all Debug only): Wasm type, ranges, HEAD, refused writes, 404s, a server that answers but is never reached,
80 loads cut while they flow, the bridge from the page and from a sandboxed frame. `testPinnedKanevasPageOpens` opens the home page of the
pinned archive (same needs as the stub tests; no stub is started).

`TableSoundTests` (UI, table mode) plays sounds made by the test through the real bridge and the simulator's audio (`-KANEVAS_TABLE_MEDIA
<folder>`, Debug only: each file named by its SHA-256 print, no extension), 60 dB under full scale. A simulator does not suspend the app: these
tests pass without `UIBackgroundModes`. **Only a real iPad** proves the sound with the iPad locked, a call, the television plugged and
unplugged, AirPlay, and what the ear hears.

Unit tests of the sound: `SoundBoardTests` plays the contract's messages one by one on a simulated engine and clock; `AudioEngineTests` plays the
real `AVAudioEngine` rendering into memory and measures the samples (decibels, fades, loop joins, volumes, resuming after an interruption). Checked by
hand there on 2026-12-28 (iOS 27.3 simulator), with files made by ffmpeg, extension or not: MP3 (constant and variable rate, with and
without a Xing header) and Ogg **Opus** play; the one Ogg **Vorbis** tried (ffmpeg's own encoder) is refused with `son_illisible`.

`TableBaseTests` (UI, table mode) creates the party of the examples through the real bridge, writes gestures without a pause, twenty at a time, kills the
app, and has another page read the base: every gesture answered is there, and journal, state and party agree. It also checks that `reprise` is sent when
the app is back. `-KANEVAS_TABLE_BASE <folder>` keeps the base in a folder of the test and `-KANEVAS_TABLE_SEED <file>` files a session as
a download would (`{ "univers", "paquet", "bail" }`), both Debug only.

Unit tests of the base: `TableStoreTests` on real files, among them a copy taken in the middle of a transaction, which is what a kill leaves;
`TableOrderTests` plays the story of the bridge examples and compares each answer with the contract's, byte for byte. Checked by hand on
2026-12-28 (iOS 27.3 simulator): the site's own engine and bridge store (`AntorFr/kanevas`, commit `0d86814b`) played 103 gestures on this
base, about a millisecond each; the same state print came back after a kill of the app, then of the page's process. **Only a real iPad**
tells the time a gesture takes on its disk, and what a power cut leaves.

`TablePlayersTests` (UI, table mode) pushes views through the real bridge and reads the players' page: the last view alone at a late plugging, the
media of that view only, no bridge, a view pushed live, the view back after unplugging. A UI test cannot plug the simulator's external
display (`simctl` does not reach its service from inside the simulator), so `-KANEVAS_TABLE_FAKE_SCREEN` (Debug only) shows a button that plugs the lower half of
the iPad in place of a screen; everything after the scene of the system is the real code. `PlayersViewTests` (unit) holds the message `joueurs` to
the contract. **The real scene is checked by hand**, in the table mode:

```sh
xcrun simctl io <device> screenConfig --display=external power on      # and off
xcrun simctl io <device> screenConfig --display=external geometry 1920x1080
xcrun simctl io <device> screenshot --display=external players.png
```

Done there on 2026-12-28 (iPad Air 13, iOS 27.3), on the site's own players' screen (`AntorFr/kanevas`, commit `332fb45b`): plugged before and after the
app, unplugged and plugged again, either page's process killed, another app opened then back, a second window asked for and closed; filmed
through five kills and three pluggings, never a white frame. The simulator mirrors no app, Apple's included: **only a real iPad** proves
that the site mode is still mirrored, AirPlay, a real television, its sound, and anything before iPadOS 27.

`TableEntryTests` (UI) puts a token in the real Keychain of the simulator, with a loopback server for the site: refused, without the tool, taken; the button
that opens the table, on which pages, over E-2; the way back; the token removed. `TableDisplayTests` (UI) plays an animated display on both screens and has
it try to get out of its frame, and ask for a picture the archive lacks: the game master sees that it is missing, the players nothing.
`-KANEVAS_SHOW_SLEEP` (Debug only) writes at the top left whether the iPad may go to sleep by itself: `TableEntryTests` reads it on the site, in the
table, back from another app, and back on the site. **Only a real iPad** proves that the screen stays on.

Checked by hand on 2026-12-28 on the real external display of the simulator (iPad Air 13, iOS 27.3), with the site's own players' screen
(`AntorFr/kanevas`, commit `ca009471`): an animated display drawn with its settings and its state; a view whose picture is absent, shown and
replaced for 25 seconds and filmed: the « ? » on none of 1,360 frames, on 463 of 1,343 before.

`SyncClientTests` (unit) plays the synchronisation against `FakeKanevas`, a double of the token door behind a `URLProtocol`: a download cut and resumed, a stale
package, a refused lease, a lease or an upload whose answer was lost, an entry the server forgot, the token in nothing that prints or is filed.
`TableSyncTests` (UI) does the evening against a **real Kanevas**: token, download, lease, site stopped, app killed, upload, session removed. It needs a Kanevas that has the
table; **the pinned one has not, and the test is skipped** until `KANEVAS_WEB_VERSION` moves. Against a local build of the site, laid out as the archive is
(`lancer-bouchon.mjs`, `VERSION`, `dist/`, `node_modules/`, links will do):

```sh
TEST_RUNNER_KANEVAS_TABLE_WEB=<folder> xcodebuild test … -only-testing:KanevasUITests/TableSyncTests
```

Done on 2026-12-28 (iPad Air 13, iOS 27.3 simulator, `AntorFr/kanevas` built around commit `731bc016`): five entries played, sent and folded by the server without a warning; the
token found neither in the system's log of the app (`log show --debug`) nor in its files. By hand the same day, with the site's own list of the
sessions (its commit `cee5000b`, `/table` added to its screens): taken away, ready to play, given back. **Only a real iPad** proves the Keychain of a sideloaded app, the network really cut (here
the server stops), a synchronisation while the iPad is locked, and the time a real session takes.

Unit tests of the table: `LocalRouterTests`, `ByteRangeTests`, `BridgeMessageTests`, `PackageManifestTests`, and `AppSchemeHandlerTests`, for
which `App/Table/AppSchemeHandler.swift` is compiled into the unit bundle (no host app) and played against a double of `WKURLSchemeTask`.
The bridge examples in `Tests/UnitTests/Fixtures/pont/` are a dated copy of the site's (see the README there): `BridgeMessageTests` decodes and
encodes back every one of them, `SoundBoardTests` answers those of `son` and `TableOrderTests` those of the base as the contract says.
`sh Tests/Scripts/embed-web-tests.sh` tests `Scripts/embed-web.sh` (by hand, no network, not part of the `xcodebuild` suite).

## Harness (`Tests/UITests/Harness/`)

- `StatusServer` (`Harness/StatusServer.swift`): loopback server answering one status, changeable during the test, a text of its own at chosen addresses, and 401 to a wrong token. `RouteServer` is a private copy inside `UnreachableBoundariesTests.swift` that adds a status per path and closing a connection unanswered; extend `StatusServer` rather than copy it if a third test needs that.

- `StubServer` starts and stops the stub at any moment of a test, also after the app has launched; `pause()` stops it and keeps its data. Host `127.0.0.1`. `startStub()` picks a
  free port per test (`StubServer.freePort()`); `KANEVAS_STUB_PORT` forces one (a bare `StubServer()` defaults to `3055`). A port
  already answering fails the start with a clear message, instead of testing a stub left by a cut run. The test process is a simulator process, so children are spawned with `posix_spawn` (`Process` does not exist on iOS).
- Pinned archive: `Scripts/fetch-kanevas-web.sh [version]` reads `KANEVAS_WEB_VERSION`, downloads `kanevas-web-<version>.tar.gz` and its `.sha256` from the Release of that tag, checks the sum, unpacks it outside the repository into `${KANEVAS_WEB_CACHE:-$TMPDIR/kanevas-ios-web}/<version>` (reused without network once checked) and prints that folder. Exit 1: `checksum mismatch`, or `no archive for <version>` (Release or asset absent); exit 3: network, `node`, `curl`, `tar` or the cache. `KANEVAS_WEB_BASE_URL` overrides the download base for the script's own tests, `sh Tests/Scripts/fetch-kanevas-web-tests.sh` (no bench, no network, not part of the `xcodebuild` suite: run it by hand after touching the script). A UI test failing with `fetch-kanevas-web.sh failed (exit 3)` is the bench's fault (node or network), not a red test of the app. The harness (`KanevasWeb`) runs it once per run, repeats its failure verbatim, reads the archive's `VERSION`, requires it to equal the pin (without the leading `v`) and logs it at the head of the suite.
- `StubServer` runs `node lancer-bouchon.mjs --port <free port> --data <temp folder>` of the archive, plus a `SESSION_SECRET` in the environment (fresh per stub), and waits for `/connexion-bouchon`.

- `expectInWebView(_:of:stub:expecting:)` waits for an element of the web view; on failure it attaches `stub.log`, the answer of
  `GET /connexion-bouchon`, the accessibility hierarchy and a screenshot, and names the cause (stub silent, page served
  differently, page served but element not found).
- `XCUIApplication.launch(pointingAt:)` passes `-KANEVAS_URL`; `XCUIApplication.signIn(account:)` taps
  « Se connecter en tant que <Name> » in the web view (the button posts `compte=<id>` to `/connexion-bouchon`);
  `attachScreenshot(_:of:)` joins a capture.
- ATS: the Debug configuration (the bench's) adds `NSAllowsLocalNetworking` only, through a post-build step of the app
  target, so the stub is served over HTTP; Release keeps the default; `NSAllowsArbitraryLoads` is never set.

## Stub facts (the stub of the pinned archive, started by `lancer-bouchon.mjs --port <port> --data <folder>` with `SESSION_SECRET` in the environment; origin: `AntorFr/kanevas` AD-15, AD-55)

- **Origin**: a plain `http://<host>:<port>`, the `--port` the harness chose. No Authelia. The stub refuses to start if any `OIDC_*` variable is set.
- **Sign-in**: without a session, a request is redirected to `GET /connexion-bouchon`, the test-account choice page
  (title « Choisir un compte de test », one button « Se connecter en tant que <Name> » per account).
  `POST /connexion-bouchon` (form body `compte=<identifier>`) sets the session cookie and redirects to `/`; an unknown
  identifier redirects back to the choice page. 
- **Test accounts** (identifier → name): `antor` → Antor, `lea` → Léa, `teo` → Teo, `mira` → Mira, `admin` → Admin
  (Authelia group `parents`).
- **Starting world** (seeded on an empty database): universe « Lame d'Ébène » (owner `antor`, member `lea`), with
  character sheets such as « Maître Aldric » and « Bran Corvalis » (sections « Apparence », a GM-only « Vérité — MJ seul »)
  and a graph map « Carte de la côte » holding the places « Port-Sel » and the sheet of « Maître Aldric ».
  Other universes: « Les Landes grises » (`mira`), « Les Cendres de Vaëlis » (`admin`, `antor` member), « Essai Kanka ».
- **Pages served** (single-page app, the page of the pinned archive; the harness builds nothing):
  map `/univers/:id/cartes/:cid` (list `/univers/:id/cartes`), sheet `/univers/:id/fiche/:fid`,
  sheet list by type `/univers/:id/fiches/:type`. The lore of a sheet is read through `GET /api/univers/:id/fiches/...`.
- **Session expiry**: the session is a signed cookie; the tests expire it by clearing the cookies of the WKWebView data store.
