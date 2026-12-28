import Foundation
import Security

/// What lets this iPad speak to Kanevas for the table (AD-table-10): the game master's API token, and the universe it opens.
/// Whatever prints one says that there is one, never its value.
struct TableAccess: Codable, Equatable {
    let token: String
    let universe: Int64
    /// The name of the universe, for the game master.
    let name: String
}

extension TableAccess: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "TableAccess(universe: \(universe))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["universe": universe]) }
}

/// The Keychain place of the access, one per site: a token never goes to another address than the one it was given for.
struct TokenStore {
    /// The Keychain refused. The code is the system's.
    struct Failure: Error { let status: OSStatus }

    private static let service = "kanevas.table.access"
    private let site: String

    init(site: URL) {
        self.site = [site.scheme ?? "", site.host ?? "", site.port.map(String.init) ?? ""].joined(separator: "|").lowercased()
    }

    private var place: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: site]
    }

    func read() -> TableAccess? {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(TableAccess.self, from: data)
    }

    func write(_ access: TableAccess) throws {
        // This device only: neither iCloud nor a backup carries it to another one.
        let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(access),
                                       kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(place as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(place.merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func remove() throws {
        let status = SecItemDelete(place as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

/// Asks the site whether a token opens the table of a universe, before it is kept: a missing right is said at home, not on
/// the evening of the game.
enum TokenCheck {
    struct Refusal: Error, Equatable { let message: String }

    /// - Parameter universe: its number or its key; the number is read in the answer.
    static func access(token: String, universe: String, site: URL, session: URLSession = SiteDoor.newSession()) async throws -> TableAccess {
        struct Said: Decodable {
            struct Universe: Decodable { let id: Int64; let nom: String }
            let univers: Universe
        }
        guard let name = universe.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_"))) else {
            throw Refusal(message: "Cet univers est introuvable avec ce jeton.")
        }
        // The first address asks for the right « Contenu », which the pictures and the sounds need; the second for the tool.
        let asked = SiteDoor(site: site, access: TableAccess(token: token, universe: 0, name: ""), session: session)
        let found: Said.Universe
        do {
            found = try JSONDecoder().decode(Said.self, from: await asked.call("/api/v1/univers/\(name)")).univers
        } catch let refusal as SyncRefusal {
            throw message(refusal, or: "Le site refuse ce jeton pour cet univers, ou il lui manque « Contenu ».")
        } catch is DecodingError {
            throw message(SyncRefusal(.failed), or: "")
        }
        do {
            _ = try await asked.call("/api/v1/univers/\(found.id)/outils/table/seance/seances")
        } catch let refusal as SyncRefusal {
            throw message(refusal, or: "Il manque à ce jeton l’outil « Séance », ou vous n’êtes pas MJ de cet univers.")
        }
        return TableAccess(token: token, universe: found.id, name: found.nom)
    }

    private static func message(_ refusal: SyncRefusal, or refused: String) -> Refusal {
        switch refusal.code {
        case "jeton_refuse": return Refusal(message: refused)
        case "hors_reseau": return Refusal(message: "Le site ne répond pas : il faut le joindre une fois pour vérifier le jeton.")
        default: return Refusal(message: "Le site a répondu autre chose que ce qui était attendu.")
        }
    }
}
