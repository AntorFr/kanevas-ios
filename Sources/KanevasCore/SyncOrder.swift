import Foundation

/// The messages of the synchronisation (AD-table-10), read as strictly as those of the base.
public enum SyncOrder: Equatable {
    case serverSessions(universe: Int64, cursor: String?)
    case download(universe: Int64, session: String)
    case takeAway(universe: Int64, session: String, modules: [Module])
    case upload(party: String, end: Bool)

    /// The rules and the shape a module of the page plays by. The server judges them; the app hands them on.
    public struct Module: Encodable, Equatable {
        let cle: String
        let regles: Int64
        let forme: Int64
    }

    public static let messageTypes: Set<String> = ["seances_serveur", "descendre", "emporter", "remonter"]

    public init(_ message: BridgeMessage) throws {
        var fields = BridgeFields(message)
        switch message.type {
        case "seances_serveur":
            self = .serverSessions(universe: try fields.whole("univers", atLeast: 1),
                                   cursor: message.fields["curseur"] == nil ? nil : try fields.text("curseur", atMost: 4096))
        case "descendre":
            self = .download(universe: try fields.whole("univers", atLeast: 1), session: try fields.text("seance", matching: .session))
        case "emporter":
            let modules = try fields.list("modules") {
                Module(cle: try $0.text("cle", matching: .module), regles: try $0.whole("regles", atLeast: 1),
                       forme: try $0.whole("forme", atLeast: 1))
            }
            guard !modules.isEmpty else { throw BridgeRefusal.malformed }
            self = .takeAway(universe: try fields.whole("univers", atLeast: 1),
                             session: try fields.text("seance", matching: .session), modules: modules)
        case "remonter":
            self = .upload(party: try fields.text("partie", matching: .party), end: try fields.flag("fin"))
        default:
            throw BridgeRefusal.unsupported
        }
        try fields.end()
    }
}

/// The lease of a session as the server tells it: the app reads who holds it, and files the text.
public struct Lease: Decodable, Equatable {
    public let bail: String
    public let appareil: String
    public let statut: String

    public var isActive: Bool { statut == "actif" }
}

/// One slice of what was played, for `PUT …/remontee` (`schemaRemontee` of the contract). The entries leave as the texts
/// they were filed as.
public struct UploadSlice: Encodable {
    /// What a slice may hold, in bytes of texts. The server takes 8 MiB of JSON, in which every quote of a text weighs two.
    public static let limit = 4 * 1024 * 1024

    struct Entry: Encodable {
        let n: Int64
        let text: String
        let publicPart: String?

        private enum Key: String, CodingKey { case n, entree, `public` }

        /// `public` is written even when it is null: the contract wants the field.
        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: Key.self)
            try fields.encode(n, forKey: .n)
            try fields.encode(text, forKey: .entree)
            try fields.encode(publicPart, forKey: .public)
        }
    }

    struct Prints: Encodable {
        let apres_n: Int64
        let etats: [String: String]
    }

    let version_format = 1
    let bail: String
    let empreinte_paquet: String
    let depuis_n: Int64
    let entrees: [Entry]
    let empreintes: Prints?
    let etats: [String: String]?
    /// The lease is given back once the server holds every entry up to this slice.
    public let fin: Bool

    /// The next slice of a party.
    /// - Parameters:
    ///   - waiting: what the server lacks, in order.
    ///   - states: the documents of the party when its end was asked, nil otherwise.
    public init(of party: TableStore.Party, waiting: [TableStore.Entry], marks: [TableStore.Mark], states: [String: String]?,
                limit: Int = UploadSlice.limit) {
        var size = 0, taken: [Entry] = []
        for entry in waiting {
            size += entry.text.utf8.count + (entry.publicPart?.utf8.count ?? 0)
            // One entry over the limit still leaves, alone: nobody else can carry it.
            guard taken.isEmpty || size <= limit else { break }
            taken.append(Entry(n: entry.n ?? 0, text: entry.text, publicPart: entry.publicPart))
        }
        let whole = taken.count == waiting.count
        // They are kept beside a game that could not follow the session: worth sending, not worth a refusal for their weight.
        let documents = states.flatMap { all in
            all.reduce(size) { $0 + $1.key.utf8.count + $1.value.utf8.count } <= limit ? all : nil
        }
        // Beside heavy entries they wait for a slice of their own.
        let ends = whole && states != nil && (documents != nil || taken.isEmpty)
        let from = taken.first.map { $0.n - 1 } ?? party.lastN
        let to = taken.last?.n ?? party.lastN
        bail = party.pen
        empreinte_paquet = party.fingerprint
        depuis_n = from
        entrees = taken
        empreintes = taken.isEmpty ? nil : marks.last { (from...to).contains($0.afterN) }.flatMap { mark in
            (try? JSONDecoder().decode([String: String].self, from: Data(mark.prints.utf8))).map { Prints(apres_n: mark.afterN, etats: $0) }
        }
        etats = ends ? documents : nil
        fin = ends
    }

    /// The number of the last entry of the slice; nil when it carries none.
    public var last: Int64? { entrees.last?.n }
}

/// What the server answers to a slice, as far as the app follows it: the last number it holds, from which the rest leaves.
public struct UploadAnswer: Decodable {
    public let dernier_n: Int64
}
