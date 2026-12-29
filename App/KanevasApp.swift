import SwiftUI

@main
struct KanevasApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            Group {
                if TableLaunch.requested {
                    TableView()
                } else {
                    RootView()
                }
            }
            #if DEBUG
            .overlay(alignment: .topLeading) { if SleepProbe.requested { SleepProbe() } }
            #endif
        }
    }
}

/// Says who draws the scenes the system connects.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FormerToken.erase()
        return true
    }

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

#if DEBUG
/// `-KANEVAS_SHOW_SLEEP`: says whether the iPad may go to sleep by itself, which a UI test cannot ask. Absent from Release.
private struct SleepProbe: View {
    static let requested = ProcessInfo.processInfo.arguments.contains("-KANEVAS_SHOW_SLEEP")

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(UIApplication.shared.isIdleTimerDisabled ? "stays awake" : "may sleep").font(.caption2)
        }
        .allowsHitTesting(false)
    }
}
#endif
