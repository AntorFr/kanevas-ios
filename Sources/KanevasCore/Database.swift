import Foundation
import SQLite3

/// The system's SQLite, just enough for `TableStore`: one connection, texts bound and read by their bytes. One thread at a
/// time, the caller's care.
final class Database {
    /// What SQLite said. The code is its extended result code.
    struct Failure: Error, Equatable {
        let code: Int32
        let message: String
    }

    enum Value {
        case null
        case integer(Int64)
        case text(String)

        init(_ text: String?) { self = text.map(Value.text) ?? .null }
    }

    /// One row of a result, valid only while it is read.
    struct Row {
        fileprivate let statement: OpaquePointer

        func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        /// By its length, not up to a NUL: a text comes back byte for byte.
        func text(_ column: Int32) -> String? {
            guard let bytes = sqlite3_column_text(statement, column) else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
        }
    }

    private var handle: OpaquePointer?
    /// SQLite copies what is bound: the Swift text does not outlive the call.
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(file: URL) throws {
        let code = sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK else {
            let failure = failure(code)
            sqlite3_close_v2(handle)
            throw failure
        }
        sqlite3_extended_result_codes(handle, 1)
    }

    deinit { sqlite3_close_v2(handle) }

    /// Several statements without a value, such as a schema.
    func script(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure(code) }
    }

    func run(_ sql: String, _ values: Value...) throws { _ = try rows(sql, values) { _ in } }

    func all<Result>(_ sql: String, _ values: Value..., read: (Row) throws -> Result) throws -> [Result] {
        try rows(sql, values, read: read)
    }

    func first<Result>(_ sql: String, _ values: Value..., read: (Row) throws -> Result) throws -> Result? {
        try rows(sql, values, read: read).first
    }

    /// All of `work` or none of it. When this returns, it is on the disk.
    func transaction<Result>(_ work: () throws -> Result) throws -> Result {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try script("COMMIT")
            return result
        } catch {
            // Some failures (a full disk) have already rolled back; a second one is then refused, and that is fine.
            if sqlite3_get_autocommit(handle) == 0 { try? script("ROLLBACK") }
            throw error
        }
    }

    private func rows<Result>(_ sql: String, _ values: [Value], read: (Row) throws -> Result) throws -> [Result] {
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { throw failure(code) }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            let code: Int32
            switch value {
            case .null: code = sqlite3_bind_null(statement, place)
            case .integer(let number): code = sqlite3_bind_int64(statement, place, number)
            case .text(var text):
                code = text.withUTF8 {
                    // An empty buffer may have no address, which SQLite would read as NULL.
                    $0.withMemoryRebound(to: CChar.self) {
                        sqlite3_bind_text(statement, place, $0.baseAddress ?? UnsafePointer(bitPattern: 1), Int32($0.count), Self.copied)
                    }
                }
            }
            guard code == SQLITE_OK else { throw failure(code) }
        }
        var results: [Result] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: results.append(try read(Row(statement: statement)))
            case SQLITE_DONE: return results
            case let code: throw failure(code)
            }
        }
    }

    private func failure(_ code: Int32) -> Failure {
        Failure(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "no memory")
    }
}
