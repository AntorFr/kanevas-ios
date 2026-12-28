import Foundation

/// A JSON value, kept as it came: the app files and forwards it, it reads no game rule in it (AD-table-5).
public enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// From what WebKit hands over or `JSONSerialization` reads; nil for anything JSON does not have (a date, a NaN).
    public init?(_ foundation: Any) {
        switch foundation {
        case is NSNull:
            self = .null
        case let text as String:
            self = .string(text)
        case let value as NSNumber:
            // A boolean is an NSNumber too: only its Core Foundation type tells `true` from `1`.
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else if let whole = Int64(exactly: value) {
                self = .integer(whole)
            } else if value.doubleValue.isFinite {
                self = .number(value.doubleValue)
            } else {
                return nil
            }
        case let list as [Any]:
            var values: [JSONValue] = []
            for item in list {
                guard let value = JSONValue(item) else { return nil }
                values.append(value)
            }
            self = .array(values)
        case let fields as [String: Any]:
            var values: [String: JSONValue] = [:]
            for (key, item) in fields {
                guard let value = JSONValue(item) else { return nil }
                values[key] = value
            }
            self = .object(values)
        default:
            return nil
        }
    }

    /// The same value for `JSONSerialization`, a bridge reply or `callAsyncJavaScript`.
    public var foundation: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .integer(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map(\.foundation)
        case .object(let fields): return fields.mapValues(\.foundation)
        }
    }
}

/// Who posted a message. A handler is visible from every frame of the page, an isolated display included.
public struct BridgeSender: Equatable {
    public let isMainFrame: Bool
    public let scheme: String
    public let host: String

    public init(isMainFrame: Bool, scheme: String, host: String) {
        self.isMainFrame = isMainFrame
        self.scheme = scheme
        self.host = host
    }
}

/// Why a message is not taken; the raw value is what the page's promise is rejected with.
public enum BridgeRefusal: String, Error {
    case foreignFrame = "cadre_refuse"
    case malformed = "message_invalide"
    case unknownVersion = "version_inconnue"
    case unsupported = "non_pris_en_charge"
    /// The party moved since the page read it; nothing was written.
    case staleParty = "perimee"
    case unknownParty = "partie_inconnue"
    case unknownPackage = "paquet_inconnu"
    /// A party of that key is on another package, or a package to remove holds a game the server has not wholly received.
    case partyExists = "partie_existante"
    /// The lease is no longer active: the party is read only.
    case lockedParty = "partie_verrouillee"
    /// The bytes of the medium are not on the device.
    case missingMedium = "media_absent"
    /// The bytes are there and cannot be decoded.
    case unreadableSound = "son_illisible"
    /// The server cannot be reached.
    case offline = "hors_reseau"
    /// No token in the Keychain.
    case noToken = "jeton_absent"
    /// The server refuses the token: expired, revoked, or without the right.
    case tokenRefused = "jeton_refuse"
    /// A gesture of synchronisation is already running.
    case busy = "occupe"
    /// The app failed; nothing was done.
    case failed = "echec"
}

/// The versioned envelope of the bridge between the table's page and the app (AD-table-5): `{ "v": 1, "type": "…", … }`.
/// Every other field stays generic here; the slice that acts on a type reads the fields it needs.
public struct BridgeMessage: Equatable {
    public static let version: Int64 = 1

    public let type: String
    /// Every field but `v` and `type`.
    public let fields: [String: JSONValue]

    public init(type: String, fields: [String: JSONValue] = [:]) {
        self.type = type
        self.fields = fields
    }

    /// Reads a message posted by a page. The sender is judged first: a foreign frame learns nothing of the contract.
    public init(body: Any, from sender: BridgeSender) throws {
        guard sender.isMainFrame, sender.scheme.lowercased() == LocalAddress.scheme,
              sender.host.lowercased() == LocalAddress.host else { throw BridgeRefusal.foreignFrame }
        try self.init(body: body)
    }

    /// Reads a message from its JSON text (the examples shared with the site).
    public init(json: Data) throws {
        guard let body = try? JSONSerialization.jsonObject(with: json) else { throw BridgeRefusal.malformed }
        try self.init(body: body)
    }

    private init(body: Any) throws {
        guard case .object(var fields)? = JSONValue(body), let version = fields.removeValue(forKey: "v") else {
            throw BridgeRefusal.malformed
        }
        guard version == .integer(Self.version) else { throw BridgeRefusal.unknownVersion }
        guard case .string(let type)? = fields.removeValue(forKey: "type"), !type.isEmpty else {
            throw BridgeRefusal.malformed
        }
        self.init(type: type, fields: fields)
    }

    /// The whole envelope, for `callAsyncJavaScript` or an encoder.
    public var envelope: JSONValue {
        .object(fields.merging(["v": .integer(Self.version), "type": .string(type)]) { _, own in own })
    }

    public func json() throws -> Data {
        try JSONSerialization.data(withJSONObject: envelope.foundation, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// Reads the fields of one message strictly, as the contract does on the page's side: a field of the wrong kind, out of
/// its bounds, missing or left over makes the message malformed.
public struct BridgeFields {
    private var left: [String: JSONValue]

    public init(_ message: BridgeMessage) { left = message.fields }

    /// An object inside a message, read as strictly.
    public init(_ value: JSONValue) throws {
        guard case .object(let fields) = value else { throw BridgeRefusal.malformed }
        left = fields
    }

    public mutating func text(_ name: String, atMost limit: Int) throws -> String {
        // Counted as JavaScript counts: in UTF-16 units.
        guard case .string(let value)? = left.removeValue(forKey: name), (1...limit).contains(value.utf16.count) else {
            throw BridgeRefusal.malformed
        }
        return value
    }

    /// A text that matches a pattern of the contract from end to end.
    public mutating func text(_ name: String, matching pattern: BridgePattern) throws -> String {
        guard case .string(let value)? = left.removeValue(forKey: name), pattern.matches(value) else {
            throw BridgeRefusal.malformed
        }
        return value
    }

    /// The JSON text of a document, which the app does not read.
    public mutating func document(_ name: String) throws -> String {
        guard case .string(let value)? = left.removeValue(forKey: name), value.utf16.count >= 2 else {
            throw BridgeRefusal.malformed
        }
        return value
    }

    /// Any text, or null: the field itself must be there.
    public mutating func textOrNull(_ name: String) throws -> String? {
        switch left.removeValue(forKey: name) {
        case .string(let value)?: return value
        case .null?: return nil
        default: throw BridgeRefusal.malformed
        }
    }

    public mutating func whole(_ name: String, atLeast least: Int64, atMost most: Int64 = 9_007_199_254_740_991) throws -> Int64 {
        guard case .integer(let value)? = left.removeValue(forKey: name), least <= value, value <= most else {
            throw BridgeRefusal.malformed
        }
        return value
    }

    /// Each object of a list, read to its end by `read`.
    public mutating func list<Item>(_ name: String, _ read: (inout BridgeFields) throws -> Item) throws -> [Item] {
        guard case .array(let values)? = left.removeValue(forKey: name) else { throw BridgeRefusal.malformed }
        return try values.map { try Self.whole($0, read) }
    }

    /// The JSON text of a document for each space of a session.
    public mutating func documents(_ name: String) throws -> [String: String] {
        guard case .object(let fields)? = left.removeValue(forKey: name) else { throw BridgeRefusal.malformed }
        var inside = try BridgeFields(.object(fields))
        return try fields.reduce(into: [:]) { documents, field in
            guard (1...128).contains(field.key.utf16.count) else { throw BridgeRefusal.malformed }
            documents[field.key] = try inside.document(field.key)
        }
    }

    /// An object the app hands on without reading it.
    public mutating func object(_ name: String) throws -> JSONValue {
        guard case .object(let fields)? = left.removeValue(forKey: name) else { throw BridgeRefusal.malformed }
        return .object(fields)
    }

    /// The SHA-256 print of a file for each name.
    public mutating func prints(_ name: String, namedBy pattern: BridgePattern) throws -> [String: String] {
        guard case .object(let fields) = try object(name) else { throw BridgeRefusal.malformed }
        var inside = try BridgeFields(.object(fields))
        return try fields.keys.reduce(into: [:]) { prints, key in
            guard pattern.matches(key) else { throw BridgeRefusal.malformed }
            prints[key] = try inside.print(key)
        }
    }

    /// One object, read to its end by `read`, or nil when the field is absent.
    public mutating func objectIfPresent<Item>(_ name: String, _ read: (inout BridgeFields) throws -> Item) throws -> Item? {
        try left.removeValue(forKey: name).map { try Self.whole($0, read) }
    }

    private static func whole<Item>(_ value: JSONValue, _ read: (inout BridgeFields) throws -> Item) throws -> Item {
        var fields = try BridgeFields(value)
        let item = try read(&fields)
        try fields.end()
        return item
    }

    public mutating func flag(_ name: String) throws -> Bool {
        guard case .bool(let value)? = left.removeValue(forKey: name) else { throw BridgeRefusal.malformed }
        return value
    }

    public mutating func number(_ name: String, in bounds: ClosedRange<Double>) throws -> Double {
        let value: Double
        switch left.removeValue(forKey: name) {
        case .integer(let whole)?: value = Double(whole)
        case .number(let real)?: value = real
        default: throw BridgeRefusal.malformed
        }
        guard bounds.contains(value) else { throw BridgeRefusal.malformed }
        return value
    }

    /// A SHA-256 print: 64 lowercase hexadecimal characters, so nothing that could name another file.
    public mutating func print(_ name: String) throws -> String {
        let value = try text(name, atMost: 64)
        guard value.utf8.count == 64, value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw BridgeRefusal.malformed
        }
        return value
    }

    public mutating func choice<Choice: RawRepresentable>(_ name: String) throws -> Choice where Choice.RawValue == String {
        guard case .string(let value)? = left.removeValue(forKey: name), let choice = Choice(rawValue: value) else {
            throw BridgeRefusal.malformed
        }
        return choice
    }

    /// A list of at least one choice, or nil when the field is absent.
    public mutating func choicesIfPresent<Choice: RawRepresentable>(_ name: String) throws -> [Choice]?
    where Choice.RawValue == String {
        guard let field = left.removeValue(forKey: name) else { return nil }
        guard case .array(let values) = field, !values.isEmpty else { throw BridgeRefusal.malformed }
        return try values.map {
            guard case .string(let value) = $0, let choice = Choice(rawValue: value) else { throw BridgeRefusal.malformed }
            return choice
        }
    }

    /// To be called once every known field was read.
    public func end() throws {
        guard left.isEmpty else { throw BridgeRefusal.malformed }
    }
}

/// The patterns of the names the contract gives, whole: `$` alone would let a final line break through.
public struct BridgePattern {
    /// `<universe id>.<session key>.<pen>`.
    public static let party = BridgePattern("[1-9][0-9]{0,14}\\.[a-z0-9][a-z0-9-]{0,63}\\.[a-z][a-z0-9]{1,11}", atMost: 96)
    public static let session = BridgePattern("[a-z0-9][a-z0-9-]*", atMost: 64)
    public static let pen = BridgePattern("[a-z][a-z0-9]{1,11}")
    /// The key of a module of the rules.
    public static let module = BridgePattern("[a-z][a-z0-9-]*/[a-z][a-z0-9-]*")
    /// The id of an entry, `<pen>.<n>`.
    public static let entry = BridgePattern("[a-z][a-z0-9]{1,11}\\.[1-9][0-9]{0,8}")
    /// The print of a package.
    public static let fingerprint = BridgePattern("[0-9a-f]{32}")
    /// What a view of the players names a medium by.
    public static let token = BridgePattern("[A-Za-z0-9_-]{1,64}")
    /// The key of an animated display.
    public static let displayName = BridgePattern("(?s).+", atMost: 64)

    private let expression: NSRegularExpression?
    private let limit: Int

    private init(_ pattern: String, atMost limit: Int = .max) {
        expression = try? NSRegularExpression(pattern: "\\A(?:\(pattern))\\z")
        self.limit = limit
    }

    func matches(_ text: String) -> Bool {
        let all = NSRange(location: 0, length: text.utf16.count)
        return all.length <= limit && expression?.firstMatch(in: text, range: all) != nil
    }
}
