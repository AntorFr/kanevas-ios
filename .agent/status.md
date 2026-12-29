# Status — kanevas-ios

> MàJ : 2026-12-29

## État

Socle livré (feature `kanevas-ios-socle`) : projet XcodeGen, paquet `KanevasCore` (URL de base, `-KANEVAS_URL` prioritaire),
coque SwiftUI avec WKWebView plein écran et barre de progression (E-1 chargé), `NavigationCoordinator` unique composant
`NavigationPolicyHandler` et `FailureHandler` (vides à l'origine, remplis par les features suivantes), harnais des tests UI (`Tests/UITests/Harness/`) qui lance le bouchon
Kanevas sous node, test UI de la page de choix de compte avec capture jointe, `docs/tests.md` (faits du bouchon).

Liens externes livrés (feature `kanevas-ios-liens`) : `NavigationPolicy.decide` (fonction pure, hôtes exacts), `NavigationPolicyHandler`
(décision de navigation + `createWebViewWith`), hôtes autorisés en configuration (`KanevasAllowedHosts`, `-KANEVAS_ALLOWED_HOSTS`),
ouverture système injectable (`URLOpening`, double Debug `-KANEVAS_FAKE_OPENER`), tests unitaires et `LinksTests` (page locale servie par le test).

Harnais durci (feature `rouge-kanevas-ios-1`) : port libre par test, refus d'un port déjà servi, secret de session neuf par
bouchon, diagnostic joint à l'échec (`expectInWebView`).

Hors réseau livré (feature `kanevas-ios-hors-reseau`, P-4, B-6) : `FailureMapping` (KanevasCore) range les erreurs `NSURLErrorDomain`
(hors annulation) et les HTTP 500–599 en `.unreachable` ; `FailureHandler` le dit à `ConnectionModel` ; `RootView` affiche E-2
(`UnreachableView`, « Kanevas is unreachable », « Retry ») ; Retry recharge l'adresse en échec par `load(URLRequest)`.
Tests : `FailureMappingTests` (unitaire), `OfflineTests` (UI, port qui s'éveille, capture P-4), `UnreachableStatesTests` (UI, `StatusServer` local : 5xx, 404, Retry en échec, coupure après lecture, grand texte), `UnreachableBoundariesTests` (UI, `RouteServer` privé : bornes 500/599 et 4xx, coupure sans réponse, Retry sur l'adresse en échec, sous-ressource 500). Piège : `RouteServer` duplique `StatusServer`, à fusionner si un troisième test en a besoin.

Session livrée (feature `kanevas-ios-session`, P-1 à P-3, B-1 à B-4) : `SessionReset` (App, Debug seul) vide le magasin de la WKWebView quand `-KANEVAS_CLEAR_SESSION` est passé, avant le premier chargement (AD-session-1) ; la persistance reste celle de la web view (AD-session-2). `SessionTests` (UI) : première connexion jusqu'à la carte, relance après arrêt du processus sans reconnexion puis fiche de « Maître Aldric » (« Ouvrir la fiche »), session vidée puis reconnexion. Le bouchon sert « Mes univers » à la racine : la carte s'atteint par les liens de la page. 
Page épinglée (feature `kanevas-ios-web-epingle`) : les tests UI servent une version épinglée de la page construite de Kanevas. `KANEVAS_WEB_VERSION` (une ligne, le tag de la Release, aujourd'hui `v0.78.0`) est le seul geste pour changer la page ; `Scripts/fetch-kanevas-web.sh` télécharge l'archive et sa somme, vérifie, décompresse dans un cache hors du dépôt et affiche le chemin (code 1 : `checksum mismatch` ou `no archive for <version>` ; code 3 : banc/réseau). `KanevasWeb` (harnais) le lance, compare le `VERSION` de l'archive à l'épingle et le trace en tête de la suite ; `StubServer` lance `node lancer-bouchon.mjs`. Plus de cargo, wasm-pack, `Scripts/build-kanevas-web.sh`, `.kanevas-web/`, `fetch-kanevas.sh`, `KANEVAS_SRC` ni `installation:` : la correction `rouge-kanevas-ios-2` est sans objet.

Coquille du mode table (branche `table/I1`, en local) : pages construites de Kanevas embarquées (`Scripts/embed-web.sh` → `App/Web/`, ignoré)
et servies par `kanevas-local://localhost/` (`LocalRouter` pur, `AppSchemeHandler`), porte du pont (`BridgeGate`, enveloppe générique `BridgeMessage`),
lecture de l'en-tête d'un paquet (`PackageManifest`, pas encore branchée). Entrée Debug seulement (`-KANEVAS_TABLE`). AD-table-1 à 6.

Son natif du mode table (branche `table/I2`, en local) : les messages `son` du pont joués hors de la vue web (`SoundOrder` et `SoundBoard` purs,
`AudioEngine`, `TableSound` qui les relie à la page), évènements `son_fini` et `son_etat`, mode d'arrière-plan `audio`. AD-table-7. `-KANEVAS_TABLE_MEDIA <dossier>`
(Debug) donne des sons sans paquet. Exemples du pont : copie datée des 55 fichiers du site (commit `4eef08e0`).
**À l'oreille, sur l'iPad : pas fait** (verrouillage, appel, télé branchée et débranchée, AirPlay).

Pont et base locale (branche `table/I3`, en local) : `TableStore` (SQLite du système : paquets, bail, parties, états, journal, repères ; médias en
fichiers), `TableOrder` (messages de la base lus strictement), `TableBridge` (réponses dans l'ordre, hors du fil principal, `etat`, évènement
`reprise`). Messages servis : `seances`, `lire_paquet`, `supprimer_paquet`, `creer_partie`, `lire_partie`, `lire_journal`, `ecrire`, `verifier`. AD-table-8.
Rien ne remplit encore la base hors de Debug (`-KANEVAS_TABLE_SEED`) : `file(package:)`, `file(lease:)`, `keep(mediumAt:)`, `waiting`, `marks`
et `follow` attendent la descente et la remontée. `etat` dit : pas de jeton, pas de serveur ; chaque tranche y met le sien.

Second écran (branche `table/I4`, en local) : `PlayersView` (pur : le message `joueurs`, les jetons de la dernière vue), `PlayerScreen` (la scène de
l'écran branché, la dernière vue gardée, évènement `ecran`), `PlayersPage` (vue web sans pont, porte `joueurs`). AD-table-9. Essayé au simulateur avec
l'écran des joueurs du site ; `-KANEVAS_TABLE_FAKE_SCREEN` (Debug) remplace l'écran dans les tests. **Sur l'iPad : pas fait** (télé par câble,
AirPlay, recopie de l'écran en mode site, son pendant le branchement).

Synchronisation et entrée (branche `table/I5`, en local) : `SyncClient` (descendre, emporter, remonter), `SiteDoor`, `Token` (trousseau),
`TableEntry` (bouton « Table de jeu », saisie du jeton), `DisplayArchive` (affichages animés lus dans l'archive du paquet). AD-table-10 et 11. Une
séance jouée se retire de l'iPad (`supprimer_paquet`) une fois tout remonté et le bail fini.

Affichages animés et tenue (branche `table/I6`, en local) : manifeste d'un affichage refusé à l'écran des joueurs, image absente jamais dessinée en
« ? » sur la télé (`PlayersPage.hidesMissingPictures`), veille empêchée en mode table et prouvée par un test (`-KANEVAS_SHOW_SLEEP`, Debug).

En ligne par défaut, hors connexion par choix (branche `propre/table`, en local, 2026-12-29) : plus de jeton ni de saisie (`Token` retiré, l'ancien jeton effacé du
trousseau au lancement). La synchronisation passe par la porte du site avec les cookies de la vue web (`SiteDoor`, `SiteCookies`, `Standing`) ; connexion expirée
dite et reprise depuis la table (`SignIn`, `SignInSheet`). Bouton « Table de jeu hors connexion » pour un MJ, ou dès qu'une séance est sur l'iPad. Sur le site, l'écran de
jeu d'une séance met l'écran des joueurs sur la télé (`SessionAddress`, `SitePlayersPage`), noir dans tous les autres cas. AD-table-10 et 12.

## Reste

- **Attend Kanevas** : `GET /api/univers/:id/fichiers/:ref/contenu` (octets d'un fichier par sa clé, porte du site). Sans elle, une séance s'emporte sans ses images ni ses
  affichages animés (`media_absent`). Ne pas installer cette app pour jouer hors connexion avant.
- Mode table, **sur le vrai iPad** : le son, la télé (câble, AirPlay, en mode site aussi, et la recopie en quittant l'écran de jeu), l'écran qui reste allumé, une vraie séance descendue et remontée.
- Quand `table/A1b` sera fusionnée côté site : reprendre la copie des exemples du pont (`reponses/lire-paquet.json` y gagne `portraits`).

- Essai d'écran intermittent `TableEntryTests` (branche `propre/table`) : juste après un chargement, la vue web pouvait donner la place de ses éléments sans la marge haute (32 points trop haut), le toucher tombait à côté du lien. L'essai attend le titre de la page à sa place avant de toucher.
- Preuve de la suite entière : jouée par `attester` avant la recette ; `testAppShowsAccountChoicePage` (StubSignInPageUITests) rejoué 3 fois de suite, vert, sur le banc (feature `rouge-kanevas-ios-1`).

## Pièges

- `==` de Swift tient deux écritures d'un accent pour égales : un texte rangé se compare en SQL, ou par ses octets.
- La page des joueurs dessine ce qu'on lui répond : une image en échec y met un « ? », le texte d'un 404 s'écrit dans un cadre.
- Un objet qui passe le pont perd l'ordre de ses clés (dictionnaire) : un ordre qui compte doit être une liste. Vers la page, l'app trie les clés pour qu'il ne bouge pas.
- `didFinish` tombe avant que le site ait chargé l'écran des joueurs : attendre `window.__kanevas`, sinon la vue est perdue (cette page n'a pas de pont pour la redemander).
- `simctl` ne répond pas depuis un test UI (il tourne dans le simulateur) : pas de vrai écran branché dans la suite. Le simulateur ne recopie jamais l'écran d'une app.
- `AVAudioPlayerNode.volume` s'arrête à 1 : un gain positif passe par l'égaliseur. Un son à un canal perd 3 dB dans un mélangeur : `Voice.applyLevel` les rend.
- Le simulateur ne suspend pas une app en arrière-plan : il ne prouve pas `UIBackgroundModes` (essayé sans : le son continue pareil).
- Rendu hors ligne d'`AVAudioEngine` plus rapide que la lecture du disque : silences dans la mesure ; les tests rendent moins vite.
- Un `AVAudioEngine` ne se détruit pas dans sa propre notification (interblocage) : un tour de file principale plus tard.
- XcodeGen `optional: true` sur un dossier absent génère quand même la référence, et Xcode refuse alors de construire : `App/Web` est copié par une étape de construction.
- Une tâche `WKURLSchemeTask` arrêtée ne doit plus rien recevoir (l'app se ferme) ; son identifiant d'objet peut resservir à la suivante.
- `-KANEVAS_CLEAR_SESSION` n'existe qu'en Debug ; le premier lancement d'un test le passe, les cookies du simulateur survivant d'un test à l'autre.
- Dans le bouchon, des liens de la page se disent non touchables : les tests touchent leur centre.
- Le banc n'a besoin que de node (>= 20) et du réseau ; le premier bouchon d'une exécution lance `npm ci --omit=dev` dans l'archive (délai de démarrage plus long).
- Le double d'ouverture (`FakeOpenerOverlay`) n'existe qu'en Debug ; Release ouvre via `UIApplication.shared.open`.
- L'hôte est comparé exactement (pas de suffixe) et sans port ; un schéma sans hôte (`mailto:`, `tel:`) part au système.
- Un cookie de session reste dans la web view du simulateur d'un test à l'autre (les cookies ignorent le port) : d'où le secret neuf par bouchon.
- Pas de `xcodegen generate` dans les commandes de test : le shim `xcodebuild` du banc génère le projet, xcodegen est absent du pod.
- Les tests UI tournent dans le simulateur : pas de `Process`, `posix_spawn` à la place.
- ATS : `NSAllowsLocalNetworking` seulement en Debug (post-build de la cible app) ; Release reste par défaut.
- L'archive de Kanevas est décompressée hors du dépôt (`$KANEVAS_WEB_CACHE`, sinon `$TMPDIR/kanevas-ios-web/<version>`), jamais committée.
- `WKWebView.reload()` ne fait rien après un échec provisoire : Retry passe par `load(URLRequest)`. Annulation et `WebKitErrorDomain` 102 (lien externe, téléchargement) ne sont pas des échecs.
- Recette du socle : `xcodebuild test -scheme Kanevas -destination 'platform=iOS Simulator,name=iPad'` sur le banc.
