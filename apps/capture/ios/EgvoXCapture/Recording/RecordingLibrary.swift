import CaptureCore
import CryptoKit
import Foundation

/// Recordings of one account on this phone. They and their key outlive the session, and only the same account can open them
/// again (SEC-APP-9). The list is in SQLite, sealed under the account's device key; that also wraps the key of each recording.
actor RecordingLibrary: RecordingStore {
    private let directory: URL
    private let database: LocalDatabase

    init(support: URL, account: String, keychain: Keychain) {
        let name = SHA256.hash(data: Data(account.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        directory = support.appending(path: "Recordings/\(name)", directoryHint: .isDirectory)
        database = LocalDatabase(directory: directory, keychain: keychain, keyItem: .recordingsKey(name))
    }

    func save(_ record: RecordingRecord) async throws {
        try await database.cache(JSONEncoder().encode(record), for: Self.key(record.id))
    }

    func amend(_ id: UUID, _ change: @escaping @Sendable (inout RecordingRecord) throws -> Void) async throws -> RecordingRecord? {
        try await database.amend(Self.key(id)) { data in
            var record = try JSONDecoder().decode(RecordingRecord.self, from: data)
            try change(&record)
            return try JSONEncoder().encode(record)
        }.map { try JSONDecoder().decode(RecordingRecord.self, from: $0) }
    }

    /// Creates the folder of a recording. Its contents are encrypted by the recorder.
    func files(for record: RecordingRecord) throws -> RecordingFiles {
        let folder = folder(record.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return RecordingFiles(folder: folder, record: record, crypto: RecordingCrypto(key: record.mediaKey))
    }

    /// The key goes first, which makes any leftover bytes unreadable.
    func delete(_ id: UUID) async throws {
        try await database.cache(nil, for: Self.key(id))
        try? FileManager.default.removeItem(at: folder(id))
    }

    /// Space taken by the recordings, without the list itself.
    func usedBytes() -> Int64 {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])?.compactMap { $0 as? URL } ?? []
        return files.filter { !$0.lastPathComponent.hasPrefix("capture.sqlite") }
            .reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
    }

    /// Everything of this account, with the key first.
    func deleteAll() async { await database.wipe() }

    /// Recordings that hold media, newest first.
    func recordings() async throws -> [RecordingRecord] {
        try await all().filter { !$0.state.isEmpty }.sorted { ($0.staged?.startedAt ?? .distantPast) > ($1.staged?.startedAt ?? .distantPast) }
    }

    /// Completes what an earlier run of the app left behind.
    func recover(closedBy cause: RecordingEvent.Interruption) async throws {
        let records = try await all()
        for record in records {
            if record.state.isEmpty { try await delete(record.id) } else if record.state.needsRecovery { _ = try? await finish(record, closedBy: cause) }
        }
        // Test videos of an earlier run. Their keys were only in memory.
        let temporary = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(Self.testPrefix) {
            try? FileManager.default.removeItem(at: temporary.appending(path: name))
        }
        let known = Set(records.map(\.id.uuidString))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where UUID(uuidString: name) != nil && !known.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    /// Completes the files and saves the result. A recording without a single frame is removed, and nil is returned.
    func finish(_ unfinished: RecordingRecord, closedBy cause: RecordingEvent.Interruption? = nil) async throws -> RecordingRecord? {
        var record = unfinished
        if record.state != .finalizing { try record.become(.finalizing) }
        try await save(record)
        let files = try files(for: record)
        do {
            let result = try await Task.detached(priority: .userInitiated) { try RecordingFinisher(files: files).finish(closedBy: cause) }.value
            try record.stage(result)
        } catch RecordingFinisher.Failure.nothingRecorded {
            try await delete(record.id)
            return nil
        } catch {
            try record.become(.finalizeFailed)
        }
        try await save(record)
        return record
    }

    private func all() async throws -> [RecordingRecord] {
        var records: [RecordingRecord] = []
        for key in try await database.keys(startingWith: Self.prefix) {
            if let entry = try await database.cached(key), let record = try? JSONDecoder().decode(RecordingRecord.self, from: entry.data) { records.append(record) }
        }
        return records
    }

    static let testPrefix = "test-"
    private static let prefix = "recording/"
    private static func key(_ id: UUID) -> String { prefix + id.uuidString }
    private func folder(_ id: UUID) -> URL { directory.appending(path: id.uuidString, directoryHint: .isDirectory) }
}
