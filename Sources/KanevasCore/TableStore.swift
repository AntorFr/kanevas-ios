import CryptoKit
import Foundation

/// The sessions the device holds, and what was played on them (AD-table-8): packages, parties, states and journal in one
/// SQLite file, media beside it, each file named by its SHA-256 print.
///
/// It holds no game rule. A package, an entry, its public part and a state document are texts, given back byte for byte;
/// a refusal is a `BridgeRefusal`, anything else thrown is a failure of the device. One thread at a time, the caller's care.
public final class TableStore {
    /// A session of the device: a package, its lease if it was taken away, the party played under that lease.
    public struct Session: Equatable {
        public let universe: Int64
        public let key: String
        public let title: String
        public let fingerprint: String
        public let format: Int64
        public let kanevasVersion: String
        public let downloadedAt: String
        public let mediaExpected: Int
        public let mediaPresent: Int
        public let gaps: Int64
        /// The lease as the server told it, its JSON text.
        public let lease: String?
        public let party: String?
    }

    public enum LeaseStatus: String {
        case active = "actif"
        case endAsked = "fin_demandee"
        case returned = "rendu"
        case broken = "rompu"

        /// The server gave the pen back to itself: nothing is played here under this lease any more.
        public var isOver: Bool { self == .returned || self == .broken }
    }

    public enum Origin: String {
        case package = "paquet"
        case here = "ici"
    }

    /// One session taken away under one lease.
    public struct Party: Equatable {
        public let key: String
        public let universe: Int64
        public let session: String
        public let pen: String
        public let fingerprint: String
        public let version: Int64
        public let lastN: Int64
        public let startRank: Int64
        public let lastRank: Int64
        public let uploadedRank: Int64
        public let toUpload: Int64
        public let lease: LeaseStatus
    }

    public struct Line {
        public let rank: Int64
        public let id: String
        public let entry: String
        public let publicPart: String?
        public let origin: Origin
    }

    /// What a party starts from, cut out of the package by the page.
    public struct NewParty {
        public let key: String
        public let universe: Int64
        public let session: String
        public let fingerprint: String
        public let pen: String
        public let startRank: Int64
        public let lastN: Int64
        public let states: [String: String]
        /// The journal of the package.
        public let journal: [Entry]
    }

    public struct Entry {
        public let rank: Int64
        /// Its number under the pen of this device; nil for an entry of the package.
        public let n: Int64?
        public let id: String
        public let text: String
        public let publicPart: String?
    }

    /// One gesture of the game master: what is filed together or not at all.
    public struct Gesture {
        public let party: String
        /// The version of the party the page had read.
        public let version: Int64
        public let entries: [Entry]
        /// The documents of the spaces the gesture touched, and of no other.
        public let states: [String: String]
        public let mark: Mark?
    }

    /// The prints of the states after entry `afterN`, sent at the upload.
    public struct Mark: Equatable {
        public let afterN: Int64
        public let prints: String
    }

    /// The base was written by a newer app: it is left as it is.
    public struct NewerBase: Error { public let version: Int64 }

    private static let version: Int64 = 2
    private let database: Database
    private let mediaFolder: URL

    /// Opens the base of that folder, or lays an empty one. Never `Caches`: the system empties it.
    public init(folder: URL) throws {
        mediaFolder = folder.appendingPathComponent("medias", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
        // The server has the media; what was played, in the base, is backed up.
        var media = mediaFolder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try media.setResourceValues(values)

        database = try Database(file: folder.appendingPathComponent("table.sqlite"))
        // A gesture is answered once it is on the disk: FULL syncs at each commit, and only `fullfsync` empties the
        // disk's own cache.
        try database.script("""
        PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA fullfsync = ON; PRAGMA checkpoint_fullfsync = ON;
        PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 2000;
        """)
        try database.transaction {
            let found = try database.first("PRAGMA user_version") { $0.integer(0) } ?? 0
            guard found <= Self.version else { throw NewerBase(version: found) }
            if found < 1 { try database.script(Self.schema) }
            if found < 2 { try database.script(Self.askedLeases) }
        }
    }

    /// Names of the session model (§ 11.3) and of the contract of the bridge. A change of it is a new version, with its
    /// migration: a game may be under way on the device.
    private static let schema = """
    CREATE TABLE paquets (
      empreinte TEXT PRIMARY KEY, univers INTEGER NOT NULL, seance TEXT NOT NULL, titre TEXT NOT NULL,
      version_format INTEGER NOT NULL, version_kanevas TEXT NOT NULL, manques INTEGER NOT NULL, descendu_le TEXT NOT NULL,
      bail TEXT, plume TEXT, paquet TEXT NOT NULL
    ) STRICT;
    CREATE TABLE medias_paquets (
      empreinte TEXT NOT NULL REFERENCES paquets (empreinte) ON DELETE CASCADE, sha256 TEXT NOT NULL,
      taille INTEGER NOT NULL, type TEXT NOT NULL, PRIMARY KEY (empreinte, sha256)
    ) STRICT;
    CREATE INDEX medias_paquets_sha256 ON medias_paquets (sha256);
    CREATE TABLE parties (
      cle TEXT PRIMARY KEY, univers INTEGER NOT NULL, seance TEXT NOT NULL, plume TEXT NOT NULL,
      empreinte_paquet TEXT NOT NULL REFERENCES paquets (empreinte), version INTEGER NOT NULL, dernier_n INTEGER NOT NULL,
      rang_depart INTEGER NOT NULL, dernier_rang INTEGER NOT NULL, rang_remonte INTEGER NOT NULL,
      statut_bail TEXT NOT NULL CHECK (statut_bail IN ('actif', 'fin_demandee', 'rendu', 'rompu'))
    ) STRICT;
    CREATE TABLE etats (
      partie TEXT NOT NULL REFERENCES parties (cle), espace TEXT NOT NULL, doc TEXT NOT NULL, PRIMARY KEY (partie, espace)
    ) STRICT;
    CREATE TABLE journal (
      partie TEXT NOT NULL REFERENCES parties (cle), rang INTEGER NOT NULL, n INTEGER, id TEXT NOT NULL, entree TEXT NOT NULL,
      public TEXT, origine TEXT NOT NULL CHECK (origine IN ('paquet', 'ici')),
      PRIMARY KEY (partie, rang), UNIQUE (partie, id)
    ) STRICT;
    CREATE TABLE reperes (
      partie TEXT NOT NULL REFERENCES parties (cle), apres_n INTEGER NOT NULL, empreintes TEXT NOT NULL,
      PRIMARY KEY (partie, apres_n)
    ) STRICT;
    PRAGMA user_version = 1;
    """

    /// The package a lease was asked on, until the server's answer is known: the answer may be lost and the lease taken.
    private static let askedLeases = """
    ALTER TABLE paquets ADD COLUMN bail_demande INTEGER NOT NULL DEFAULT 0;
    PRAGMA user_version = 2;
    """

    // MARK: Packages

    /// Files a package as the server gave it, last of a download. Filed again, it keeps its lease and its party.
    @discardableResult
    public func file(package text: String, universe: Int64, at date: Date) throws -> PackageManifest {
        let manifest = try PackageManifest(json: Data(text.utf8))
        try database.transaction {
            try database.run("""
            INSERT INTO paquets (empreinte, univers, seance, titre, version_format, version_kanevas, manques, descendu_le, paquet)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (empreinte) DO UPDATE SET
              version_kanevas = excluded.version_kanevas, descendu_le = excluded.descendu_le, paquet = excluded.paquet
            """, .text(manifest.fingerprint), .integer(universe), .text(manifest.sessionKey), .text(manifest.title),
                 .integer(Int64(manifest.format)), .text(manifest.kanevasVersion), .integer(Int64(manifest.gaps.count)),
                 .text(Self.stamp.string(from: date)), .text(text))
            for medium in manifest.media {
                try database.run("INSERT OR IGNORE INTO medias_paquets (empreinte, sha256, taille, type) VALUES (?, ?, ?, ?)",
                                 .text(manifest.fingerprint), .text(medium.sha256), .integer(Int64(medium.size)),
                                 .text(medium.type))
            }
        }
        return manifest
    }

    /// Files the lease the server gave on a package, as it told it.
    public func file(lease text: String, of fingerprint: String) throws {
        struct Lease: Decodable { let bail: String }
        let pen = try JSONDecoder().decode(Lease.self, from: Data(text.utf8)).bail
        try database.transaction {
            try requirePackage(fingerprint)
            try database.run("UPDATE paquets SET bail = ?, plume = ?, bail_demande = 0 WHERE empreinte = ?", .text(text),
                             .text(pen), .text(fingerprint))
        }
    }

    /// Notes that the lease of a session is being asked on this package, or that nothing is asked any more (nil).
    public func note(leaseAskedOn fingerprint: String?, universe: Int64, session: String) throws {
        try database.run("UPDATE paquets SET bail_demande = (empreinte IS ?) WHERE univers = ? AND seance = ?",
                         .init(fingerprint), .integer(universe), .text(session))
    }

    /// The package the lease of a session was asked on, when the answer never came.
    public func leaseAsked(universe: Int64, session: String) throws -> String? {
        try database.first("SELECT empreinte FROM paquets WHERE univers = ? AND seance = ? AND bail_demande = 1",
                           .integer(universe), .text(session)) { $0.text(0) ?? "" }
    }

    /// The copy of a session this device holds the pen of: the one being played, or about to be. Nil once the lease is over.
    public func held(universe: Int64, session: String) throws -> Session? {
        let copy = try sessions().first { $0.universe == universe && $0.key == session && $0.lease != nil }
        guard let party = try copy?.party.map(party) else { return copy }
        return party.lease.isOver ? nil : copy
    }

    /// Most recent first, but for this: among the copies of one session, the one whose lease holds goes before the others,
    /// so that a session downloaded again never hides the game under way. Under a lease, the party is the one of that lease:
    /// another pen has its own.
    public func sessions() throws -> [Session] {
        var order: [String] = [], copies: [String: [Session]] = [:]
        for copy in try packages() {
            let name = "\(copy.universe).\(copy.key)"
            if copies[name] == nil { order.append(name) }
            copies[name, default: []].append(copy)
        }
        return try order.flatMap { name in
            let all = copies[name] ?? []
            let playing = try all.filter { copy in
                guard copy.lease != nil else { return false }
                return try copy.party.map { try !self.party($0).lease.isOver } ?? true
            }
            return playing + all.filter { !playing.contains($0) }
        }
    }

    private func packages() throws -> [Session] {
        try database.all("""
        SELECT univers, seance, titre, empreinte, version_format, version_kanevas, descendu_le, manques, bail,
          (SELECT cle FROM parties WHERE empreinte_paquet = p.empreinte AND (p.plume IS NULL OR parties.plume = p.plume)
           ORDER BY parties.rowid DESC LIMIT 1)
        FROM paquets AS p ORDER BY descendu_le DESC, rowid DESC
        """) { row in
            let fingerprint = row.text(3) ?? ""
            let media = try self.media(of: fingerprint)
            return Session(universe: row.integer(0), key: row.text(1) ?? "", title: row.text(2) ?? "", fingerprint: fingerprint,
                           format: row.integer(4), kanevasVersion: row.text(5) ?? "", downloadedAt: row.text(6) ?? "",
                           mediaExpected: media.count, mediaPresent: media.filter(\.present).count,
                           gaps: row.integer(7), lease: row.text(8), party: row.text(9))
        }
    }

    public func package(_ fingerprint: String) throws -> String {
        let text = try database.first("SELECT paquet FROM paquets WHERE empreinte = ?", .text(fingerprint)) { $0.text(0) }
        guard let text = text ?? nil else { throw BridgeRefusal.unknownPackage }
        return text
    }

    /// Removes a package, what was played on it, and the media no other package lists. Refused while a lease holds, or while
    /// the server lacks a single entry: a game leaves this device only once it is elsewhere.
    public func remove(package fingerprint: String) throws {
        try database.transaction {
            try requirePackage(fingerprint)
            let parties = try database.all("SELECT cle FROM parties WHERE empreinte_paquet = ?", .text(fingerprint)) {
                $0.text(0) ?? ""
            }.map(party)
            guard parties.allSatisfy({ $0.lease.isOver && $0.toUpload == 0 }) else { throw BridgeRefusal.partyExists }
            // A lease with no party yet: the server still says this device holds the session.
            let pen = try database.first("SELECT plume FROM paquets WHERE empreinte = ?", .text(fingerprint)) { $0.text(0) } ?? nil
            guard pen == nil || parties.contains(where: { $0.pen == pen }) else { throw BridgeRefusal.partyExists }
            let own = try database.all("""
            SELECT sha256 FROM medias_paquets WHERE empreinte = ?1
            EXCEPT SELECT sha256 FROM medias_paquets WHERE empreinte <> ?1
            """, .text(fingerprint)) { $0.text(0) ?? "" }
            for party in parties {
                for table in ["etats", "journal", "reperes"] {
                    try database.run("DELETE FROM \(table) WHERE partie = ?", .text(party.key))
                }
                try database.run("DELETE FROM parties WHERE cle = ?", .text(party.key))
            }
            try database.run("DELETE FROM paquets WHERE empreinte = ?", .text(fingerprint))
            // The files before the commit: cut between the two, the package is still listed, with its media missing, and can
            // be removed again. The other way round would leave files nothing names.
            for print in own {
                do { try FileManager.default.removeItem(at: mediumURL(print)) } catch CocoaError.fileNoSuchFile {}
            }
        }
    }

    private func requirePackage(_ fingerprint: String) throws {
        guard try database.first("SELECT 1 FROM paquets WHERE empreinte = ?", .text(fingerprint), read: { _ in true }) != nil else {
            throw BridgeRefusal.unknownPackage
        }
    }

    // MARK: Media

    /// Takes in the bytes of a medium, moved from `file`. They must be those of the print: a cut download is refused here,
    /// so that a file of the right name is a whole one.
    public func keep(mediumAt file: URL, as print: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
            hash.update(data: chunk)
            return true
        }) {}
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == print else { throw CocoaError(.fileReadCorruptFile) }
        let place = mediumURL(print)
        guard !FileManager.default.fileExists(atPath: place.path) else { return try FileManager.default.removeItem(at: file) }
        try FileManager.default.moveItem(at: file, to: place)
    }

    /// The medium of that print, if a package of the device lists it and its bytes are there, whole.
    public func medium(_ print: String) throws -> LocalFile? {
        let listed = try database.first("SELECT taille, type FROM medias_paquets WHERE sha256 = ? LIMIT 1", .text(print)) {
            LocalFile(url: self.mediumURL(print), size: UInt64($0.integer(0)), type: $0.text(1) ?? "")
        }
        guard let listed, isPresent(print, size: Int64(listed.size)) else { return nil }
        return listed
    }

    /// The prints of the media a package lists and the device lacks.
    public func missingMedia(of fingerprint: String) throws -> [String] {
        try requirePackage(fingerprint)
        return try media(of: fingerprint).filter { !$0.present }.map(\.print)
    }

    private func media(of fingerprint: String) throws -> [(print: String, present: Bool)] {
        try database.all("SELECT sha256, taille FROM medias_paquets WHERE empreinte = ? ORDER BY sha256", .text(fingerprint)) {
            let print = $0.text(0) ?? ""
            return (print, self.isPresent(print, size: $0.integer(1)))
        }
    }

    private func isPresent(_ print: String, size: Int64) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: mediumURL(print).path)
        return (attributes?[.size] as? NSNumber)?.int64Value == size
    }

    func mediumURL(_ print: String) -> URL { mediaFolder.appendingPathComponent(print) }

    // MARK: Parties

    /// Lays a party, or finds it as it is when it is already there. Returns its version.
    public func create(_ party: NewParty) throws -> Int64 {
        try database.transaction {
            let there = try database.first("SELECT empreinte_paquet, version FROM parties WHERE cle = ?", .text(party.key)) {
                (fingerprint: $0.text(0), version: $0.integer(1))
            }
            if let there {
                guard there.fingerprint == party.fingerprint else { throw BridgeRefusal.partyExists }
                return there.version
            }
            try requirePackage(party.fingerprint)
            let lastRank = party.journal.map(\.rank).max() ?? party.startRank
            try database.run("INSERT INTO parties VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?)", .text(party.key),
                             .integer(party.universe), .text(party.session), .text(party.pen), .text(party.fingerprint),
                             .integer(party.lastN), .integer(party.startRank), .integer(lastRank), .integer(party.startRank),
                             .text(LeaseStatus.active.rawValue))
            try file(party.states, of: party.key)
            try file(party.journal, from: .package, of: party.key)
            return 0
        }
    }

    public func party(_ key: String) throws -> Party {
        let party = try database.first("""
        SELECT univers, seance, plume, empreinte_paquet, version, dernier_n, rang_depart, dernier_rang, rang_remonte,
          (SELECT count(*) FROM journal WHERE partie = cle AND origine = 'ici' AND rang > rang_remonte), statut_bail
        FROM parties WHERE cle = ?
        """, .text(key)) {
            Party(key: key, universe: $0.integer(0), session: $0.text(1) ?? "", pen: $0.text(2) ?? "",
                  fingerprint: $0.text(3) ?? "", version: $0.integer(4), lastN: $0.integer(5), startRank: $0.integer(6),
                  lastRank: $0.integer(7), uploadedRank: $0.integer(8), toUpload: $0.integer(9),
                  lease: $0.text(10).flatMap(LeaseStatus.init) ?? .broken)
        }
        guard let party else { throw BridgeRefusal.unknownParty }
        return party
    }

    /// Every state document of a party, by space.
    public func states(of key: String) throws -> [String: String] {
        let states = try database.all("SELECT espace, doc FROM etats WHERE partie = ?", .text(key)) {
            ($0.text(0) ?? "", $0.text(1) ?? "")
        }
        return Dictionary(uniqueKeysWithValues: states)
    }

    public func journal(of key: String, after rank: Int64, limit: Int64) throws -> [Line] {
        try database.all("""
        SELECT rang, id, entree, public, origine FROM journal WHERE partie = ? AND rang > ? ORDER BY rang LIMIT ?
        """, .text(key), .integer(rank), .integer(limit)) {
            Line(rank: $0.integer(0), id: $0.text(1) ?? "", entry: $0.text(2) ?? "", publicPart: $0.text(3),
                 origin: $0.text(4).flatMap(Origin.init) ?? .here)
        }
    }

    /// Files one gesture and returns the new version of the party, once all of it is on the disk.
    public func write(_ gesture: Gesture) throws -> Int64 {
        try database.transaction {
            let party = try self.party(gesture.party)
            // First of all: the page sends again a gesture whose answer it lost, whatever happened to the party since.
            if try isFiled(gesture) { return party.version }
            guard party.lease == .active else { throw BridgeRefusal.lockedParty }
            guard gesture.version == party.version else { throw BridgeRefusal.staleParty }
            // What follows is a fault of the page, not a race: a gap in the ranks or the numbers could never be uploaded.
            for (index, entry) in gesture.entries.enumerated() {
                let step = Int64(index) + 1
                guard entry.rank == party.lastRank + step, entry.n == party.lastN + step,
                      entry.id == "\(party.pen).\(party.lastN + step)" else { throw BridgeRefusal.failed }
            }
            try file(gesture.entries, from: .here, of: party.key)
            try file(gesture.states, of: party.key)
            if let mark = gesture.mark {
                try database.run("INSERT INTO reperes (partie, apres_n, empreintes) VALUES (?, ?, ?)", .text(party.key),
                                 .integer(mark.afterN), .text(mark.prints))
            }
            let count = Int64(gesture.entries.count)
            try database.run("""
            UPDATE parties SET version = version + 1, dernier_n = dernier_n + ?2, dernier_rang = dernier_rang + ?2 WHERE cle = ?1
            """, .text(party.key), .integer(count))
            beforeCommit?()
            return party.version + 1
        }
    }

    /// The tests copy the files here, as a kill of the app would leave them.
    var beforeCommit: (() -> Void)?

    /// Compared by SQLite, byte for byte: Swift takes two spellings of an accent for the same text.
    private func isFiled(_ gesture: Gesture) throws -> Bool {
        try gesture.entries.allSatisfy { entry in
            try database.first("SELECT 1 FROM journal WHERE partie = ? AND rang = ? AND id = ? AND entree = ? AND public IS ?",
                               .text(gesture.party), .integer(entry.rank), .text(entry.id), .text(entry.text),
                               .init(entry.publicPart)) { _ in true } != nil
        }
    }

    private func file(_ entries: [Entry], from origin: Origin, of party: String) throws {
        for entry in entries {
            try database.run("INSERT INTO journal (partie, rang, n, id, entree, public, origine) VALUES (?, ?, ?, ?, ?, ?, ?)",
                             .text(party), .integer(entry.rank), entry.n.map(Database.Value.integer) ?? .null, .text(entry.id),
                             .text(entry.text), .init(entry.publicPart), .text(origin.rawValue))
        }
    }

    private func file(_ states: [String: String], of party: String) throws {
        for (space, document) in states {
            try database.run("""
            INSERT INTO etats (partie, espace, doc) VALUES (?, ?, ?) ON CONFLICT (partie, espace) DO UPDATE SET doc = excluded.doc
            """, .text(party), .text(space), .text(document))
        }
    }

    // MARK: For the upload

    /// What was played here and the server has not acknowledged, in order, as it was filed.
    public func waiting(of key: String, limit: Int64) throws -> [Entry] {
        try database.all("""
        SELECT rang, n, id, entree, public FROM journal
        WHERE partie = ?1 AND origine = 'ici' AND rang > (SELECT rang_remonte FROM parties WHERE cle = ?1) ORDER BY rang LIMIT ?2
        """, .text(key), .integer(limit)) {
            Entry(rank: $0.integer(0), n: $0.integer(1), id: $0.text(2) ?? "", text: $0.text(3) ?? "", publicPart: $0.text(4))
        }
    }

    public func marks(of key: String) throws -> [Mark] {
        try database.all("SELECT apres_n, empreintes FROM reperes WHERE partie = ? ORDER BY apres_n", .text(key)) {
            Mark(afterN: $0.integer(0), prints: $0.text(1) ?? "")
        }
    }

    /// The server holds the entries of this party up to number `n`. It may be less than what it had acknowledged: what it lost
    /// is sent again.
    public func follow(_ key: String, acknowledged n: Int64) throws {
        let party = try party(key)
        // Every entry written here has its number, one after the other: the last ones, whatever the package held before.
        let rank = party.lastRank - (party.lastN - min(n, party.lastN))
        try follow(key, uploadedRank: max(party.startRank, rank))
    }

    /// What an upload changes: how far the server has it, and where the lease stands. Only an active lease writes.
    public func follow(_ key: String, uploadedRank: Int64? = nil, lease: LeaseStatus? = nil) throws {
        try database.transaction {
            let party = try self.party(key)
            try database.run("UPDATE parties SET rang_remonte = ?, statut_bail = ? WHERE cle = ?",
                             .integer(uploadedRank ?? party.uploadedRank), .text((lease ?? party.lease).rawValue), .text(key))
        }
    }

    /// Always the same width, in UTC: the texts sort as the dates do.
    private static let stamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
