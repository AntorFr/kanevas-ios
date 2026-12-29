import SwiftUI
import WebKit
import KanevasCore

/// Observable loading state of the web view.
final class WebViewModel: ObservableObject {
    @Published var progress: Double = 0
    @Published var isLoading = false
    /// Where the site is, as far as the way into the table is concerned.
    enum Place {
        /// Its home, or no page of the site at all: a sign-in page, nothing yet.
        case home
        /// The home of a universe.
        case universe
        /// Any other page: it has its own buttons.
        case inside
    }
    @Published var place = Place.home
    /// The last universe a page was in, as the site's addresses name it.
    var universe: String?
    /// The page is one of the sessions: a plugged screen is asked for.
    @Published var isInSessions = false
    /// The plugged screen, which shows the players the session this view plays (AD-table-12); nil for a view that plays none.
    private let players: PlayerScreen?
    private var isPlaying = false

    init(players: PlayerScreen? = nil) { self.players = players }

    /// Told of every address, before the page of that address is drawn: the game master's screen is not for the television.
    func play(_ url: URL?, site: URL) {
        guard let players else { return }
        let address = SessionAddress.players(of: url, site: site)
        players.follow(address)
        if isPlaying != (address != nil) {
            isPlaying = address != nil
            // A game master who reads or listens touches nothing for minutes.
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
    }

    func follow(_ url: URL?, site: URL) {
        let parts = url?.path.split(separator: "/").map(String.init) ?? []
        if parts.count > 1, parts[0] == "univers" { universe = parts[1] }
        let isAway = !SessionAddress.isSameSite(url, site) || parts.isEmpty
        let now: Place = isAway ? .home : parts.count == 2 && parts[0] == "univers" ? .universe : .inside
        if now != place { place = now }
        let sessions = SessionAddress.isInSessions(url, site: site)
        if sessions != isInSessions { isInSessions = sessions }
    }
}

/// Full-screen WKWebView on the default (persistent) data store (AD-1).
struct WebView: UIViewRepresentable {
    let url: URL
    @ObservedObject var model: WebViewModel
    let connection: ConnectionModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model, connection: connection) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator.navigation
        view.uiDelegate = context.coordinator.policy
        context.coordinator.observe(view, site: url)
        connection.loadURL = { [weak view] in view?.load(URLRequest(url: $0)) }
        let request = URLRequest(url: url)
        #if DEBUG
        if SessionReset.requested() {
            SessionReset.clear { view.load(request) }
            return view
        }
        #endif
        view.load(request)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { coordinator.stop() }

    final class Coordinator {
        let policy = NavigationPolicyHandler()
        let navigation: NavigationCoordinator
        private let model: WebViewModel
        private var observations: [NSKeyValueObservation] = []
        private var site: URL?

        init(model: WebViewModel, connection: ConnectionModel) {
            self.model = model
            navigation = NavigationCoordinator(handlers: [policy, FailureHandler(model: connection)])
        }

        func stop() {
            observations = []
            if let site { model.play(nil, site: site) }
        }

        func observe(_ view: WKWebView, site: URL) {
            self.site = site
            observations = [
                view.observe(\.estimatedProgress, options: [.initial, .new]) { [model] view, _ in
                    DispatchQueue.main.async { model.progress = view.estimatedProgress }
                },
                view.observe(\.isLoading, options: [.initial, .new]) { [model] view, _ in
                    DispatchQueue.main.async { model.isLoading = view.isLoading }
                },
                view.observe(\.url, options: [.initial, .new]) { [model] view, _ in
                    model.play(view.url, site: site)
                    DispatchQueue.main.async { model.follow(view.url, site: site) }
                },
            ]
        }
    }
}
