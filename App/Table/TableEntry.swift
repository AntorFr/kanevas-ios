import SwiftUI
import WebKit
import KanevasCore

/// The way into the table mode, to play without a connection (AD-table-10): one button over the site. It shows to the game
/// master of a universe, on the home of that universe, and to whoever holds this iPad once a session is on it: on the home of the
/// site and of a universe, and over E-2. Anywhere else it would lie on the buttons of the page.
struct TableEntry: View {
    let site: URL
    let place: WebViewModel.Place
    /// The universe of the page, as its address names it.
    let universe: String?
    /// The page is still coming: the account may be changing with it.
    let isLoading: Bool
    /// The universe whose sessions the table offers; nil leaves it to the sessions of the device.
    let open: (Int64?) -> Void
    @State private var holdsSession = false
    @State private var master: Int64?

    private struct Page: Equatable { let place: WebViewModel.Place; let universe: String?; let isLoading: Bool }

    var body: some View {
        ZStack {
            Color.clear.frame(width: 0, height: 0)
            if (place == .universe && master != nil) || (place != .inside && holdsSession) {
                Button { open(place == .universe ? master : nil) } label: { Label("Table de jeu hors connexion", systemImage: "dice") }
                    .modifier(TableButtonStyle())
                    .accessibilityIdentifier("openTable")
            }
        }
        .onAppear { holdsSession = TableLaunch.holdsSession() }
        .task(id: Page(place: place, universe: universe, isLoading: isLoading)) {
            guard place == .universe, let universe else { return master = nil }
            guard !isLoading else { return }
            let door = SiteDoor(site: site, session: SiteDoor.newSession(), cookies: SiteDoor.webCookies)
            let standing = await Standing.ask(door, universe: universe)
            guard !Task.isCancelled else { return }
            if case .master(let id) = standing { master = id } else { master = nil }
        }
    }
}

extension SiteDoor {
    /// The jar of the web views of this app.
    @MainActor static func webCookies() async -> [HTTPCookie] { await WKWebsiteDataStore.default().httpCookieStore.allCookies() }
}

/// The look of the app's own buttons over a page.
struct TableButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body.weight(.medium))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .shadow(radius: 4, y: 2)
            .padding(16)
    }
}

/// Signing in again without leaving the table: the site, in a sheet, until the game master's account is back.
struct SignInSheet: View {
    let site: URL
    let isBack: () async -> Bool
    let done: () -> Void
    @StateObject private var model = WebViewModel()
    @StateObject private var connection = ConnectionModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                WebView(url: site, model: model, connection: connection)
                if connection.state == .unreachable { UnreachableView { connection.retry(baseURL: site) } }
            }
            .navigationTitle("Connexion à Kanevas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Plus tard") { dismiss() } } }
        }
        .task {
            while !Task.isCancelled {
                if await isBack() {
                    dismiss()
                    return done()
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }
}

extension SignIn {
    var title: String { isSignedOut ? "Votre connexion au site a expiré" : "Ce compte n’est pas MJ de cet univers" }

    var words: String {
        let kept = isUpload ? "Ce qui a été joué n’est pas encore parti, mais rien n’est perdu : tout reste sur cet iPad. " : ""
        let then = isUpload ? "l’envoi reprendra tout seul." : "la table reprendra où elle en était."
        return kept + (isSignedOut ? "Reconnectez-vous, " : "Connectez-vous avec le compte du MJ, ") + then
    }
}

/// The token earlier versions kept in the Keychain. Nothing reads it any more, and it opens the site: it leaves the device.
enum FormerToken {
    static func erase() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: "kanevas.table.access"] as [CFString: Any] as CFDictionary)
    }
}
