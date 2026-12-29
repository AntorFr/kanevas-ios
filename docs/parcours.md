# Kanevas iOS — audience, needs, journeys

> Product documentation, scoping target on `epic/kanevas-ios`. Identifiers: `B-n` needs, `P-n` journeys,
> `E-n` screens (`docs/ecrans.md`), `AD-n` decisions (`ARCHITECTURE.md`).

## For whom

**The children** of the household, on the family iPad, in the evening or during a tabletop session:
they look at the universe map and go back to read the lore of the characters they met. They are
readers, not editors. They sign in once; a prompt for a password on every launch would end the use.

The **parent** (Monsieur) installs the app by sideload (free Apple ID, 7-day signature) and re-signs it
when it expires. No one else operates the app. This gesture happens in Xcode, outside the product: it has no
journey or screen here and nothing in the app supports it (AD-7).

## Needs

- **B-1** — The app opens the Kanevas universe map on the iPad, full screen, without leaving the app.
- **B-2** — From the map, a child opens a character sheet and reads its lore (what Kanevas shows
  that account, permissions unchanged).
- **B-3** — A child signs in once through Authelia (OIDC → Kanevas session); a later launch
  lands back in Kanevas without signing in again while the Authelia/Kanevas session is valid.
- **B-4** — When the session has expired, the app shows the Authelia sign-in again, then returns where the child
  was going (the default landing page; in the stub, the universe list, from which the map opens).
- **B-5** — Navigation stays inside Kanevas: a link to another host opens outside the app
  (system browser), never inside the shell.
- **B-6** — With the network down or Kanevas unreachable, the app says so and offers a retry; it never shows a blank page.
- **B-7** — The app is built and its tests played by the chain (banc Xcode), with screenshots as evidence.

- **B-9** — Online, the usual way: the game master plays on the site, and the screen plugged into the iPad shows the players' screen, never the game master's (AD-table-12).
- **B-8** — By choice, the game master plays a session at the table without any network, on the same iPad, with Kanevas' own pages.
  The app does its part (AD-table-1 to 11); the pages come with the version of Kanevas it is built with. It belongs to the game master, not to the children.

## Journeys

- **P-1 — First launch.** The child opens the app (E-1 loading) → Kanevas redirects to Authelia
  (E-1, web content) → signs in → lands on the default page, the universe list in the stub; the map opens from there (E-1). Actor: the child; screen: E-1. B-1, B-3.
- **P-2 — Back to a character.** The child opens the app (session valid: no sign-in; the default page, the universe list in the stub) → opens the map → taps a
  character on the map → reads the sheet (E-1 web content). B-1, B-2, B-3.
- **P-3 — Session expired.** The app opens, Kanevas answers with sign-in → the child signs in again → default landing page (the universe list in the stub). B-4.
- **P-4 — Kanevas unreachable (no network, or Kanevas down).** Launch or navigation fails, or Kanevas answers HTTP 5xx on the page → E-2 ("Kanevas is unreachable", Retry) → Retry reloads the last address; if it fails again, E-2 returns. Actor: the child; screen: E-2. B-6.
- **P-5 — External link.** A child taps an external link in a sheet → the system browser opens. B-5.
- **P-7 — A session away from the network.** The day before, signed in on the site as always: the home of the universe → « Table de jeu hors connexion » → the session is taken away (E-3).
  At the table: the app opens on E-2, « Table de jeu hors connexion », the session plays, the players watch E-4. Back home: the session is given back, then removed from the iPad;
  if the connection to the site ended meanwhile, the app says so, the game master signs in (E-5) and the sending goes on. Actor: the game master. B-8.
- **P-8 — A session at home.** The game master opens the session on the site and plays it (E-1); a screen is plugged, the players watch E-4. Actor: the game master. B-9.
- **P-6 — Chain build and test.** The chain builds the app and plays unit and UI tests on the bench against Kanevas in
  stub mode; the run attaches one screenshot per journey P-1 to P-5 (E-1, E-2). Actor: the chain; no screen of its own. B-7. (So far: the account choice page, P-1 to P-3 (`SessionTests`), P-4 (E-2) and P-5 (`LinksTests`).)

## Out of scope

Any native function beyond the shell and the table mode of B-8 (offline mode of the **site**, notifications, editing content); App Store or
TestFlight distribution; any change to the Kanevas web product (a Kanevas change needed by the app is
a feature on `AntorFr/kanevas`); iPhone layout; native OIDC flow (see AD-2); any in-app support for installing or re-signing (sideload is a manual gesture of the parent, AD-7).
