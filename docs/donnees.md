# Kanevas iOS — data

The app owns **no business data** in site mode: universes, sheets and permissions live in Kanevas.

The table mode (AD-table-1) holds a session taken away to be played offline: package, media, journal (AD-table-8), and the game master's
token in the Keychain (AD-table-10). What was played is here only, until it is sent back.

| Item | Where | Notes |
|---|---|---|
| Kanevas session cookie | WKWebView persistent data store (`WKWebsiteDataStore.default()`) | survives launches; deleted by the system at uninstall |
| Authelia session cookie | same store | validity set by Authelia |
| Base URL | `KanevasBaseURL` in Info.plist (`project.yml`), `https://` + `KANEVAS_HOST` of `Config/Local.xcconfig` (ignored by git; without it the example `kanevas.example.org`); the launch argument `-KANEVAS_URL <url>` wins (tests, AD-5) | not a secret, but kept out of the public repository |
| Embedded site | `Web/` in the app bundle, from `App/Web/` (ignored by git), with its `VERSION` | the public build of Kanevas, no data; absent unless `Scripts/embed-web.sh` was run |
| Sessions taken away: packages, leases, parties, states, journal, prints of the states | `Application Support/Kanevas/table.sqlite` | the record of what was played until it is uploaded; a session leaves the device from the list of the sessions, once all of it is given back; backed up with the device; protected until the first unlock (the system's default); deleted with the app |
| Media of the packages | `Application Support/Kanevas/medias/<sha256>` | the server has them: left out of the backup |
| Web storage of the table's page | same store, origin `kanevas-local://localhost` | display preferences at most; may be emptied by the system, never the record of a game |
| Token of the table, with the number and the name of its universe | Keychain, service `kanevas.table.access`, one per site, `AfterFirstUnlockThisDeviceOnly` | a secret; neither synchronised nor restored on another device; removed from « Jeton de la table »; iOS may keep it when the app is deleted: revoke it on the site |
| Name of this device, as the leases carry it | `UserDefaults`, `table.appareil` | « iPad » and four characters drawn once |
| Last view shown to the players | memory only | given again to a screen plugged back; gone with the table mode or the app, the game master's page builds it again |
| Web storage of the players' page | none (`WKWebsiteDataStore.nonPersistent()`) | nothing of a session stays |
| Volumes of the table's sound | `UserDefaults`, `table.son.volume.<general, fond, musique, bruitage>`, 0 to 1, default 1 | settings of the device, never part of a session |
| Allowed hosts | Info.plist `KanevasAllowedHosts`, `KANEVAS_HOST` and `KANEVAS_AUTH_HOST` of the same file (Kanevas and its Authelia issuer); overridden by launch argument `-KANEVAS_ALLOWED_HOSTS` in tests | not a secret; the base URL host is always allowed |

The app stores one credential, the token of the table; no password. Rights: those of the signed-in Kanevas account in site mode, those of the token for
the synchronisation.
