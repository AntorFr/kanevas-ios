import Foundation

/// What the app reads of a session package (contract `kanevas`, `src/outils/table/seance/paquet.ts`): its versions, its
/// name and the media to fetch. All the rest is the page's business; the package is filed as the text it came as.
public struct PackageManifest: Equatable {
    /// The package formats this app can play.
    public static let knownFormats: Set<Int> = [1]

    public enum Refusal: Error, Equatable {
        case unreadable
        /// Said before any download: the app is older (or newer) than the package.
        case unknownFormat(Int)
    }

    public struct Medium: Equatable {
        public let sha256: String
        public let size: UInt64
        public let type: String
        public let fileExtension: String
        /// Where the server gives the bytes.
        public let address: String
    }

    /// Something the preparation lacks, as the server says it.
    public struct Gap: Equatable {
        public let what: String
        public let key: String
        public let place: String
    }

    public let format: Int
    public let kanevasVersion: String
    public let fingerprint: String
    public let sessionKey: String
    public let title: String
    public let media: [Medium]
    public let gaps: [Gap]

    public init(json: Data) throws {
        let decoder = JSONDecoder()
        guard let head = try? decoder.decode(Head.self, from: json) else { throw Refusal.unreadable }
        // The format first: the shape of an unknown one is not ours to judge.
        guard Self.knownFormats.contains(head.version_format) else { throw Refusal.unknownFormat(head.version_format) }
        guard let body = try? decoder.decode(Body.self, from: json),
              Self.isHexadecimal(body.empreinte, count: 32),
              body.medias.allSatisfy({ Self.isHexadecimal($0.sha256, count: 64) && Self.isFileExtension($0.extension) })
        else { throw Refusal.unreadable }
        format = head.version_format
        kanevasVersion = body.version_kanevas
        fingerprint = body.empreinte
        sessionKey = body.seance.cle
        title = body.seance.titre
        media = body.medias.map {
            Medium(sha256: $0.sha256, size: $0.taille, type: $0.type, fileExtension: $0.extension, address: $0.adresse)
        }
        gaps = body.manques.map { Gap(what: $0.quoi, key: $0.cle, place: $0.ou) }
    }

    /// Prints and extensions become file names: nothing that could name another folder is let in.
    private static func isHexadecimal(_ text: String, count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func isFileExtension(_ text: String) -> Bool {
        text.utf8.count <= 16 && text.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }

    // MARK: The JSON, with the names of the contract

    private struct Head: Decodable { let version_format: Int }

    private struct Body: Decodable {
        struct Session: Decodable { let cle: String; let titre: String }
        struct Media: Decodable {
            let sha256: String; let taille: UInt64; let type: String; let `extension`: String; let adresse: String
        }
        struct Missing: Decodable { let quoi: String; let cle: String; let ou: String }
        let version_kanevas: String
        let empreinte: String
        let seance: Session
        let medias: [Media]
        let manques: [Missing]
    }
}
