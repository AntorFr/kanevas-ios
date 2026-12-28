# Kanevas iOS — data

The app owns **no business data**: universes, sheets and permissions live in Kanevas.

| Item | Where | Notes |
|---|---|---|
| Kanevas session cookie | WKWebView persistent data store (`WKWebsiteDataStore.default()`) | survives launches; deleted by the system at uninstall |
| Authelia session cookie | same store | validity set by Authelia |
| Base URL | `KanevasBaseURL` in Info.plist (`project.yml`), `https://` + `KANEVAS_HOST` of `Config/Local.xcconfig` (ignored by git; without it the example `kanevas.example.org`); the launch argument `-KANEVAS_URL <url>` wins (tests, AD-5) | not a secret, but kept out of the public repository |
| Allowed hosts | Info.plist `KanevasAllowedHosts`, `KANEVAS_HOST` and `KANEVAS_AUTH_HOST` of the same file (Kanevas and its Authelia issuer); overridden by launch argument `-KANEVAS_ALLOWED_HOSTS` in tests | not a secret; the base URL host is always allowed |

No credential is stored by the app code (no Keychain, no password). Rights: those of the signed-in Kanevas account.
