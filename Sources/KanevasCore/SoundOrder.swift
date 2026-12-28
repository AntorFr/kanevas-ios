import Foundation

/// How a sound plays; each way has its own volume on the device.
public enum SoundLane: String, CaseIterable {
    case background = "fond"
    case music = "musique"
    case effect = "bruitage"
}

/// The four volumes of the device.
public enum SoundVolume: String, CaseIterable {
    case general
    case background = "fond"
    case music = "musique"
    case effect = "bruitage"
}

/// What to play and how. The page decides it; the app adds nothing.
public struct SoundStart: Equatable {
    public let id: String
    /// The SHA-256 print of the bytes.
    public let media: String
    public let name: String
    public let lane: SoundLane
    public let loops: Bool
    public let decibels: Double
    /// Length of the linear fade-in, in seconds.
    public let fade: Double
}

/// The orders of the messages `son` (AD-table-7), read strictly.
public enum SoundOrder: Equatable {
    case start(SoundStart)
    case stop(id: String, fade: Double)
    case gain(id: String, decibels: Double, fade: Double)
    /// Every sound, or only the ones that play one of these ways.
    case cut(lanes: Set<SoundLane>, fade: Double)
    case volume(SoundVolume, Double)
    case state

    public static let messageType = "son"

    private static let decibels = -60.0...24.0
    private static let seconds = 0.0...60.0

    /// - Throws: `.unsupported` for an order this app does not know (an older app, a newer page), `.malformed` for a known
    ///   order whose fields are not the contract's.
    public init(_ message: BridgeMessage) throws {
        guard message.type == Self.messageType else { throw BridgeRefusal.unsupported }
        var fields = BridgeFields(message)
        switch try fields.text("ordre", atMost: 200) {
        case "demarrer":
            self = .start(SoundStart(id: try fields.text("id", atMost: 200), media: try fields.print("media"),
                                     name: try fields.text("nom", atMost: 200), lane: try fields.choice("lecture"),
                                     loops: try fields.flag("boucle"),
                                     decibels: try fields.number("gain_db", in: Self.decibels),
                                     fade: try fields.number("fondu", in: Self.seconds)))
        case "arreter":
            self = .stop(id: try fields.text("id", atMost: 200), fade: try fields.number("fondu", in: Self.seconds))
        case "gain":
            self = .gain(id: try fields.text("id", atMost: 200), decibels: try fields.number("gain_db", in: Self.decibels),
                         fade: try fields.number("fondu", in: Self.seconds))
        case "tout_couper":
            self = .cut(lanes: Set(try fields.choicesIfPresent("lectures") ?? SoundLane.allCases),
                        fade: try fields.number("fondu", in: Self.seconds))
        case "volume":
            self = .volume(try fields.choice("cible"), try fields.number("volume", in: 0...1))
        case "etat":
            self = .state
        default:
            throw BridgeRefusal.unsupported
        }
        try fields.end()
    }
}
