import Foundation

/// What the game master's page last gave the second screen to show (AD-table-9). The view is built by the page, secrets
/// already left out; the app reads nothing in it.
public struct PlayersView: Equatable {
    public static let messageType = "joueurs"

    /// The event the players' page is handed: the view alone, never the prints that come with it.
    public let event: BridgeMessage
    /// The print of each medium the view names, by the token it is named by.
    private let media: [String: String]
    /// The print of the archive of the animated display it shows, by its key.
    private let displays: [String: String]

    public init(_ message: BridgeMessage) throws {
        var fields = BridgeFields(message)
        event = BridgeMessage(type: "vue", fields: ["vue": try fields.object("vue")])
        media = try fields.prints("medias", namedBy: .token)
        displays = try fields.prints("artefacts", namedBy: .displayName)
        try fields.end()
    }

    /// The print behind an address of the players' page; nil for anything this view does not name, a true print included.
    public func print(ofToken token: String) -> String? { media[token] }

    /// The print of the archive of a display this view shows; nil for any other.
    public func print(ofDisplay key: String) -> String? { displays[key] }
}
