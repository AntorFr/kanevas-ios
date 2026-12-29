import SwiftUI
import WebKit
import KanevasCore

/// The players' screen: the one plugged into the iPad. In the table mode it shows the last view the game master's page built
/// for it (AD-table-9); on the site, the players' screen of the session being played (AD-table-12). Shared, because the system
/// creates the scene of that screen by itself, apart from both. Main thread only.
final class PlayerScreen {
    static let shared = PlayerScreen()

    private enum Source {
        /// The table mode: where the players' page finds its files and its media.
        case table(site: URL, media: (String) -> LocalFile?)
        /// The site: the address of the players' screen.
        case site(URL)
    }

    /// Nil when nobody plays: the screen mirrors the iPad.
    private var source: Source?
    private var onEvent: ((BridgeMessage) -> Void)?
    /// The view outlives the screen: a screen plugged back shows it again without a gesture.
    private var last: PlayersView?
    private var scene: UIWindowScene?
    private var frame: CGRect?
    private var window: UIWindow?

    /// What the bridge says of the second screen: the reply to `etat`, the body of the event `ecran`.
    private(set) var state = PlayerScreen.state(of: nil)

    // MARK: The table

    /// The table mode begins: a plugged screen becomes the players'. `onEvent` tells the page when one comes or goes.
    /// False when a table has it already: that one keeps it.
    func open(site: URL, media: @escaping (String) -> LocalFile?, onEvent: @escaping (BridgeMessage) -> Void) -> Bool {
        if case .table = source { return false }
        source = .table(site: site, media: media)
        self.onEvent = onEvent
        show()
        return true
    }

    /// The table that opened it ends: nothing of the session stays on the screen, which mirrors the iPad again.
    func close() {
        source = nil
        onEvent = nil
        last = nil
        window = nil
    }

    /// The page of the site now plays this session, or none. A table that is open keeps the screen.
    func follow(_ address: URL?) {
        switch source {
        case .table: return
        case .site(let shown) where shown == address: return
        case .site where address == nil: close()
        default:
            guard let address else { return }
            source = .site(address)
            show()
        }
    }

    /// Takes the messages `joueurs` and leaves the others to `next`.
    func receiver(orElse next: @escaping BridgeGate.Receiver) -> BridgeGate.Receiver {
        { [self] message, reply in
            guard message.type == PlayersView.messageType else { return next(message, reply) }
            do {
                let view = try PlayersView(message)
                last = view
                page?.show(view.event)
                reply(.success(.object(["branche": .bool(scene != nil)])))
            } catch {
                reply(.failure(error as? BridgeRefusal ?? .malformed))
            }
        }
    }

    // MARK: The screen

    /// - Parameter frame: a part of the screen, for the double of the tests only.
    fileprivate func connect(_ scene: UIWindowScene, frame: CGRect? = nil) {
        self.scene = scene
        self.frame = frame
        show()
        sayState()
    }

    fileprivate func disconnect(_ scene: UIScene) {
        guard scene === self.scene else { return }
        self.scene = nil
        window = nil
        sayState()
    }

    /// The television changed its picture size, or its place.
    fileprivate func resized(_ scene: UIScene) { if scene === self.scene { sayState() } }

    private var page: PlayersPage? { window?.rootViewController as? PlayersPage }

    /// Without a window of the app the system keeps mirroring the iPad, which is what the site mode wants.
    private func show() {
        guard let source, let scene else { return }
        let page: UIViewController
        switch source {
        case .table(let site, let media): page = tablePage(site: site, media: media)
        case .site(let address): page = SitePlayersPage(address: address)
        }
        let window = UIWindow(windowScene: scene)
        window.backgroundColor = .black
        if let frame { window.frame = frame }
        window.rootViewController = page
        window.isHidden = false
        self.window = window
    }

    private func tablePage(site: URL, media: @escaping (String) -> LocalFile?) -> PlayersPage {
        // A token, then its print, then its bytes: a medium the last view does not name is not there for this page.
        let router = LocalRouter(site: site, door: .players, media: { [weak self] token in
            self?.last?.print(ofToken: token).flatMap(media)
        }, display: { [weak self] key in
            self?.last?.print(ofDisplay: key).flatMap(media)
        })
        let page = PlayersPage(router: router)
        if let last { page.show(last.event) }
        return page
    }

    private func sayState() {
        let state = Self.state(of: scene)
        guard state != self.state else { return }
        self.state = state
        onEvent?(BridgeMessage(type: "ecran", fields: state))
    }

    private static func state(of scene: UIWindowScene?) -> [String: JSONValue] {
        let size = scene?.screen.bounds.size
        return ["branche": .bool(scene != nil), "largeur": size.map { .integer(Int64($0.width)) } ?? .null,
                "hauteur": size.map { .integer(Int64($0.height)) } ?? .null]
    }
}

/// The scene of the plugged screen. The system creates it.
final class PlayerSceneDelegate: UIResponder, UIWindowSceneDelegate {
    static var configuration: UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Joueurs", sessionRole: .windowExternalDisplayNonInteractive)
        configuration.delegateClass = PlayerSceneDelegate.self
        return configuration
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let scene = scene as? UIWindowScene { PlayerScreen.shared.connect(scene) }
    }

    func sceneDidDisconnect(_ scene: UIScene) { PlayerScreen.shared.disconnect(scene) }

    func windowScene(_ windowScene: UIWindowScene, didUpdate previousCoordinateSpace: UICoordinateSpace,
                     interfaceOrientation previousInterfaceOrientation: UIInterfaceOrientation,
                     traitCollection previousTraitCollection: UITraitCollection) {
        PlayerScreen.shared.resized(windowScene)
    }
}

/// From iPadOS 27 a plugged screen is offered only to an app that asks for it, through a controller on the screen of the
/// iPad. In the table's view, and on the site while its page is one of the sessions.
struct ExternalScreenRequest: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        private var registration: AnyObject?

        override func viewDidLoad() {
            super.viewDidLoad()
            guard #available(iOS 27.0, *) else { return }
            registration = registerSceneAccessory(
                .externalNonInteractive(sceneConfiguration: PlayerSceneDelegate.configuration))
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

/// The page of the players, on the plugged screen. It has no bridge, no network, no storage and takes no touch: it is
/// handed views, and reads the media they name.
final class PlayersPage: UIViewController, WKNavigationDelegate {
    /// The site's players' screen. The universe and the session of this address are read by nobody here: the view says all.
    private static let address = LocalAddress.url(path: "/univers/1/outils/table/seance/table/affichage")

    /// Ends once the page listens and has painted, or soon after when it is not on a screen and paints nothing.
    private static let waiting = """
    while (!window.__kanevas) await new Promise((next) => setTimeout(next, 50));
    await new Promise((next) => { setTimeout(next, 300); requestAnimationFrame(() => requestAnimationFrame(next)); });
    """

    /// A picture that does not come is not drawn: WebKit would put its « ? » on the television. In the frames of the displays
    /// too, and in a world of its own: the page sees nothing of it but the style.
    static let hidesMissingPictures = WKUserScript(source: """
    for (const [event, seen] of [['error', 'hidden'], ['load', '']]) {
      document.addEventListener(event, ({ target }) => {
        if (target instanceof HTMLImageElement || target instanceof SVGImageElement) target.style.visibility = seen;
      }, true);
    }
    """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    private let web: WKWebView
    private let events = PageEvents()
    /// Black over the page while it loads: the site is white until this screen is drawn, a flash in a dark room.
    private let cover = UIView()
    /// The page has laid its receiver, and drawn itself, since it was last loaded.
    private var listens = false { didSet { cover.isHidden = listens } }
    private var last: BridgeMessage?

    init(router: LocalRouter) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(AppSchemeHandler(router: router), forURLScheme: LocalAddress.scheme)
        // An animated display may move by itself, never make a sound: the sound of the table is the app's.
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        configuration.userContentController.addUserScript(Self.hidesMissingPictures)
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        events.view = web
        web.navigationDelegate = self
        NetworkBlock.install(in: configuration.userContentController) { [weak self] in self?.load() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = false
        #if DEBUG
        if #available(iOS 16.4, *) { web.isInspectable = true }
        #endif
        cover.backgroundColor = .black
        cover.frame = web.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.addSubview(cover)
        view = web
    }

    /// Replaces what is shown. Kept until the page listens: a page being loaded gets the last view, not each one missed.
    func show(_ event: BridgeMessage) {
        last = event
        if listens { events.send(event) }
    }

    private func load() {
        listens = false
        if let address = Self.address { web.load(URLRequest(url: address)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // « Loaded » comes before the site has fetched this screen, and an event nobody hears is lost: this page cannot ask.
        web.callAsyncJavaScript(Self.waiting, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self, case .success = result else { return }
            self.listens = true
            if let last = self.last { self.events.send(last) }
        }
    }

    /// Links lead nowhere from here, the browser of the iPad included.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let decision = LocalAddress.decide(url: action.request.url, isMainFrame: action.targetFrame?.isMainFrame ?? false,
                                           isNewWindow: action.targetFrame == nil)
        decisionHandler(decision == .allow ? .allow : .cancel)
    }

    /// iPadOS may end the page's process and leave a blank screen.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
}

#if DEBUG
/// `-KANEVAS_TABLE_FAKE_SCREEN`: a button that plugs and unplugs the lower half of the iPad, in place of a television. A UI
/// test cannot reach the simulator's external display. Absent from Release.
struct FakeScreenButton: View {
    static let requested = ProcessInfo.processInfo.arguments.contains("-KANEVAS_TABLE_FAKE_SCREEN")
    @State private var plugged = false

    var body: some View {
        Button(plugged ? "Unplug" : "Plug") {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            plugged.toggle()
            guard plugged else { return PlayerScreen.shared.disconnect(scene) }
            let half = scene.screen.bounds.divided(atDistance: scene.screen.bounds.midY, from: .minYEdge).remainder
            PlayerScreen.shared.connect(scene, frame: half)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("fakeScreen")
    }
}
#endif
