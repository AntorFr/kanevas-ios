import UIKit
import WebKit

/// Builds the two kinds of view of the trial and cuts their network.
enum WebViews {
    /// Blocks every http(s) and ws(s) load of the view: the page must live on the local scheme alone.
    static let blockRules = """
    [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
     {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
    """
    private(set) static var ruleList: WKContentRuleList?

    static func prepare(_ done: @escaping () -> Void) {
        Hub.shared.event("regle_demandee")
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "essai-sans-reseau",
                                                               encodedContentRuleList: blockRules) { list, error in
            ruleList = list
            Hub.shared.note("regle_sans_reseau", list != nil)
            if let error { Hub.shared.note("regle_erreur", "\(error)") }
            Hub.shared.event("regle_compilee")
            done()
        }
    }

    static var host: String { Hub.value("ESSAI_HOTE") ?? "localhost" }

    static func bundleFolder(_ name: String) -> URL? {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The game master's view: local scheme, bridge `essai`, persistent store.
    static func gm(delegate: WKNavigationDelegate) -> WKWebView {
        let site = Hub.value("ESSAI_RACINE") == "site"
        let root = (site ? bundleFolder("Site") : nil) ?? bundleFolder("Web")!
        // Trial on the real site: a probe put where the server puts its own tag, to time the first render.
        let probe = """
        <script>(function(){var t0=performance.now();var dire=function(p,d){try{webkit.messageHandlers.essai.postMessage({type:'rapport',point:p,donnees:d});}catch(e){}};
        var erreurs=[];addEventListener('error',function(e){erreurs.push(String(e.message||e.target&&e.target.src||e));},true);
        addEventListener('unhandledrejection',function(e){erreurs.push('rejet: '+String(e.reason));});
        var vu=false;var guet=setInterval(function(){var r=document.getElementById('racine')||document.getElementById('root');
        if(!vu&&r&&r.children.length>0){vu=true;dire('site_monte',{ms:Math.round(performance.now()),enfants:r.children.length});}
        },10);
        addEventListener('load',function(){setTimeout(function(){clearInterval(guet);var p=performance.getEntriesByType('paint').map(function(e){return{nom:e.name,ms:Math.round(e.startTime)}});
        var n=performance.getEntriesByType('navigation')[0]||{};var r=document.getElementById('racine')||document.getElementById('root');
        dire('site',{peintures:p,dom_pret:Math.round(n.domContentLoadedEventEnd||0),charge:Math.round(n.loadEventEnd||0),monte:vu,
        texte:(r&&r.innerText||'').slice(0,300),en_ligne:navigator.onLine,erreurs:erreurs,
        ressources:performance.getEntriesByType('resource').length,
        hors_schema:performance.getEntriesByType('resource').filter(function(e){return e.name.indexOf('kanevas-local:')!==0}).map(function(e){return e.name})});
        webkit.messageHandlers.essai.postMessage({type:'fin'});},3000);});})();</script>
        """
        let handler = LocalSchemeHandler(root: root, injectIntoIndex: site ? probe : nil)
        Hub.shared.gmHandler = handler
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.scheme)
        configuration.userContentController.addScriptMessageHandler(Hub.shared, contentWorld: .page, name: "essai")
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsInlineMediaPlayback = true
        if let ruleList { configuration.userContentController.add(ruleList) }
        let view = WKWebView(frame: .zero, configuration: configuration)
        if #available(iOS 16.4, *) { view.isInspectable = true }
        view.navigationDelegate = delegate
        view.scrollView.contentInsetAdjustmentBehavior = .never
        Hub.shared.gm = view
        return view
    }

    /// A players' view: same scheme and folder, report-only handler, no touch.
    static func players(screen: String) -> WKWebView {
        let handler = LocalSchemeHandler(root: bundleFolder("Web")!)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Hub.flag("ESSAI_JOUEURS_EPHEMERE") ? .nonPersistent() : .default()
        configuration.setURLSchemeHandler(handler, forURLScheme: LocalSchemeHandler.scheme)
        configuration.userContentController.addScriptMessageHandler(Hub.shared, contentWorld: .page, name: "joueurs")
        configuration.mediaTypesRequiringUserActionForPlayback = []
        if let ruleList { configuration.userContentController.add(ruleList) }
        let view = WKWebView(frame: .zero, configuration: configuration)
        if #available(iOS 16.4, *) { view.isInspectable = true }
        view.isUserInteractionEnabled = false
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        objc_setAssociatedObject(view, &handlerKey, handler, .OBJC_ASSOCIATION_RETAIN)
        Hub.shared.players.add(view)
        view.load(URLRequest(url: URL(string: "\(LocalSchemeHandler.scheme)://\(host)/joueurs.html?ecran=\(screen)")!))
        return view
    }

    private static var handlerKey = 0
}
