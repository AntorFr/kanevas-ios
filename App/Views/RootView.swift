import SwiftUI
import KanevasCore

/// The site (E-1, E-2), and the table mode (E-3) the game master enters from it. One or the other: the site is not kept
/// alive under the table, where the memory goes to the game.
struct RootView: View {
    @State private var isAtTable = false
    /// The one the table was opened from.
    @State private var universe: Int64?

    var body: some View {
        if isAtTable {
            TableView(universe: universe, onLeave: { isAtTable = false })
        } else {
            SiteView(openTable: {
                universe = $0
                isAtTable = true
            })
        }
    }
}

/// E-1: the Kanevas web view, full screen, with a native progress bar on top.
private struct SiteView: View {
    let openTable: (Int64?) -> Void
    @StateObject private var model = WebViewModel(players: .shared)
    @StateObject private var connection = ConnectionModel()

    var body: some View {
        ZStack(alignment: .top) {
            #if DEBUG
            if FakeScreenButton.requested {
                FakeScreenButton().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).zIndex(1)
            }
            #endif
            if let url = BaseURL.resolve(arguments: ProcessInfo.processInfo.arguments,
                                         infoDictionary: Bundle.main.infoDictionary) {
                WebView(url: url, model: model, connection: connection)
                    .ignoresSafeArea()
                    // Asked before the game screen opens: until the system gives the plugged screen, it mirrors the iPad.
                    .background { if model.isInSessions { ExternalScreenRequest() } }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-KANEVAS_FAKE_OPENER") {
                    FakeOpenerOverlay(opener: FakeURLOpener.shared)
                }
                #endif
                if model.isLoading {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .accessibilityIdentifier("loadingProgress")
                }
                if connection.state == .unreachable {
                    UnreachableView { connection.retry(baseURL: url) }
                }
                // Over E-2 too: a table without a network is what the mode is for.
                TableEntry(site: url, place: connection.state == .ok ? model.place : .home, universe: model.universe,
                           isLoading: model.isLoading, open: openTable)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            } else {
                Text("Kanevas URL is not configured")
                    .accessibilityIdentifier("configError")
            }
        }
    }
}
