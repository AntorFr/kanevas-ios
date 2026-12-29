# Kanevas iOS — screens

> Built so far: E-1 loading and loaded (slice `kanevas-ios-socle`), external links (slice `kanevas-ios-liens`), E-2 and the
> failure handler (slice `kanevas-ios-hors-reseau`), session persistence and expiry on E-1 (slice `kanevas-ios-session`, no new screen).

| Id | Screen | Who | What they do |
|---|---|---|---|
| E-1 | Kanevas web view (full screen) | child | everything: sign in (Authelia page), map, sheets. All content is Kanevas'; the app draws nothing around it, but for the game master's button below. |
| E-2 | Kanevas unreachable | child | reads "Kanevas is unreachable", taps **Retry** |
| E-3 | Table mode (full screen) | game master | plays a session without a network, by choice, on the embedded pages of Kanevas. Entered from E-1 or E-2 by « Table de jeu hors connexion ». |
| E-5 | Sign-in (sheet over E-3) | game master | signs in again on the site when its session ended, without leaving the table. |
| E-4 | Players' screen (the screen plugged into the iPad, full screen) | the players, who only watch | see what the game master shows. Takes no touch. While a session is played, on the site (E-1) or in E-3. |

| Actor | E-1 | E-2 |
|---|---|---|
| child | view, navigate, sign in (what Kanevas permits the account is Kanevas' own; the app hides nothing) | retry |
| parent | hidden (no screen; sideload is a manual gesture, AD-7) | hidden |
| the chain (P-6) | no screen of its own; plays the journeys and captures E-1 and E-2 | same |

## States

- **E-1**: loading (native progress bar at top, system colours), loaded, navigation failure or HTTP 5xx on the main frame → E-2.
  Orientation: landscape and portrait. Light and dark follow the system and Kanevas' own theme; the
  app imposes none.
- **E-1, links**: a link to an allowed host (Kanevas, its Authelia) stays in the view, and `target=_blank` / `window.open`
  to an allowed host loads in the same view; any other host, and `mailto:`/`tel:`, opens in the system browser and the view stays on its page.
- **E-1, the game master's button** (native, at the bottom, centred; AD-table-10): « Table de jeu hors connexion » (`openTable`), on the home of a universe for
  its game master, when the tool « Séance » is on; and, once a session is on this iPad, on the home of the site, on that of a universe, on a page that is not the site's (sign-in), and
  over E-2: that is where a table without a network starts. On the other pages it would lie on their own buttons. A child sees none while the iPad holds no session.
- **E-1, playing** (the game screen of a session): the iPad does not go to sleep, and a plugged screen shows E-4.
- **E-5**: over E-3, an alert says « Votre connexion au site a expiré » (or « Ce compte n’est pas MJ de cet univers »), that what was played stays on this iPad, and offers
  « Se connecter » or « Plus tard ». « Se connecter » opens the site in a sheet, which closes by itself once the game master is back; what was refused is then sent.
  The refusal of the list alone is said once. « Plus tard » changes nothing: the session plays on.
- **E-2**: one message, one **Retry** button, on the system background. No mockup: it is a plain native
  view with system components; the visual direction is Kanevas' own charter (the app adds no chrome, hence no
  separate charter or design-system component).

- **E-1, other states**: empty, denied (Kanevas' own 4xx pages) and extreme content are rendered by Kanevas inside E-1; the app draws nothing for them, an HTTP 4xx is not a failure and never shows E-2.

- **E-3**: the embedded page, below the status bar, on black. On the list of the sessions (`/table`) the app adds « Retour au site » (`leaveTable`), bottom left; nothing over a
  session. The iPad does not go to sleep in this mode. App built without the pages: one
  message, « Cette version de l’app ne contient pas les pages de la table. » (`tableSiteMissing`). Page ended by iPadOS: loaded again
  at the same address. A web link opens in the system browser. The site must be a
  version that has the page `/table`.
- **E-4, from E-3**: black while its page loads (under a second in the simulator), then the last view; before any view, the waiting picture of the
  site. Unplugged then plugged again, or page ended by iPadOS: the last view comes back by itself. The iPad left for another app: iPadOS takes the screen away after a few seconds, and gives it back at the return.
- **E-4, from the site** (AD-table-12): the players' screen of the site for the session being played. Black while it loads, on an error, signed out, then tried again every five seconds.
  A connection lost once drawn: the page of the site keeps its view and says « Reconnexion… ».
- **Neither playing on the site nor in E-3**: the plugged screen mirrors the iPad, preparation of the game master included.
- **E-4, both**:
  An animated display plays in its own frame (AD-table-11). A picture this iPad lacks leaves its place empty, never the « ? » of the browser.

## E-2 detail (kanevas-ios-hors-reseau)

- Shown over E-1 on a navigation failure or an HTTP 5xx on the main frame (AD-4, AD-reseau-1); never a blank page.
- Content: message "Kanevas is unreachable" (system `.title2`), button "Retry" (system `.borderedProminent`), centred vertically and horizontally, on `Color(.systemBackground)`; identical in
  landscape and portrait, light and dark. Accessibility identifiers: `unreachableMessage`, `retryButton`.
- Retry hides E-2 and reloads the address that failed (the last one the app tried to load; at a first launch that failed, Kanevas' base address); if it fails again E-2 returns. No loading indicator of its own: E-1's progress bar shows the reload.
- Under E-2: the web view stays in place beneath, fully covered by the opaque background; a page already read is not shown while E-2 is up.
- Retry in flight: E-2 disappears at the tap and E-1 shows its progress bar; E-2 returning is the only sign that the retry failed.
- States: loading (E-1's bar, above), unreachable (E-2 itself; one text for a cut network, a refused connection and an HTTP 5xx, on purpose: the child needs no distinction), empty and denied (no object: E-2 holds no data and no permission), extreme content (one short fixed message in system text styles: it wraps and follows the system text size, no truncation, any size and orientation).
- Criteria: given the child has read a page and the network then drops, when the child follows a link, then E-2 covers the page and the page is not visible; when the child taps Retry once the network is back, then the address that failed loads; given nothing listens at Kanevas' address, when the child launches the app, then E-2 shows the message and Retry; given E-2 and Kanevas now answering, when the child taps Retry, then E-1 loads the page; given Kanevas answers HTTP 503, when the child opens a page, then E-2 shows; given a 404, then E-1 shows Kanevas' own page; given E-2 and Kanevas still down, when the child taps Retry, then E-2 returns after the attempt; given the largest system text size, in landscape, when the child sees E-2, then the message wraps and Retry stays visible and tappable.
- Design system: none to judge (native system components, no token, no component added; cadrage decision).
