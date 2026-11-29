import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

public protocol SQLBindable {
    var sqlValue: SQLValue { get }
}

extension String: SQLBindable { public var sqlValue: SQLValue { .text(self) } }
extension Substring: SQLBindable { public var sqlValue: SQLValue { .text(String(self)) } }
extension Int: SQLBindable { public var sqlValue: SQLValue { .integer(Int64(self)) } }
extension Int64: SQLBindable { public var sqlValue: SQLValue { .integer(self) } }
extension Double: SQLBindable { public var sqlValue: SQLValue { .real(self) } }
extension Bool: SQLBindable { public var sqlValue: SQLValue { .integer(self ? 1 : 0) } }
extension Data: SQLBindable { public var sqlValue: SQLValue { .blob(self) } }
extension SQLValue: SQLBindable { public var sqlValue: SQLValue { self } }

public struct SQLRow: Sendable {
    public let columns: [String]
    public let values: [SQLValue]

    public subscript(_ i: Int) -> SQLValue { values[i] }

    public func string(_ i: Int) -> String? {
        switch values[i] {
        case .text(let s): return s
        case .integer(let n): return String(n)
        case .real(let d): return String(d)
        default: return nil
        }
    }

    public func int64(_ i: Int) -> Int64? {
        switch values[i] {
        case .integer(let n): return n
        case .real(let d): return Int64(d)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public func int(_ i: Int) -> Int? { int64(i).map { Int($0) } }

    public func double(_ i: Int) -> Double? {
        switch values[i] {
        case .real(let d): return d
        case .integer(let n): return Double(n)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public func isNull(_ i: Int) -> Bool {
        if case .null = values[i] { return true }
        return false
    }
}

public struct DatabaseError: Error, CustomStringConvertible, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

/// A thin, serialized wrapper over the system SQLite library. Every call takes a
/// recursive lock, so callers may nest `transaction` inside other calls.
public final class Database: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var transactionDepth = 0

    public init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &db, flags, nil) != SQLITE_OK {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close_v2(db)
            throw DatabaseError("open \(path): \(msg)")
        }
        handle = db
        sqlite3_busy_timeout(handle, 5000)
    }

    public static func inMemory() throws -> Database {
        try Database(path: ":memory:")
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func lastError() -> String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
    }

    private func prepare(_ sql: String, _ params: [SQLBindable?]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError("prepare failed: \(lastError()) — \(sql)")
        }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            let value = p?.sqlValue ?? .null
            let rc: Int32
            switch value {
            case .null: rc = sqlite3_bind_null(stmt, idx)
            case .integer(let n): rc = sqlite3_bind_int64(stmt, idx, n)
            case .real(let d): rc = sqlite3_bind_double(stmt, idx, d)
            case .text(let s): rc = sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case .blob(let data):
                rc = data.withUnsafeBytes { buf in
                    sqlite3_bind_blob(stmt, idx, buf.baseAddress, Int32(data.count), SQLITE_TRANSIENT)
                }
            }
            if rc != SQLITE_OK {
                sqlite3_finalize(stmt)
                throw DatabaseError("bind failed: \(lastError())")
            }
        }
        return stmt
    }

    /// Run a statement that returns no rows. Returns the number of changed rows.
    @discardableResult
    public func execute(_ sql: String, _ params: [SQLBindable?] = []) throws -> Int {
        try withLock {
            let stmt = try prepare(sql, params)
            defer { sqlite3_finalize(stmt) }
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
                throw DatabaseError("execute failed: \(lastError()) — \(sql)")
            }
            return Int(sqlite3_changes(handle))
        }
    }

    /// Run several semicolon-separated statements.
    public func executeBatch(_ sql: String) throws {
        try withLock {
            var err: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
                let msg = err.map { String(cString: $0) } ?? lastError()
                sqlite3_free(err)
                throw DatabaseError("batch failed: \(msg)")
            }
        }
    }

    public func query(_ sql: String, _ params: [SQLBindable?] = []) throws -> [SQLRow] {
        try withLock {
            let stmt = try prepare(sql, params)
            defer { sqlite3_finalize(stmt) }
            let count = Int(sqlite3_column_count(stmt))
            let columns = (0..<count).map { String(cString: sqlite3_column_name(stmt, Int32($0))) }
            var rows: [SQLRow] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw DatabaseError("query failed: \(lastError()) — \(sql)") }
                var values: [SQLValue] = []
                values.reserveCapacity(count)
                for i in 0..<count {
                    let ci = Int32(i)
                    switch sqlite3_column_type(stmt, ci) {
                    case SQLITE_INTEGER: values.append(.integer(sqlite3_column_int64(stmt, ci)))
                    case SQLITE_FLOAT: values.append(.real(sqlite3_column_double(stmt, ci)))
                    case SQLITE_TEXT: values.append(.text(String(cString: sqlite3_column_text(stmt, ci))))
                    case SQLITE_BLOB:
                        let n = Int(sqlite3_column_bytes(stmt, ci))
                        if let p = sqlite3_column_blob(stmt, ci) { values.append(.blob(Data(bytes: p, count: n))) }
                        else { values.append(.blob(Data())) }
                    default: values.append(.null)
                    }
                }
                rows.append(SQLRow(columns: columns, values: values))
            }
            return rows
        }
    }

    public func queryRow(_ sql: String, _ params: [SQLBindable?] = []) throws -> SQLRow? {
        try query(sql, params).first
    }

    public func scalarString(_ sql: String, _ params: [SQLBindable?] = []) throws -> String? {
        try queryRow(sql, params)?.string(0)
    }

    public func scalarInt(_ sql: String, _ params: [SQLBindable?] = []) throws -> Int? {
        try queryRow(sql, params)?.int(0)
    }

    public func exists(_ sql: String, _ params: [SQLBindable?] = []) throws -> Bool {
        try queryRow(sql, params) != nil
    }

    /// Run `body` inside a transaction; nested calls join the outer transaction.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try withLock {
            if transactionDepth > 0 {
                transactionDepth += 1
                defer { transactionDepth -= 1 }
                return try body()
            }
            try executeBatch("BEGIN")
            transactionDepth = 1
            defer { transactionDepth = 0 }
            do {
                let result = try body()
                try executeBatch("COMMIT")
                return result
            } catch {
                try? executeBatch("ROLLBACK")
                throw error
            }
        }
    }

    public var userVersion: Int {
        get { (try? scalarInt("PRAGMA user_version")) ?? 0 }
        set { try? executeBatch("PRAGMA user_version = \(newValue)") }
    }

    public func columnExists(table: String, column: String) throws -> Bool {
        try exists("SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2", [table, column])
    }
}

public func nowMillis() -> Int64 {
    Int64((Date().timeIntervalSince1970 * 1000).rounded())
}
