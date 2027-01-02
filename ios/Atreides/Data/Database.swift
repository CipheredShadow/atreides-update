import Foundation
import SQLite3

/// The library's database. Any thread may use it, one at a time.
final class Database: @unchecked Sendable {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// In memory if there is no `url`.
    init(url: URL?, migrations: [String]) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url?.path ?? ":memory:", &handle, flags, nil) == SQLITE_OK else { throw problem() }
        try run("PRAGMA foreign_keys = ON")
        _ = try rows("PRAGMA journal_mode = WAL")
        let version = try rows("PRAGMA user_version").first?.int("user_version") ?? 0
        for (index, migration) in migrations.enumerated().dropFirst(version) {
            try transaction {
                try script(migration)
                try script("PRAGMA user_version = \(index + 1)")
            }
        }
    }

    deinit { sqlite3_close_v2(handle) }

    func script(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw problem() }
    }

    /// - Returns: the id of the last row that was added.
    @discardableResult
    func run(_ sql: String, _ values: Any?...) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        _ = try execute(sql, values)
        return sqlite3_last_insert_rowid(handle)
    }

    func rows(_ sql: String, _ values: Any?...) throws -> [Row] {
        lock.lock()
        defer { lock.unlock() }
        return try execute(sql, values)
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        // Called from inside another one, it is a part of that
        guard sqlite3_get_autocommit(handle) != 0 else { return try body() }
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String, _ values: [Any?]) throws -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw problem() }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() { bind(value, at: Int32(index + 1), of: statement) }

        var result: [Row] = []
        var names: [String: Int] = [:]
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return result
            case SQLITE_ROW:
                let columns = sqlite3_column_count(statement)
                if names.isEmpty {
                    for column in 0..<columns { names[String(cString: sqlite3_column_name(statement, column))] = Int(column) }
                }
                result.append(Row(names: names, values: (0..<columns).map { read($0, of: statement) }))
            default: throw problem()
            }
        }
    }

    private func bind(_ value: Any?, at index: Int32, of statement: OpaquePointer?) {
        switch value {
        case let value as Bool: sqlite3_bind_int64(statement, index, value ? 1 : 0)
        case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
        case let value as Int64: sqlite3_bind_int64(statement, index, value)
        case let value as Double: sqlite3_bind_double(statement, index, value)
        case let value as Date: sqlite3_bind_int64(statement, index, value.milliseconds)
        case let value as String: sqlite3_bind_text(statement, index, value, -1, Self.copied)
        default: sqlite3_bind_null(statement, index)
        }
    }

    private func read(_ column: Int32, of statement: OpaquePointer?) -> Any? {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER: sqlite3_column_int64(statement, column)
        case SQLITE_FLOAT: sqlite3_column_double(statement, column)
        case SQLITE_TEXT: String(cString: sqlite3_column_text(statement, column))
        default: nil
        }
    }

    private func problem() -> Problem { Problem(errorDescription: "Database: \(String(cString: sqlite3_errmsg(handle)))") }
}

struct Row {
    fileprivate let names: [String: Int]
    fileprivate let values: [Any?]

    private func value(_ name: String) -> Any? { names[name].flatMap { values[$0] } }

    func long(_ name: String) -> Int64? { value(name) as? Int64 }
    func int(_ name: String) -> Int? { long(name).map(Int.init) }
    func bool(_ name: String) -> Bool { long(name) == 1 }
    func double(_ name: String) -> Double? { value(name) as? Double ?? long(name).map(Double.init) }
    func text(_ name: String) -> String? { value(name) as? String }
    func date(_ name: String) -> Date? { long(name).map(Date.init(milliseconds:)) }
}

extension Date {
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}
