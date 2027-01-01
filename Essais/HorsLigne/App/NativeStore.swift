import Foundation
import SQLite3

/// The system SQLite behind the bridge: one serial queue, WAL, synchronous=FULL (an answer means "on disk").
final class NativeStore {
    private var db: OpaquePointer?
    let queue = DispatchQueue(label: "essai.store")
    let path: String
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Essai", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        path = folder.appendingPathComponent("essai.sqlite").path
        queue.sync {
            sqlite3_open(path, &db)
            exec("PRAGMA journal_mode=WAL")
            exec("PRAGMA synchronous=FULL")
            exec("CREATE TABLE IF NOT EXISTS lignes (id INTEGER PRIMARY KEY, partie TEXT NOT NULL, rang INTEGER NOT NULL, entree TEXT NOT NULL)")
            exec("CREATE TABLE IF NOT EXISTS meta (cle TEXT PRIMARY KEY, valeur TEXT NOT NULL)")
        }
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }

    private func insert(_ rows: [[Any]]) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO lignes (id, partie, rang, entree) VALUES (?,?,?,?)", -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        for row in rows {
            guard row.count == 4, let id = row[0] as? NSNumber, let partie = row[1] as? String,
                  let rang = row[2] as? NSNumber, let entree = row[3] as? String else { return false }
            sqlite3_bind_int64(statement, 1, id.int64Value)
            sqlite3_bind_text(statement, 2, partie, -1, transient)
            sqlite3_bind_int64(statement, 3, rang.int64Value)
            sqlite3_bind_text(statement, 4, entree, -1, transient)
            guard sqlite3_step(statement) == SQLITE_DONE else { return false }
            sqlite3_reset(statement)
        }
        return true
    }

    /// Runs on the store queue. Returns (reply, error).
    func handle(_ message: [String: Any]) -> (Any?, String?) {
        switch message["type"] as? String {
        case "sql_synchro":
            let mode = (message["mode"] as? String) == "NORMAL" ? "NORMAL" : "FULL"
            return (exec("PRAGMA synchronous=\(mode)"), nil)
        case "sql_vider":
            return (exec("DELETE FROM lignes"), nil)
        case "sql_lot":
            guard let rows = message["lignes"] as? [[Any]] else { return (nil, "lignes missing") }
            exec("BEGIN IMMEDIATE")
            guard insert(rows) else { exec("ROLLBACK"); return (nil, String(cString: sqlite3_errmsg(db))) }
            return exec("COMMIT") ? (["ecrites": rows.count], nil) : (nil, String(cString: sqlite3_errmsg(db)))
        case "sql_lire":
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id, partie, rang, entree FROM lignes ORDER BY id", -1, &statement, nil) == SQLITE_OK else {
                return (nil, String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(statement) }
            var rows: [[Any]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                rows.append([sqlite3_column_int64(statement, 0), String(cString: sqlite3_column_text(statement, 1)),
                             sqlite3_column_int64(statement, 2), String(cString: sqlite3_column_text(statement, 3))])
            }
            return (rows, nil)
        case "sql_compte":
            var statement: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT count(*) FROM lignes", -1, &statement, nil)
            defer { sqlite3_finalize(statement) }
            return (sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int64(statement, 0) : -1, nil)
        case "meta_lire":
            var statement: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT valeur FROM meta WHERE cle = ?", -1, &statement, nil)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, (message["cle"] as? String) ?? "", -1, transient)
            return (sqlite3_step(statement) == SQLITE_ROW ? String(cString: sqlite3_column_text(statement, 0)) : NSNull(), nil)
        case "meta_ecrire":
            var statement: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO meta (cle, valeur) VALUES (?,?)", -1, &statement, nil)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, (message["cle"] as? String) ?? "", -1, transient)
            sqlite3_bind_text(statement, 2, (message["valeur"] as? String) ?? "", -1, transient)
            return (sqlite3_step(statement) == SQLITE_DONE, nil)
        default:
            return (nil, "unknown store message")
        }
    }
}
