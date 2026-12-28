import SwiftUI
import WebKit

/// Observable loading state of the web view.
final class WebViewModel: ObservableObject {
    @Published var progress: Double = 0
    @Published var isLoading = false
    /// Where the site is, as far as the way into the table is concerned.
    enum Place {
        /// Its home, that of a universe, or no page of the site at all: a sign-in page, nothing yet.
        case home
        /// « Mes jetons d'API »: where the table's token is made.
        case tokens
        /// Any other page: it has its own buttons.
        case inside
    }
    @Published var place = Place.home
    /// The last universe a page was in, as the site's addresses name it.
    var universe: String?

    func follow(_ url: URL?, site: URL) {
        let parts = url?.path.split(separator: "/").map(String.init) ?? []
        if parts.count > 1, parts[0] == "univers" { universe = parts[1] }
        let isHome = url?.host != site.host || parts.isEmpty || (parts.count == 2 && parts[0] == "univers")
        let now = parts == ["compte", "jetons"] ? Place.tokens : isHome ? .home : .inside
        if now != place { place = now }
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

    final class Coordinator {
        let policy = NavigationPolicyHandler()
        let navigation: NavigationCoordinator
        private let model: WebViewModel
        private var observations: [NSKeyValueObservation] = []

        init(model: WebViewModel, connection: ConnectionModel) {
            self.model = model
            navigation = NavigationCoordinator(handlers: [policy, FailureHandler(model: connection)])
        }

        func observe(_ view: WKWebView, site: URL) {
            observations = [
                view.observe(\.estimatedProgress, options: [.initial, .new]) { [model] view, _ in
                    DispatchQueue.main.async { model.progress = view.estimatedProgress }
                },
                view.observe(\.isLoading, options: [.initial, .new]) { [model] view, _ in
                    DispatchQueue.main.async { model.isLoading = view.isLoading }
                },
                view.observe(\.url, options: [.initial, .new]) { [model] view, _ in
                    DispatchQueue.main.async { model.follow(view.url, site: site) }
                },
            ]
        }
    }
}
