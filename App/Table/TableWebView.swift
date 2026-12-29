import SwiftUI
import WebKit
import KanevasCore

/// The table mode (AD-table-1): the embedded pages of Kanevas, full screen, served without a network.
struct TableView: View {
    /// What takes the messages the table mode does not.
    var onMessage: BridgeGate.Receiver = BridgeGate.takesNothing
    /// Goes back to the site; nil when the app was opened on the table.
    var onLeave: (() -> Void)?
    @StateObject private var mode: TableMode
    @State private var signsIn = false
    /// The list of the sessions is shown: the one screen of the table the app draws a button on.
    @State private var isHome = false

    /// - Parameter universe: the one the table was opened from, if any.
    init(universe: Int64? = nil, onLeave: (() -> Void)? = nil) {
        self.onLeave = onLeave
        _mode = StateObject(wrappedValue: TableMode(universe: universe))
    }

    var body: some View {
        if let site = EmbeddedSite.folder() {
            TableWebView(site: site, startPath: TableLaunch.startPath, media: mode.base.medium,
                         onMessage: mode.receiver(orElse: onMessage),
                         events: mode.sound.events, onPageBack: mode.sayResumed,
                         onPath: { isHome = $0 == TableLaunch.homePath })
                .ignoresSafeArea()
                .background(Color.black.ignoresSafeArea())
                .background(ExternalScreenRequest())
                .overlay(alignment: .bottomLeading) {
                    if let onLeave, isHome {
                        Button(action: onLeave) { Label("Retour au site", systemImage: "chevron.backward") }
                            .modifier(TableButtonStyle())
                            .accessibilityIdentifier("leaveTable")
                    }
                }
                .alert(mode.signIn?.title ?? "", isPresented: Binding(get: { mode.signIn != nil && !signsIn }, set: { _ in }),
                       presenting: mode.signIn) { _ in
                    Button("Se connecter") { signsIn = true }
                    Button("Plus tard", role: .cancel) { mode.signIn = nil }
                } message: { Text($0.words) }
                .sheet(isPresented: $signsIn, onDismiss: { mode.signIn = nil }) {
                    if let address = mode.address, let signIn = mode.signIn {
                        SignInSheet(site: address, isBack: { await mode.isBack(for: signIn) }, done: mode.signedIn)
                    }
                }
                #if DEBUG
                .overlay(alignment: .topTrailing) { if FakeScreenButton.requested { FakeScreenButton() } }
                #endif
        } else {
            VStack(spacing: 24) {
                Text("Cette version de l’app ne contient pas les pages de la table.")
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("tableSiteMissing")
                if let onLeave { Button("Retour au site", action: onLeave).accessibilityIdentifier("leaveTable") }
            }
            .padding()
        }
    }
}

/// The built site copied into the app by `Scripts/embed-web.sh`; absent when the app was built without it.
enum EmbeddedSite {
    static func folder() -> URL? {
        guard let folder = TableLaunch.siteOverride ?? Bundle.main.resourceURL?.appendingPathComponent("Web"),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) else { return nil }
        return folder
    }
}

/// Where the table mode starts, and its launch arguments, Debug only.
enum TableLaunch {
    /// The site's list of the sessions of the device (`CHEMIN_ACCUEIL_APP`).
    static let homePath = "/table"

    #if DEBUG
    /// `-KANEVAS_TABLE` opens the app in table mode.
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-KANEVAS_TABLE") }
    /// `-KANEVAS_TABLE_PATH <path>` chooses the first address.
    static var startPath: String { value(of: "-KANEVAS_TABLE_PATH") ?? homePath }
    /// `-KANEVAS_TABLE_SITE <folder>` serves another folder than the embedded one (UI tests, simulator).
    static var siteOverride: URL? { value(of: "-KANEVAS_TABLE_SITE").map { URL(fileURLWithPath: $0, isDirectory: true) } }

    /// `-KANEVAS_TABLE_MEDIA <folder>` finds the sounds there, each file named by its SHA-256 print: before those of the
    /// sessions of the device.
    static func media(_ print: String) -> URL? {
        guard let file = value(of: "-KANEVAS_TABLE_MEDIA").map({ URL(fileURLWithPath: $0).appendingPathComponent(print) }),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    /// `-KANEVAS_TABLE_BASE <folder>` keeps the base there: a test starts from an empty one, and finds it again.
    static var baseFolder: URL { value(of: "-KANEVAS_TABLE_BASE").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ownFolder }

    /// `-KANEVAS_TABLE_SEED <file>` files a session as a download would: `{ "univers", "paquet", "bail" }`, the package and
    /// the lease as texts, the lease null when the session is only downloaded.
    static func seed(_ store: TableStore) throws {
        guard let file = value(of: "-KANEVAS_TABLE_SEED") else { return }
        struct Seed: Decodable { let univers: Int64; let paquet: String; let bail: String? }
        let seed = try JSONDecoder().decode(Seed.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        let fingerprint = try store.file(package: seed.paquet, universe: seed.univers, at: Date()).fingerprint
        if let lease = seed.bail { try store.file(lease: lease, of: fingerprint) }
    }

    private static func value(of name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    #else
    static let requested = false
    static let startPath = homePath
    static let siteOverride: URL? = nil
    static func media(_ print: String) -> URL? { nil }
    static var baseFolder: URL { ownFolder }
    #endif

    /// Whether a session is on the device. Asked by the site's screen, while no table is open. A base that does not open may hold
    /// what was played: the table is where it says so.
    static func holdsSession() -> Bool {
        guard FileManager.default.fileExists(atPath: baseFolder.appendingPathComponent("table.sqlite").path) else { return false }
        return (try? TableStore(folder: baseFolder).sessions().isEmpty) != true
    }

    private static var ownFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kanevas", isDirectory: true)
    }
}

/// The game master's web view. Its configuration is its own: the local scheme and the bridge are never given to the view
/// of the site, which loads remote pages.
struct TableWebView: UIViewRepresentable {
    let site: URL
    let startPath: String
    let media: (String) -> LocalFile?
    let onMessage: BridgeGate.Receiver
    let events: PageEvents
    /// The page is loaded again after its process ended.
    let onPageBack: () -> Void
    /// The page shows another address, by a link or by itself.
    let onPath: (String) -> Void

    func makeCoordinator() -> TableNavigation { TableNavigation(onPageBack: onPageBack) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.setURLSchemeHandler(AppSchemeHandler(router: LocalRouter(site: site, door: .gm, media: media, display: media)),
                                          forURLScheme: LocalAddress.scheme)
        configuration.userContentController.addScriptMessageHandler(BridgeGate(receiver: onMessage),
                                                                    contentWorld: .page, name: BridgeGate.name)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        events.view = view
        context.coordinator.address = view.observe(\.url) { [onPath] view, _ in
            let path = view.url?.path ?? ""
            DispatchQueue.main.async { onPath(path) }
        }
        view.isOpaque = false
        view.backgroundColor = .black
        #if DEBUG
        if #available(iOS 16.4, *) { view.isInspectable = true }
        #endif
        let start = LocalAddress.url(path: startPath)
        NetworkBlock.install(in: configuration.userContentController) { [weak view] in
            if let start { view?.load(URLRequest(url: start)) }
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// Forbids the table's view every network load. The page has no reason to make one; a stray image address must not make a
/// game depend on the network, nor tell a server what is being played.
enum NetworkBlock {
    /// Compiled once, then read back from the store: compiling costs up to two seconds. Change it with the rules.
    private static let identifier = "kanevas-table-no-network-1"
    private static let rules = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """

    /// Calls `done` on the main thread, whatever happens: without the rules the pages still play, so a failure to compile
    /// them does not close the table.
    static func install(in controller: WKUserContentController, then done: @escaping () -> Void) {
        let finish = { (list: WKContentRuleList?) in
            if let list { controller.add(list) } else { NSLog("Kanevas table: network block not installed") }
            done()
        }
        guard let store = WKContentRuleListStore.default() else { return finish(nil) }
        store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
            if let list { return finish(list) }
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules) { list, _ in finish(list) }
        }
    }
}

/// The bridge's door, `webkit.messageHandlers.kanevas`: one place judges who speaks and reads the envelope (AD-table-5).
/// What a message does belongs to the receiver.
final class BridgeGate: NSObject, WKScriptMessageHandlerWithReply {
    typealias Reply = (Result<JSONValue, BridgeRefusal>) -> Void
    /// Called on the main thread; `Reply` must be called once, on the main thread.
    typealias Receiver = (BridgeMessage, @escaping Reply) -> Void

    static let name = "kanevas"
    static let takesNothing: Receiver = { _, reply in reply(.failure(.unsupported)) }

    private let receiver: Receiver

    init(receiver: @escaping Receiver) { self.receiver = receiver }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        let sender = BridgeSender(isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host)
        do {
            receiver(try BridgeMessage(body: message.body, from: sender)) { result in
                switch result {
                case .success(let value): replyHandler(value.foundation, nil)
                case .failure(let refusal): replyHandler(nil, refusal.rawValue)
                }
            }
        } catch {
            replyHandler(nil, (error as? BridgeRefusal ?? .malformed).rawValue)
        }
    }
}

/// The other way of the bridge: the app speaks to the page through one function, `window.__kanevas.recevoir(event)`. An event
/// sent while no page listens is lost, by contract: the page asks for the state when it opens.
final class PageEvents {
    weak var view: WKWebView?

    /// Main thread only. The event is an argument, never pasted into a script; as a text with its keys sorted, because a
    /// dictionary would give a page that lists them another order at each event.
    func send(_ event: BridgeMessage) {
        guard let text = (try? event.json()).map({ String(decoding: $0, as: UTF8.self) }) else {
            return NSLog("Kanevas table: event %@ cannot be written", event.type)
        }
        view?.callAsyncJavaScript("window.__kanevas?.recevoir(JSON.parse(event))", arguments: ["event": text],
                                  in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("Kanevas table: event %@ not taken: %@", event.type, "\(error)") }
        }
    }
}

/// The delegate of the table's view, apart from the site's `NavigationCoordinator`: other rules, and a page to bring back.
final class TableNavigation: NSObject, WKNavigationDelegate {
    private let opener: URLOpening
    private let onPageBack: () -> Void
    private var bringsBack = false
    fileprivate var address: NSKeyValueObservation?

    init(opener: URLOpening = URLOpener.current, onPageBack: @escaping () -> Void) {
        self.opener = opener
        self.onPageBack = onPageBack
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        switch LocalAddress.decide(url: url, isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                                   isNewWindow: navigationAction.targetFrame == nil) {
        case .allow:
            decisionHandler(.allow)
        case .openExternally:
            if let url { opener.open(url) }
            decisionHandler(.cancel)
        case .refuse:
            decisionHandler(.cancel)
        }
    }

    /// iPadOS may end the page's process (memory, return from the background) and leaves a blank view. The page is loaded
    /// again where it was: what was played is filed by the app, not held by the page.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let url = LocalAddress.contains(webView.url) ? webView.url : LocalAddress.url(path: "/") else { return }
        bringsBack = true
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if bringsBack { onPageBack() }
        bringsBack = false
    }
}
