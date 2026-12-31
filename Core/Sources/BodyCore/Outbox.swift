import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

public struct StoreError: Error, CustomStringConvertible { public var description: String }

/// Events waiting for the server, in one SQLite file in the App Group. The app, its widget and its intents are
/// separate processes: each call opens the file, does one short transaction and closes it, so a process that
/// iOS suspends never holds a lock.
///
/// Only the app creates or upgrades the table (`owner: true`). If an extension finds it missing or of another
/// version, the event becomes a small file beside it, which the app takes in the next time it runs.
public struct Outbox: Sendable {
    public enum State: String, Sendable {
        case waiting
        case done
        /// The server said no. Kept and shown until dismissed; never sent again.
        case refused
        /// Taken back before it was ever sent.
        case cancelled
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var event: Event
        public var state: State
        public var attempts: Int
        /// What the server answered, or what went wrong.
        public var message: String?
        public var id: UUID { event.id }
    }

    static let schemaVersion: Int32 = 1
    public static let keep: TimeInterval = 7 * 86_400

    let file: URL
    let dropped: URL

    public init(folder: URL, owner: Bool) throws {
        file = folder.appendingPathComponent("outbox.sqlite")
        dropped = folder.appendingPathComponent("outbox-dropped", isDirectory: true)
        try FileManager.default.createDirectory(at: dropped, withIntermediateDirectories: true)
        guard owner else { return }
        try Database.open(file, create: true) { db in
            // Not write-ahead logging: that keeps shared files open between calls.
            try db.run("PRAGMA journal_mode=TRUNCATE")
            let version = try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0
            guard version <= Self.schemaVersion else { throw StoreError(description: "This data was written by a newer version of the app.") }
            if version == 0 {
                try db.transaction {
                    try db.run("""
                        CREATE TABLE IF NOT EXISTS events (
                          seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, json TEXT NOT NULL,
                          state TEXT NOT NULL DEFAULT 'waiting', attempts INTEGER NOT NULL DEFAULT 0,
                          message TEXT, at REAL NOT NULL)
                        """)
                    try db.run("PRAGMA user_version = \(Self.schemaVersion)")
                }
            }
        }
        try takeInDropped()
    }

    private func open<T>(_ body: (Database) throws -> T) throws -> T {
        try Database.open(file, create: false) { db in
            guard try db.query("PRAGMA user_version", [], { $0.int(0) }).first == Int(Self.schemaVersion) else {
                throw StoreError(description: "The waiting list has not been set up by the app yet.")
            }
            return try body(db)
        }
    }

    private static func json(_ event: Event) throws -> String {
        String(decoding: try ISO.encoder().encode(event), as: UTF8.self)
    }

    /// Adding the same event again changes nothing.
    public func add(_ event: Event) throws {
        do {
            try open { db in try insert(event, db) }
        } catch {
            try Data(Self.json(event).utf8).write(to: dropped.appendingPathComponent("\(event.id).json"), options: .atomic)
        }
    }

    private func insert(_ event: Event, _ db: Database) throws {
        try db.run("INSERT OR IGNORE INTO events (id, json, at) VALUES (?, ?, ?)",
                   [.text(event.id.uuidString), .text(Self.json(event)), .real(event.capturedAt.timeIntervalSince1970)])
    }

    public func takeInDropped() throws {
        for url in try FileManager.default.contentsOfDirectory(at: dropped, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url), let event = try? JSONDecoder().decode(Event.self, from: data) {
                try open { db in try insert(event, db) }
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func rows(_ state: State? = nil, limit: Int = 200) throws -> [Row] {
        try open { db in
            try db.query("SELECT json, state, attempts, message FROM events \(state == nil ? "" : "WHERE state = ?") ORDER BY seq LIMIT \(limit)",
                         state.map { [.text($0.rawValue)] } ?? []) { row -> Row? in
                guard let event = try? JSONDecoder().decode(Event.self, from: Data((row.text(0) ?? "").utf8)),
                      let state = State(rawValue: row.text(1) ?? "") else { return nil }
                return Row(event: event, state: state, attempts: row.int(2), message: row.text(3))
            }.compactMap { $0 }
        }
    }

    public func row(_ id: UUID) throws -> Row? { try rows(limit: 5000).first { $0.id == id } }

    public func waiting() throws -> [Event] { try rows(.waiting).map(\.event) }

    public func count(_ state: State) throws -> Int {
        try open { try $0.query("SELECT count(*) FROM events WHERE state = ?", [.text(state.rawValue)]) { $0.int(0) }.first ?? 0 }
    }

    /// Takes back an event. One the server cannot have seen is simply cancelled; for any other, an undo event
    /// is added. Returns false when there is nothing to take back.
    @discardableResult
    public func undo(_ id: UUID, at now: Date = .now) throws -> Bool {
        let undo = Event(.undo(event: id), at: now)
        return try open { db in
            try db.transaction {
                let found = try db.query("SELECT state, attempts FROM events WHERE id = ?", [.text(id.uuidString)]) { ($0.text(0), $0.int(1)) }.first
                guard let (state, attempts) = found, state == State.waiting.rawValue || state == State.done.rawValue else { return false }
                if state == State.waiting.rawValue, attempts == 0 {
                    try db.run("UPDATE events SET state = 'cancelled', message = 'Undone' WHERE id = ?", [.text(id.uuidString)])
                } else {
                    try insert(undo, db)
                }
                return true
            }
        }
    }

    /// "Undo the last log" means one just made. Older ones are taken back by name, from the list.
    public static let undoLastWithin: TimeInterval = 2 * 3600

    /// The newest thing logged here that can still be taken back.
    public func lastUndoable(at now: Date = .now) throws -> Row? {
        try undoable().first.flatMap { now.timeIntervalSince($0.event.capturedAt) <= Self.undoLastWithin ? $0 : nil }
    }

    /// Newest first, without what was undone already.
    public func undoable(limit: Int = 20) throws -> [Row] {
        let all = try rows(limit: 5000)
        let undone = Set(all.compactMap { if case let .undo(id) = $0.event.body { id } else { nil } })
        return Array(all.reversed().filter { row in
            if case .undo = row.event.body { return false }
            return (row.state == .waiting || row.state == .done) && !undone.contains(row.id)
        }.prefix(limit))
    }

    /// Before sending: from here on the server may have seen them.
    func markSending(_ ids: [UUID]) throws -> [Event] {
        try open { db in
            try db.transaction {
                try ids.compactMap { id in
                    try db.run("UPDATE events SET attempts = attempts + 1 WHERE id = ? AND state = 'waiting'", [.text(id.uuidString)])
                    guard db.changes == 1 else { return nil } // undone a moment ago
                    return try db.query("SELECT json FROM events WHERE id = ?", [.text(id.uuidString)]) { $0.text(0) }.first
                        .flatMap { $0 }.flatMap { try? JSONDecoder().decode(Event.self, from: Data($0.utf8)) }
                }
            }
        }
    }

    func settle(_ id: UUID, _ state: State, message: String?) throws {
        try open { db in
            try db.run("UPDATE events SET state = ?, message = ? WHERE id = ? AND state = 'waiting'",
                       [.text(state.rawValue), message.map { .text($0) } ?? .null, .text(id.uuidString)])
        }
    }

    func note(_ id: UUID, message: String?) throws {
        try open { try $0.run("UPDATE events SET message = ? WHERE id = ?", [message.map { .text($0) } ?? .null, .text(id.uuidString)]) }
    }

    /// Reverts an attempt increment when a request was rejected before execution (e.g. 401/429 or missing slots).
    func revertAttempt(_ id: UUID) throws {
        try open {
            try $0.run("UPDATE events SET attempts = MAX(0, attempts - 1) WHERE id = ? AND state = 'waiting'",
                       [.text(id.uuidString)])
        }
    }

    /// Cancels a waiting event that has never been attempted; returns true if cancelled.
    func cancelIfUnsent(_ id: UUID) throws -> Bool {
        try open { db in
            try db.transaction {
                try db.run("UPDATE events SET state = 'cancelled', message = 'Undone' WHERE id = ? AND state = 'waiting' AND attempts = 0",
                           [.text(id.uuidString)])
                return db.changes == 1
            }
        }
    }

    public func dismiss(_ id: UUID) throws {
        try open { try $0.run("DELETE FROM events WHERE id = ? AND state = 'refused'", [.text(id.uuidString)]) }
    }

    /// Forgets finished events after a week. Waiting and refused ones stay for as long as it takes.
    public func prune(at now: Date = .now) throws {
        try open {
            try $0.run("DELETE FROM events WHERE state IN ('done', 'cancelled') AND at < ?",
                       [.real(now.addingTimeInterval(-Self.keep).timeIntervalSince1970)])
        }
    }

    /// For a backup file, and back. Restoring never sends anything twice: the server knows the IDs.
    public func export() throws -> [Event] { try rows(limit: 100_000).filter { $0.state == .waiting || $0.state == .refused }.map(\.event) }
}

/// The little of SQLite this needs.
final class Database {
    enum Value { case text(String), real(Double), null }

    struct Row {
        let statement: OpaquePointer
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(statement, i)) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    }

    private let handle: OpaquePointer

    private init(_ handle: OpaquePointer) { self.handle = handle }

    static func open<T>(_ file: URL, create: Bool, _ body: (Database) throws -> T) throws -> T {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (create ? SQLITE_OPEN_CREATE : 0)
        let code = sqlite3_open_v2(file.path, &handle, flags, nil)
        defer { sqlite3_close_v2(handle) }
        guard code == SQLITE_OK, let handle else { throw StoreError(description: "The waiting list could not be opened (\(code)).") }
        sqlite3_busy_timeout(handle, 3000) // another process may be in the middle of its transaction
        return try body(Database(handle))
    }

    var changes: Int { Int(sqlite3_changes(handle)) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    func run(_ sql: String, _ values: [Value] = []) throws { _ = try query(sql, values) { _ in } }

    func query<T>(_ sql: String, _ values: [Value] = [], _ read: (Row) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            let position = Int32(i + 1)
            switch value {
            case let .text(text): sqlite3_bind_text(statement, position, text, -1, copy)
            case let .real(number): sqlite3_bind_double(statement, position, number)
            case .null: sqlite3_bind_null(statement, position)
            }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try read(Row(statement: statement)))
            case SQLITE_DONE: return rows
            default: throw failure()
            }
        }
    }

    private func failure() -> StoreError { StoreError(description: String(cString: sqlite3_errmsg(handle))) }
}
