import SwiftUI
import KanevasCore

/// The site (E-1, E-2), and the table mode (E-3) the game master enters from it. One or the other: the site is not kept
/// alive under the table, where the memory goes to the game.
struct RootView: View {
    @State private var isAtTable = false

    var body: some View {
        if isAtTable {
            TableView(onLeave: { isAtTable = false })
        } else {
            SiteView(openTable: { isAtTable = true })
        }
    }
}

/// E-1: the Kanevas web view, full screen, with a native progress bar on top.
private struct SiteView: View {
    let openTable: () -> Void
    @StateObject private var model = WebViewModel()
    @StateObject private var connection = ConnectionModel()

    var body: some View {
        ZStack(alignment: .top) {
            if let url = BaseURL.resolve(arguments: ProcessInfo.processInfo.arguments,
                                         infoDictionary: Bundle.main.infoDictionary) {
                WebView(url: url, model: model, connection: connection)
                    .ignoresSafeArea()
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
                           open: openTable)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            } else {
                Text("Kanevas URL is not configured")
                    .accessibilityIdentifier("configError")
            }
        }
    }
}
