import Foundation

/// The messages of the local base (AD-table-8), read strictly: a name, a rank or a list out of the contract is refused
/// before the base is touched. What the texts hold is not looked at.
public enum TableOrder {
    case sessions
    case readPackage(String)
    case removePackage(String)
    case createParty(TableStore.NewParty)
    case readParty(String)
    case readJournal(party: String, after: Int64, limit: Int64)
    case write(TableStore.Gesture)
    case check(package: String)

    /// The types the base answers; every other one is somebody else's.
    public static let messageTypes: Set<String> = ["seances", "lire_paquet", "supprimer_paquet", "creer_partie", "lire_partie",
                                                   "lire_journal", "ecrire", "verifier"]

    public init(_ message: BridgeMessage) throws {
        var fields = BridgeFields(message)
        switch message.type {
        case "seances":
            self = .sessions
        case "lire_paquet":
            self = .readPackage(try fields.text("empreinte", matching: .fingerprint))
        case "supprimer_paquet":
            self = .removePackage(try fields.text("empreinte", matching: .fingerprint))
        case "verifier":
            self = .check(package: try fields.text("empreinte", matching: .fingerprint))
        case "creer_partie":
            self = .createParty(.init(
                key: try fields.text("partie", matching: .party), universe: try fields.whole("univers", atLeast: 1),
                session: try fields.text("seance", matching: .session),
                fingerprint: try fields.text("empreinte", matching: .fingerprint),
                pen: try fields.text("plume", matching: .pen), startRank: try fields.whole("rang_depart", atLeast: 0),
                lastN: try fields.whole("dernier_n", atLeast: 0), states: try fields.documents("etats"),
                journal: try fields.list("journal") { try Self.entry(&$0, numbered: false) }))
        case "lire_partie":
            self = .readParty(try fields.text("partie", matching: .party))
        case "lire_journal":
            self = .readJournal(party: try fields.text("partie", matching: .party),
                                after: try fields.whole("apres_rang", atLeast: 0),
                                limit: try fields.whole("limite", atLeast: 1, atMost: 500))
        case "ecrire":
            let entries = try fields.list("entrees") { try Self.entry(&$0, numbered: true) }
            guard (1...1000).contains(entries.count) else { throw BridgeRefusal.malformed }
            self = .write(.init(party: try fields.text("partie", matching: .party), version: try fields.whole("version", atLeast: 0),
                                entries: entries, states: try fields.documents("etats"),
                                mark: try fields.objectIfPresent("repere") {
                                    .init(afterN: try $0.whole("apres_n", atLeast: 1), prints: try $0.document("empreintes"))
                                }))
        default:
            throw BridgeRefusal.unsupported
        }
        try fields.end()
    }

    private static func entry(_ fields: inout BridgeFields, numbered: Bool) throws -> TableStore.Entry {
        .init(rank: try fields.whole("rang", atLeast: 1), n: numbered ? try fields.whole("n", atLeast: 1) : nil,
              id: try fields.text("id", matching: .entry), text: try fields.document("entree"),
              publicPart: try fields.textOrNull("public"))
    }
}

extension TableStore {
    /// Answers one message of the base with the reply of the contract.
    /// - Throws: a `BridgeRefusal`, or what failed on the device: then nothing was written.
    public func answer(_ order: TableOrder) throws -> JSONValue {
        switch order {
        case .sessions:
            return .object(["seances": .array(try sessions().map(\.reply))])
        case .readPackage(let fingerprint):
            return .object(["paquet": .string(try package(fingerprint))])
        case .removePackage(let fingerprint):
            try remove(package: fingerprint)
            return .object(["ok": .bool(true)])
        case .createParty(let party):
            return .object(["version": .integer(try create(party))])
        case .readParty(let key):
            return .object(["partie": try party(key).reply, "etats": .object(try states(of: key).mapValues(JSONValue.string))])
        case .readJournal(let key, let rank, let limit):
            let lastRank = try party(key).lastRank
            return .object(["entrees": .array(try journal(of: key, after: rank, limit: limit).map(\.reply)),
                            "dernier_rang": .integer(lastRank)])
        case .write(let gesture):
            return .object(["version": .integer(try write(gesture))])
        case .check(let fingerprint):
            return .object(["medias_absents": .array(try missingMedia(of: fingerprint).map(JSONValue.string))])
        }
    }
}

private extension JSONValue {
    init(_ text: String?) { self = text.map(JSONValue.string) ?? .null }
}

private extension TableStore.Session {
    var reply: JSONValue {
        .object(["univers": .integer(universe), "seance": .string(key), "titre": .string(title),
                 "empreinte": .string(fingerprint), "version_format": .integer(format),
                 "version_kanevas": .string(kanevasVersion), "descendu_le": .string(downloadedAt),
                 "medias": .object(["attendus": .integer(Int64(mediaExpected)), "presents": .integer(Int64(mediaPresent))]),
                 "manques": .integer(gaps), "bail": .init(lease), "partie": .init(party)])
    }
}

private extension TableStore.Party {
    var reply: JSONValue {
        .object(["cle": .string(key), "univers": .integer(universe), "seance": .string(session), "plume": .string(pen),
                 "empreinte_paquet": .string(fingerprint), "version": .integer(version), "dernier_n": .integer(lastN),
                 "rang_depart": .integer(startRank), "dernier_rang": .integer(lastRank),
                 "rang_remonte": .integer(uploadedRank), "a_remonter": .integer(toUpload),
                 "statut_bail": .string(lease.rawValue)])
    }
}

private extension TableStore.Line {
    var reply: JSONValue {
        .object(["rang": .integer(rank), "id": .string(id), "entree": .string(entry), "public": .init(publicPart),
                 "origine": .string(origin.rawValue)])
    }
}
