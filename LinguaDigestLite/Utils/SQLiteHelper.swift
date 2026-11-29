import Foundation
import SQLite3

/// Lightweight SQLite3 wrapper using the C API.
///
/// P0-01: All access to the single `sqlite3*` handle is serialized through a
/// recursive lock so that `execute` / `query` / `inTransaction` are safe to call
/// from the main thread, background TaskGroups and notification callbacks alike.
/// The lock is recursive on purpose: `inTransaction(_:)` opens a transaction
/// while holding the lock, and statements issued inside the block re-enter the
/// same lock instead of deadlocking.
class SQLiteHelper {
    private var db: OpaquePointer?
    private let path: String
    private let lock = NSRecursiveLock()

    init(path: String) throws {
        self.path = path
        let result = sqlite3_open(path, &db)
        guard result == SQLITE_OK else {
            let errMsg: String
            if let db, let cStr = sqlite3_errmsg(db) {
                errMsg = String(cString: cStr)
            } else {
                errMsg = "Unknown error"
            }
            sqlite3_close(db)
            db = nil
            throw SQLiteError.openFailed(errMsg)
        }
        // Wait up to 5s for a concurrent writer instead of returning SQLITE_BUSY.
        sqlite3_busy_timeout(db, 5000)
        // Enable WAL mode for better concurrent read performance.
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA foreign_keys=ON")
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Execute

    @discardableResult
    func execute(_ sql: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.databaseNotOpen }
        var errMsg: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if result != SQLITE_OK {
            let message: String
            if let errMsg {
                message = String(cString: errMsg)
            } else {
                message = lastError
            }
            sqlite3_free(errMsg)
            throw SQLiteError.executionFailed(message)
        }
        return true
    }

    @discardableResult
    func execute(_ sql: String, params: [Any]) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.databaseNotOpen }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(lastError)
        }

        try bindParams(params, to: stmt)

        let result = sqlite3_step(stmt)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw SQLiteError.executionFailed(lastError)
        }
        return true
    }

    // MARK: - Query

    func query(_ sql: String) throws -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.databaseNotOpen }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(lastError)
        }

        return try readRows(stmt)
    }

    func query(_ sql: String, params: [Any]) throws -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw SQLiteError.databaseNotOpen }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(lastError)
        }

        try bindParams(params, to: stmt)
        return try readRows(stmt)
    }

    // MARK: - Transactions

    /// Runs `block` inside a single SQLite transaction. Nested calls are safe:
    /// the lock is recursive, and a transaction already in progress is reused
    /// (SQLite has no native nested transactions) instead of issuing a second
    /// BEGIN that would fail.
    func inTransaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw SQLiteError.databaseNotOpen }

        let alreadyInTransaction = sqlite3_get_autocommit(db) == 0
        if alreadyInTransaction {
            // Already inside a transaction (e.g. nested helper call) — just run
            // the block; the outermost transaction owns BEGIN/COMMIT/ROLLBACK.
            return try block()
        }

        try execute("BEGIN TRANSACTION")
        do {
            let result = try block()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: - Convenience

    var lastInsertRowId: Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return 0 }
        return sqlite3_last_insert_rowid(db)
    }

    var changes: Int {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return 0 }
        return Int(sqlite3_changes(db))
    }

    // MARK: - Backup & Integrity (P2-01)

    /// Writes a consistent, self-contained snapshot of this database to
    /// `destinationPath` via SQLite's `VACUUM INTO`. The online VACUUM merges
    /// the WAL into the destination, so the copy is safe to ship/AirDrop even
    /// while the app is running. Must run outside a transaction: the recursive
    /// lock serializes this against every other statement on the handle.
    @discardableResult
    func backup(to destinationPath: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw SQLiteError.databaseNotOpen }
        // VACUUM INTO takes a SQL literal, not a bound parameter. Escape single
        // quotes so a path can never break out of the literal.
        let escaped = destinationPath.replacingOccurrences(of: "'", with: "''")
        return try execute("VACUUM INTO '\(escaped)'")
    }

    /// `PRAGMA integrity_check` returns exactly one `ok` row for a healthy db.
    func isIntegrityOK() -> Bool {
        guard let rows = try? query("PRAGMA integrity_check") else { return false }
        guard rows.count == 1 else { return false }
        return (rows.first?["integrity_check"] as? String)?.lowercased() == "ok"
    }

    /// Verifies that a snapshot at `path` is a readable SQLite database with all
    /// required application tables, without touching the live connection.
    static func isRestorableSnapshot(at path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path),
              let probe = try? SQLiteHelper(path: path) else { return false }
        guard probe.isIntegrityOK() else { return false }
        guard let rows = try? probe.query(
            "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('feeds','articles','vocabulary','categories','saved_sentences')"
        ) else { return false }
        return Set(rows.compactMap { $0["name"] as? String }).count == 5
    }

    // MARK: - Private

    private var lastError: String {
        guard let db, let cStr = sqlite3_errmsg(db) else { return "Database not open" }
        return String(cString: cStr)
    }

    private func bindParams(_ params: [Any], to stmt: OpaquePointer?) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, param) in params.enumerated() {
            let i = Int32(index + 1)
            let result: Int32

            guard let value = unwrapOptional(param) else {
                result = sqlite3_bind_null(stmt, i)
                guard result == SQLITE_OK else {
                    throw SQLiteError.bindingFailed("Failed to bind param at index \(index): \(lastError)")
                }
                continue
            }

            switch value {
            case let val as String:
                result = sqlite3_bind_text(stmt, i, val, -1, transient)
            case let val as Int:
                result = sqlite3_bind_int64(stmt, i, Int64(val))
            case let val as Int64:
                result = sqlite3_bind_int64(stmt, i, val)
            case let val as Double:
                result = sqlite3_bind_double(stmt, i, val)
            case let val as Bool:
                result = sqlite3_bind_int(stmt, i, val ? 1 : 0)
            case is NSNull:
                result = sqlite3_bind_null(stmt, i)
            case let val as Data:
                result = val.withUnsafeBytes { ptr in
                    sqlite3_bind_blob(stmt, i, ptr.baseAddress, Int32(val.count), transient)
                }
            default:
                result = sqlite3_bind_text(stmt, i, "\(value)", -1, transient)
            }
            guard result == SQLITE_OK else {
                throw SQLiteError.bindingFailed("Failed to bind param at index \(index): \(lastError)")
            }
        }
    }

    private func unwrapOptional(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .optional else {
            return value
        }
        return mirror.children.first?.value
    }

    private func readRows(_ stmt: OpaquePointer?) throws -> [[String: Any]] {
        var rows: [[String: Any]] = []
        let columnCount = sqlite3_column_count(stmt)

        var stepResult = sqlite3_step(stmt)
        while stepResult == SQLITE_ROW {
            var row: [String: Any] = [:]
            for i in 0..<columnCount {
                let columnName = String(cString: sqlite3_column_name(stmt, i))
                let type = sqlite3_column_type(stmt, i)
                switch type {
                case SQLITE_INTEGER:
                    row[columnName] = sqlite3_column_int64(stmt, i)
                case SQLITE_FLOAT:
                    row[columnName] = sqlite3_column_double(stmt, i)
                case SQLITE_TEXT:
                    if let cString = sqlite3_column_text(stmt, i) {
                        row[columnName] = String(cString: cString)
                    }
                case SQLITE_BLOB:
                    if let blob = sqlite3_column_blob(stmt, i) {
                        let size = sqlite3_column_bytes(stmt, i)
                        row[columnName] = Data(bytes: blob, count: Int(size))
                    }
                case SQLITE_NULL:
                    row[columnName] = NSNull()
                default:
                    break
                }
            }
            rows.append(row)
            stepResult = sqlite3_step(stmt)
        }
        // P0-01: a loop ending for any reason other than SQLITE_DONE means the
        // statement failed mid-iteration (BUSY/ERROR/...). Never silently return
        // truncated or empty data.
        guard stepResult == SQLITE_DONE else {
            throw SQLiteError.executionFailed(lastError)
        }
        return rows
    }
}

// MARK: - Error Types

enum SQLiteError: LocalizedError {
    case openFailed(String)
    case databaseNotOpen
    case prepareFailed(String)
    case executionFailed(String)
    case bindingFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open database: \(msg)"
        case .databaseNotOpen: return "Database is not open"
        case .prepareFailed(let msg): return "Failed to prepare statement: \(msg)"
        case .executionFailed(let msg): return "Failed to execute statement: \(msg)"
        case .bindingFailed(let msg): return "Failed to bind parameters: \(msg)"
        }
    }
}
