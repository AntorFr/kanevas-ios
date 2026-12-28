import SwiftUI

@main
struct KanevasApp: App {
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
