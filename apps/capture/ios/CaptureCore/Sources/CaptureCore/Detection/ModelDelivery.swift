import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Model files of this phone by hash, and the last list of revoked versions. Neither is personal, so both outlive an account.
public actor ModelStore {
    /// The content is not the file that the signed manifest names.
    struct WrongContent: Error {}

    /// A file may belong to several models. It goes when all of them are revoked.
    private struct Owner: Codable, Hashable {
        let bundle: UUID
        let model: UUID
    }
    private struct Index: Codable {
        var revoked: Set<UUID>?
        var files: [String: Set<Owner>] = [:]
    }

    private let folder: URL
    private let makeHash: @Sendable () -> any ContentHash
    private var index: Index

    /// The folder must be private to the app. It is left out of backups.
    init(folder: URL, makeHash: @escaping @Sendable () -> any ContentHash) {
        self.folder = folder
        self.makeHash = makeHash
        index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: folder.appending(path: Self.indexName)))) ?? Index()
    }

    private static let indexName = "index.json"

    /// Nil until the server was asked once, or when the list cannot be read. No model is used without a list.
    var revoked: Set<UUID>? { index.revoked }

    /// Replaces the list, and deletes what only revoked models need except those in use.
    func revoke(_ ids: Set<UUID>, inUse: Set<UUID>) throws {
        var next = index
        next.revoked = ids
        next.files = index.files.filter { _, owners in owners.contains { inUse.contains($0.model) || !ids.contains($0.bundle) && !ids.contains($0.model) } }
        try save(next)
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name != Self.indexName && next.files[name] == nil {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// Notes that a model needs its files, before the first of them is kept.
    func claim(_ model: DetectionModel, of bundle: ModelBundle) throws {
        var next = index
        for file in model.files { next.files[file.sha256, default: []].insert(Owner(bundle: bundle.versionID, model: model.versionID)) }
        try save(next)
    }

    /// Reads the whole file. A damaged one is deleted.
    func has(_ file: DetectionModel.File) -> Bool {
        let url = folder.appending(path: file.sha256)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        if isIntact(url, file) { return true }
        try? FileManager.default.removeItem(at: url)
        return false
    }

    /// Moves a download into the store only if it is exactly this file. It is gone afterwards either way.
    func keep(_ download: URL, as file: DetectionModel.File) throws {
        defer { try? FileManager.default.removeItem(at: download) }
        guard isIntact(download, file) else { throw WrongContent() }
        let url = folder.appending(path: file.sha256)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: download, to: url)
    }

    private func isIntact(_ url: URL, _ file: DetectionModel.File) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hash = makeHash()
        var size = 0
        while let part = try? handle.read(upToCount: 1 << 20), !part.isEmpty {
            size += part.count
            guard size <= file.size else { return false }
            hash.update(part)
        }
        return size == file.size && hash.hex() == file.sha256
    }

    private func save(_ next: Index) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if canImport(Darwin)
        var directory = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        #endif
        try JSONEncoder().encode(next).write(to: folder.appending(path: Self.indexName), options: .atomic)
        index = next
    }
}

/// Fetches a large file to a temporary place that the caller empties.
public protocol FileTransport: Sendable {
    /// Stops as soon as more than `limit` bytes arrive. Does not follow redirects.
    func download(_ request: URLRequest, limit: Int) async throws -> (status: Int, file: URL)
}

/// Delivers signed models to this phone and stops using revoked ones (FR-C-41, FR-C-45).
public struct ModelDelivery: Sendable {
    let api: CaptureAPI
    let project: URL
    let transport: any FileTransport
    let store: ModelStore
    let device: ModelDevice

    public init(api: CaptureAPI, project: URL, transport: any FileTransport, store: ModelStore, device: ModelDevice) {
        self.api = api
        self.project = project
        self.transport = transport
        self.store = store
        self.device = device
    }

    /// Fetches the full list. A failure changes nothing. Models of an unfinished recording stay until the next time.
    public func sync(unfinished: [RecordingRecord]) async {
        guard let list = try? await api.modelRevocations() else { return }
        let inUse = unfinished.filter { [.recording, .pausedInterrupted].contains($0.state) }.flatMap { $0.guidance?.modelIDs ?? [] }
        try? await store.revoke(list, inUse: Set(inUse))
    }

    /// The models that a task may use now, with their files checked. Missing files are fetched, over mobile data only if allowed.
    public func prepare(_ bundle: ModelBundle, _ rules: DetectionRules, overMobile: Bool) async -> [DetectionModel.Role: UsableModel] {
        var ready: [DetectionModel.Role: UsableModel] = [:]
        for role in rules.roles { ready[role] = try? await prepare(bundle, role, overMobile) }
        return ready
    }

    private func prepare(_ bundle: ModelBundle, _ role: DetectionModel.Role, _ overMobile: Bool) async throws -> UsableModel? {
        func usable() async -> UsableModel? { await store.revoked.flatMap { bundle.usable(role, on: device, revoked: $0) } }
        guard let found = await usable() else { return nil }
        try await store.claim(found.model, of: bundle)
        for file in found.model.files where await !store.has(file) {
            // An address may end between the answer and its use, so one more is asked for.
            if try await !fetch(file, overMobile) { guard try await fetch(file, overMobile) else { return nil } }
        }
        // The list may have changed during the download.
        return await usable() == found ? found : nil
    }

    /// False when the address is no longer accepted. It is used once and never kept or logged.
    private func fetch(_ file: DetectionModel.File, _ overMobile: Bool) async throws -> Bool {
        let address = try await api.modelFile(file.sha256)
        guard address.sha256 == file.sha256, address.size == file.size, address.url.isStorage(of: project) else { throw APIError.invalidResponse(requestID: nil) }
        try Task.checkCancellation()
        var request = URLRequest(url: address.url)
        request.allowsCellularAccess = overMobile
        let result = try await transport.download(request, limit: file.size)
        guard result.status == 200 else {
            try? FileManager.default.removeItem(at: result.file)
            if (400..<500).contains(result.status) { return false }
            throw APIError.offline
        }
        try await store.keep(result.file, as: file)
        return true
    }
}

struct ModelFileAddress: Decodable, Sendable {
    let sha256: String
    let size: Int
    let url: URL

    private enum CodingKeys: String, CodingKey { case sha256, size = "size_bytes", url }
}

extension CaptureAPI {
    private struct Revocations: Decodable { let revoked: Set<UUID> }

    /// The full list of revoked bundle and model versions.
    func modelRevocations() async throws(APIError) -> Set<UUID> {
        let list: Revocations = try await send(.get, "capture/model-revocations")
        return list.revoked
    }

    func modelFile(_ sha256: String) async throws(APIError) -> ModelFileAddress { try await send(.get, "capture/model-files/\(sha256)") }
}

extension URL {
    /// `project.supabase.co`, or the host beside it that Supabase recommends for large files.
    func isStorage(of project: URL) -> Bool {
        guard let host = host(), let own = project.host(), scheme == project.scheme, port == project.port, user() == nil else { return false }
        let parts = own.split(separator: ".", maxSplits: 1)
        return host == own || own.hasSuffix(".supabase.co") && parts.count == 2 && host == "\(parts[0]).storage.\(parts[1])"
    }
}

#if canImport(CryptoKit)
extension ModelStore {
    public init(folder: URL) { self.init(folder: folder, makeHash: RecordingCrypto.makeHash) }
}
#endif
