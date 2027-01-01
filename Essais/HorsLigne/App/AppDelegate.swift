import AVFoundation
import UIKit
import WebKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        _ = Hub.shared
        // With the `audio` background mode: lets the trial see what page audio does once the app is in the background.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive { return SceneConfigurations.players() }
        let configuration = UISceneConfiguration(name: "GM", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = MainSceneDelegate.self
        return configuration
    }
}

enum SceneConfigurations {
    static func players() -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Players", sessionRole: .windowExternalDisplayNonInteractive)
        configuration.delegateClass = PlayerSceneDelegate.self
        return configuration
    }
}

/// The game master's window, on the iPad.
final class MainSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = MainViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class MainViewController: UIViewController, WKNavigationDelegate {
    private var accessoryRegistration: AnyObject?
    private var gm: WKWebView?
    private var inset: WKWebView?
    private var loadStarted = Date()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // iPadOS 27: the plugged screen is offered to the app only if it registers this scene accessory.
        if #available(iOS 27.0, *) {
            let registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: SceneConfigurations.players()))
            registration.isEnabled = true
            accessoryRegistration = registration
            Hub.shared.note("accessoire_enregistre", true)
        }
        WebViews.prepare { [weak self] in self?.start() }
    }

    private func start() {
        let gm = WebViews.gm(delegate: self)
        Hub.shared.event("vue_creee")
        gm.frame = view.bounds
        gm.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(gm)
        self.gm = gm
        if !Hub.flag("ESSAI_SANS_INCRUSTE") && Hub.value("ESSAI_RACINE") != "site" {
            // A players' view inside the main window: the two-view questions (bridge, BroadcastChannel) do not need a TV.
            let inset = WebViews.players(screen: "incruste")
            let width: CGFloat = 400, height: CGFloat = 225
            inset.frame = CGRect(x: view.bounds.width - width - 16, y: view.bounds.height - height - 16, width: width, height: height)
            inset.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
            inset.layer.borderColor = UIColor.systemYellow.cgColor
            inset.layer.borderWidth = 2
            view.addSubview(inset)
            self.inset = inset
        }
        let path = Hub.value("ESSAI_CHEMIN") ?? "/table/seance/demo"
        loadStarted = Date()
        Hub.shared.event("chargement_demande", ["chemin": path])
        gm.load(URLRequest(url: URL(string: "\(LocalSchemeHandler.scheme)://\(WebViews.host)\(path)")!))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme ?? ""
        if scheme == LocalSchemeHandler.scheme || scheme == "about" {
            decisionHandler(.allow)
        } else {
            Hub.shared.event("navigation_refusee", ["schema": scheme])
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        Hub.shared.event("page_engagee", ["depuis_demande_ms": (Date().timeIntervalSince(loadStarted) * 1000).rounded()])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Hub.shared.event("page_finie", ["depuis_demande_ms": (Date().timeIntervalSince(loadStarted) * 1000).rounded()])
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Hub.shared.event("page_echec", ["erreur": "\(error)"])
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Hub.shared.event("page_echec_provisoire", ["erreur": "\(error)"])
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Hub.shared.event("processus_web_mort")
        webView.reload()
    }

    override var prefersStatusBarHidden: Bool { true }
}

/// The players' screen, on the display plugged into the iPad (non interactive).
final class PlayerSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let controller = UIViewController()
        controller.view.backgroundColor = .black
        let view = WebViews.players(screen: "externe")
        view.frame = controller.view.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.addSubview(view)
        window.rootViewController = controller
        window.isHidden = false
        self.window = window
        let bounds = windowScene.screen.bounds
        Hub.shared.event("ecran_externe_branche", ["largeur": bounds.width, "hauteur": bounds.height,
                                                    "echelle": windowScene.screen.scale])
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        Hub.shared.event("ecran_externe_debranche")
        window = nil
    }
}
