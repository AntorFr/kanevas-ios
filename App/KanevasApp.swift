import SwiftUI

@main
struct KanevasApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            if TableLaunch.requested {
                TableView()
            } else {
                RootView()
            }
        }
    }
}

/// Says who draws the scenes the system connects.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if session.role == .windowExternalDisplayNonInteractive { return PlayerSceneDelegate.configuration }
        // The app must allow several scenes to get the players' screen, and iPadOS then offers to open a second window: two
        // tables would write in one base. The window already there comes back, the new one is closed.
        let first = application.connectedScenes.first { $0.session.role == session.role && $0.session != session }
        if let first {
            DispatchQueue.main.async {
                application.requestSceneSessionActivation(first.session, userActivity: nil, options: nil)
                application.requestSceneSessionDestruction(session, options: nil)
            }
        }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}
