import UIKit
import WebKit
import KanevasCore

/// The players' screen of the site, on the plugged screen, while the game master plays on the site (AD-table-12). It is signed
/// in as the site's view is, and stays on its one address. **Black whenever that page does not draw the players' view**: while
/// it loads, on an error, on a sign-in page. It then tries again by itself.
final class SitePlayersPage: UIViewController, WKNavigationDelegate {
    /// What the page draws for the players (`ecrans/seance-affichage.tsx`, `joueurs/affichage.tsx` of Kanevas).
    private static let drawing = "[data-ecran=\"seance-affichage\"] .ts-affichage"

    /// The page itself is black without that drawing, whatever else it shows. A sheet of the app, not a `<style>`, which the
    /// policy of the site could refuse.
    private static let blackWithoutDrawing = WKUserScript(source: """
    const sheet = new CSSStyleSheet();
    sheet.replaceSync('html { background: #000 !important } html:not(:has(\(drawing))) body { visibility: hidden !important }');
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

    /// True once the players' view is drawn; false when it does not come.
    private static let waiting = """
    for (let turn = 0; turn < 300; turn += 1) {
      if (document.querySelector(drawing)) {
        await new Promise((next) => { setTimeout(next, 300); requestAnimationFrame(() => requestAnimationFrame(next)); });
        return true;
      }
      await new Promise((next) => setTimeout(next, 100));
    }
    return false;
    """

    private static let pause: TimeInterval = 5

    private let address: URL
    private let web: WKWebView
    private let cover = UIView()
    private var retry: Timer?
    private var place: NSKeyValueObservation?

    init(address: URL) {
        self.address = address
        let configuration = WKWebViewConfiguration()
        // The jar of the site's view: the same account, without a second sign-in.
        configuration.websiteDataStore = .default()
        // A display never makes a sound: the sound of the session is the game master's page's.
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        configuration.userContentController.addUserScript(Self.blackWithoutDrawing)
        configuration.userContentController.addUserScript(PlayersPage.hidesMissingPictures)
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        web.navigationDelegate = self
        // A page may change its address without a load.
        place = web.observe(\.url) { [weak self] web, _ in
            guard let self, let url = web.url, !self.isHere(url) else { return }
            self.fail()
        }
        load()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { retry?.invalidate() }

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

    private func load() {
        cover.isHidden = false
        retry?.invalidate()
        retry = nil
        web.load(URLRequest(url: address))
    }

    /// Black, then the same address again.
    private func fail() {
        cover.isHidden = false
        guard retry == nil else { return }
        retry = Timer.scheduledTimer(withTimeInterval: Self.pause, repeats: false) { [weak self] _ in self?.load() }
    }

    private func isHere(_ url: URL?) -> Bool { SessionAddress.isSameSite(url, address) && url?.path == address.path }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let frame = action.targetFrame else { return decisionHandler(.cancel) }
        // The frames are those of the animated displays.
        guard frame.isMainFrame else { return decisionHandler(.allow) }
        guard isHere(action.request.url) else {
            // The site sends to its sign-in page: the game master signs in on the iPad, and this page finds the session again.
            decisionHandler(.cancel)
            return fail()
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard response.isForMainFrame, (response.response as? HTTPURLResponse)?.statusCode != 200 else { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        fail()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { cover.isHidden = false }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        web.callAsyncJavaScript(Self.waiting, arguments: ["drawing": Self.drawing], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.retry == nil else { return }
            if case .success(let drawn) = result, drawn as? Bool == true { self.cover.isHidden = true } else { self.fail() }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }

    /// iPadOS may end the page's process and leave a blank screen.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
}
