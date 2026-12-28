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
