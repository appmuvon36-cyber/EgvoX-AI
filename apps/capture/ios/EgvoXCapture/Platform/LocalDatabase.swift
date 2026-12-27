import CaptureCore
import CryptoKit
import Foundation
import SQLite3

/// Local SQLite store. Row contents are sealed with AES-GCM under a key that exists only in this phone's Keychain, the file
/// uses iOS data protection, and the folder is excluded from backups.
actor LocalDatabase {
    enum Failure: Error { case sqlite(Int32) }

    private static let schemaVersion = 1
    /// Oldest metrics are dropped beyond this, so a phone that stays offline cannot fill its storage.
    static let metricLimit = 2000

    private let directory: URL
    private let keychain: Keychain
    private var connection: (handle: OpaquePointer, key: SymmetricKey)?

    init(directory: URL, keychain: Keychain) {
        self.directory = directory
        self.keychain = keychain
    }

    var fileURL: URL { directory.appending(path: "capture.sqlite") }

    func enqueue(_ metric: Metric) throws {
        let (db, key) = try open()
        let sealed = try AES.GCM.seal(JSONEncoder().encode(metric), using: key, authenticating: Data("telemetry".utf8)).combined!
        try run(db, "INSERT INTO telemetry(sealed) VALUES (?1)") { statement in
            _ = sealed.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32($0.count), Self.transient) }
        }
        try run(db, "DELETE FROM telemetry WHERE id <= (SELECT MAX(id) FROM telemetry) - \(Self.metricLimit)")
    }

    /// Signs the user out of local storage: the key goes first, which makes any leftover bytes unreadable.
    func wipe() {
        try? keychain.remove(.databaseKey)
        if let connection { sqlite3_close_v2(connection.handle) }
        connection = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func open() throws -> (OpaquePointer, SymmetricKey) {
        if let connection { return connection }
        let key: SymmetricKey
        if let stored = try keychain.data(.databaseKey) {
            key = SymmetricKey(data: stored)
        } else {
            // Without its key an existing file is unreadable, so start clean.
            try? FileManager.default.removeItem(at: directory)
            key = SymmetricKey(size: .bits256)
            try keychain.set(key.withUnsafeBytes { Data($0) }, for: .databaseKey)
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
        let status = sqlite3_open_v2(fileURL.path, &handle, flags, nil)
        guard status == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            throw Failure.sqlite(status)
        }
        do { try migrate(handle) } catch {
            sqlite3_close_v2(handle)
            throw error
        }
        connection = (handle, key)
        return (handle, key)
    }

    private func migrate(_ db: OpaquePointer) throws {
        try run(db, "PRAGMA secure_delete = ON")
        var version = 0
        try run(db, "PRAGMA user_version", row: { version = Int(sqlite3_column_int64($0, 0)) })
        if version < 1 {
            try run(db, "CREATE TABLE IF NOT EXISTS telemetry(id INTEGER PRIMARY KEY AUTOINCREMENT, sealed BLOB NOT NULL)")
        }
        try run(db, "PRAGMA user_version = \(Self.schemaVersion)")
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func run(_ db: OpaquePointer, _ sql: String, bind: (OpaquePointer) -> Void = { _ in },
                     row: (OpaquePointer) throws -> Void = { _ in }) throws {
        var prepared: OpaquePointer?
        let status = sqlite3_prepare_v2(db, sql, -1, &prepared, nil)
        guard status == SQLITE_OK, let statement = prepared else { throw Failure.sqlite(status) }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            case let failure: throw Failure.sqlite(failure)
            }
        }
    }
}

extension LocalDatabase: MetricQueue {
    func pending(limit: Int) throws -> [(id: Int64, metric: Metric)] {
        let (db, key) = try open()
        var rows: [(id: Int64, metric: Metric)] = []
        var unreadable: [Int64] = []
        try run(db, "SELECT id, sealed FROM telemetry ORDER BY id LIMIT ?1", bind: { sqlite3_bind_int64($0, 1, Int64(limit)) }) { statement in
            let id = sqlite3_column_int64(statement, 0)
            let sealed = Data(bytes: sqlite3_column_blob(statement, 1), count: Int(sqlite3_column_bytes(statement, 1)))
            if let box = try? AES.GCM.SealedBox(combined: sealed),
               let clear = try? AES.GCM.open(box, using: key, authenticating: Data("telemetry".utf8)),
               let metric = try? JSONDecoder().decode(Metric.self, from: clear) {
                rows.append((id, metric))
            } else {
                unreadable.append(id)
            }
        }
        try remove(unreadable)
        return rows
    }

    func remove(_ ids: [Int64]) throws {
        let (db, _) = try open()
        for id in ids {
            try run(db, "DELETE FROM telemetry WHERE id = ?1", bind: { sqlite3_bind_int64($0, 1, id) })
        }
    }
}
