import Foundation
import SQLite3

struct DatabaseError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum SQLValue {
    case text(String)
    case integer(Int64)
    case real(Double)
    case blob(Data)
    case null
}

/// A small wrapper around the SQLite that comes with macOS. Use it from one thread at a time.
final class Database {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        guard sqlite3_open(path, &handle) == SQLITE_OK else {
            let error = lastError
            sqlite3_close(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }

    private var lastError: DatabaseError {
        DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Out of memory")
    }

    /// Runs one statement and calls `onRow` for each row it returns.
    func run(_ sql: String, _ values: [SQLValue] = [], onRow: (Row) -> Void = { _ in }) throws {
        let statement = try prepare(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        // Tells SQLite to make its own copy of the text or data.
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status =
                switch value {
                case .text(let text): sqlite3_bind_text(statement, index, text, -1, copy)
                case .integer(let number): sqlite3_bind_int64(statement, index, number)
                case .real(let number): sqlite3_bind_double(statement, index, number)
                case .blob(let data):
                    data.withUnsafeBytes {
                        sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), copy)
                    }
                case .null: sqlite3_bind_null(statement, index)
                }
            guard status == SQLITE_OK else { throw lastError }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: onRow(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw lastError
            }
        }
    }

    /// Runs several statements so that either all of them take effect or none do.
    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let statement = statements[sql] { return statement }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw lastError }
        statements[sql] = statement
        return statement
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
        func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func blob(_ column: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }
}
