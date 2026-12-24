import Foundation
import SQLite3

protocol Record: Codable, Sendable {
    static var table: String { get }
    var id: UUID { get }
}

/// One connection per process. Transactions are short and synchronous; no MLX,
/// network access or user interaction may run inside a transaction.
final class Database: @unchecked Sendable {
    private let connection: OpaquePointer
    private let mutex = NSLock()

    init(paths: StudioPaths) throws {
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(paths.database.path, &connection,
                                     SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX |
                                     SQLITE_OPEN_NOFOLLOW, nil)
        guard result == SQLITE_OK, let handle = connection else {
            sqlite3_close(connection)
            throw StudioError("storage", StudioMessage(.databaseOpen))
        }
        self.connection = handle
        sqlite3_busy_timeout(handle, 6_000)
        let sql = Transaction(handle)
        try sql.execute("PRAGMA journal_mode = WAL")
        try sql.execute("PRAGMA synchronous = NORMAL")
        try sql.execute("""
            CREATE TABLE IF NOT EXISTS entries (
                collection TEXT NOT NULL, id TEXT NOT NULL,
                data BLOB NOT NULL, updated REAL NOT NULL,
                PRIMARY KEY (collection, id)
            );
            CREATE INDEX IF NOT EXISTS entries_recent ON entries(collection,updated DESC);
            CREATE TABLE IF NOT EXISTS tokens (
                token TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, job TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT OR IGNORE INTO meta VALUES('revision','0');
            """)
    }

    deinit { sqlite3_close(connection) }

    func read<R>(_ block: (Transaction) throws -> R) throws -> R {
        try transact(write: false, block)
    }
    func write<R>(_ block: (Transaction) throws -> R) throws -> R {
        try transact(write: true, block)
    }

    private func transact<R>(write: Bool, _ block: (Transaction) throws -> R) throws -> R {
        mutex.lock()
        defer { mutex.unlock() }
        let transaction = Transaction(connection)
        try transaction.execute(write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let value = try block(transaction)
            if write { try transaction.execute("UPDATE meta SET value = value + 1 WHERE key = 'revision'") }
            try transaction.execute("COMMIT")
            return value
        } catch {
            try? transaction.execute("ROLLBACK")
            throw error
        }
    }
}

struct Transaction {
    private let db: OpaquePointer
    fileprivate init(_ db: OpaquePointer) { self.db = db }

    private var failed: StudioError {
        let code = sqlite3_errcode(db)
        return StudioError("storage", StudioMessage(.databaseFailure, code),
                           retryable: code == SQLITE_BUSY || code == SQLITE_LOCKED,
                           suggestion: StudioMessage(.checkDisk))
    }

    fileprivate func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failed }
    }

    private func rows<T>(_ sql: String, _ args: [String], _ decode: (OpaquePointer) throws -> T) throws -> [T] {
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else { throw failed }
        defer { sqlite3_finalize(statement) }
        for (index, value) in args.enumerated() {
            let rc = sqlite3_bind_text(statement, Int32(index + 1), value, -1,
                                       unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard rc == SQLITE_OK else { throw failed }
        }
        var output = [T]()
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: output.append(try decode(statement))
            case SQLITE_DONE: return output
            default: throw failed
            }
        }
    }

    private func update(_ sql: String, _ args: [String]) throws {
        _ = try rows(sql, args) { _ in () }
    }

    private func string(_ sql: String, _ args: [String]) throws -> String? {
        try rows(sql, args) { String(cString: sqlite3_column_text($0, 0)) }.first
    }

    private func records<T: Record>(_ type: T.Type, where clause: String = "", args: [String] = []) throws -> [T] {
        try rows("SELECT data FROM entries WHERE collection = ? " + clause, [T.table] + args) { stmt in
            guard let bytes = sqlite3_column_blob(stmt, 0) else { throw failed }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            return try JSONDecoder().decode(T.self, from: data)
        }
    }

    func get<T: Record>(_ type: T.Type, _ id: UUID) throws -> T {
        guard let item = try find(type, id) else {
            throw StudioError("not_found", StudioMessage(.missingRecord), suggestion: StudioMessage(.checkID))
        }
        return item
    }

    func find<T: Record>(_ type: T.Type, _ id: UUID) throws -> T? {
        try records(type, where: "AND id = ?", args: [id.uuidString]).first
    }

    func list<T: Record>(_ type: T.Type, limit: Int = 100) throws -> [T] {
        try records(type, where: "ORDER BY updated DESC LIMIT ?", args: [String(limit)])
    }

    func activeJobs() throws -> [Job] {
        try records(Job.self, where: "AND json_extract(data, '$.state') IN ('queued','running','pausing','cancelling') ORDER BY updated")
    }

    func pausedJobs() throws -> [Job] {
        try records(Job.self, where: "AND json_extract(data, '$.state') = 'paused'")
    }

    func library() throws -> [Voice] {
        try records(Voice.self, where: "AND json_extract(data,'$.saved') = 1 ORDER BY updated DESC")
    }

    func set<T: Record>(_ record: T) throws {
        let payload = try JSONEncoder().encode(record)
        try update("INSERT OR REPLACE INTO entries(collection,id,data,updated) VALUES (?,?,?,?)",
                   [T.table,record.id.uuidString,String(decoding: payload, as: UTF8.self),String(Date().timeIntervalSince1970)])
    }

    func delete<T: Record>(_ type: T.Type, _ id: UUID) throws {
        try update("DELETE FROM entries WHERE collection = ? AND id = ?", [T.table, id.uuidString])
    }

    func metadata(_ key: String) throws -> String? {
        try string("SELECT value FROM meta WHERE key = ?", [key])
    }
    func setMetadata(_ key: String, _ value: String) throws {
        try update("INSERT OR REPLACE INTO meta VALUES(?,?)", [key, value])
    }
    func previous(token: String, fingerprint: String) throws -> Job? {
        guard let saved = try string("SELECT fingerprint FROM tokens WHERE token = ?", [token]) else { return nil }
        guard saved == fingerprint else {
            throw StudioError("request_conflict", StudioMessage(.idConflict))
        }
        guard let value = try string("SELECT job FROM tokens WHERE token = ?", [token]), let id = UUID(uuidString: value)
        else { throw failed }
        return try get(Job.self, id)
    }
    func mark(token: String, fingerprint: String, jobId: UUID) throws {
        try update("INSERT INTO tokens VALUES(?,?,?)", [token, fingerprint, jobId.uuidString])
    }
}
