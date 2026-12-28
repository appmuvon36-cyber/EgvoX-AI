import Foundation

/// Durable copies of server data for offline use. The app implements this with its encrypted local database.
public protocol CaptureCache: Sendable {
    func cached(_ key: String) async throws -> (data: Data, savedAt: Date)?
    /// Nil removes the entry.
    func cache(_ data: Data?, for key: String) async throws
}

/// `savedAt` is set when the server could not be reached and the value is a saved copy.
public struct Loaded<Value: Sendable>: Sendable {
    public let value: Value
    public let savedAt: Date?

    public init(_ value: Value, savedAt: Date? = nil) {
        self.value = value
        self.savedAt = savedAt
    }
}

extension Loaded: Equatable where Value: Equatable {}

/// Tasks, reservations and verified instructions of the signed-in contributor on this phone. The server decides everything;
/// saved copies are for reading, and for work under a reservation that has not expired.
public actor TaskRepository {
    public nonisolated let deviceID: UUID
    private let api: CaptureAPI
    private let cache: any CaptureCache
    private let now: @Sendable () -> Date
    /// One idempotency key per reservation command, kept until the server has given a definite answer.
    private var reservationKeys: [UUID: String] = [:]
    private var isClosed = false

    public init(api: CaptureAPI, deviceID: UUID, cache: any CaptureCache, now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.deviceID = deviceID
        self.cache = cache
        self.now = now
    }

    /// Called at the end of the session. Nothing is saved afterwards.
    public func close() { isClosed = true }

    private static let listKey = "tasks"
    private static func taskKey(_ id: UUID) -> String { "task/\(id.wire)" }
    private static func bundleKey(_ id: UUID) -> String { "bundle/\(id.wire)" }

    public func tasks() async throws(APIError) -> Loaded<[TaskSummary]> {
        do {
            let tasks = try await api.tasks()
            await save(tasks, Self.listKey)
            return Loaded(tasks)
        } catch { return try await saved(Self.listKey, after: error) }
    }

    public func task(_ id: UUID, language: String) async throws(APIError) -> Loaded<CaptureTask> {
        do {
            let task = try await api.task(id, language: language)
            await store(task)
            return Loaded(task)
        } catch {
            if case .rejected(let status, _, _, _, _) = error, [403, 404, 410].contains(status) { await forget(id) }
            return try await saved(Self.taskKey(id), after: error)
        }
    }

    public func reserve(_ task: UUID) async throws(APIError) {
        let key = reservationKeys[task] ?? UUID().wire
        reservationKeys[task] = key
        do { _ = try await api.reserve(task, key: key) } catch {
            switch error {
            case .offline, .invalidResponse, .rejected(status: 500..., _, _, _, _): break
            default: reservationKeys[task] = nil
            }
            throw error
        }
        reservationKeys[task] = nil
    }

    public func release(_ reservation: Reservation, of task: UUID) async throws(APIError) {
        try await api.release(reservation.id)
        await forget(task)
    }

    public func consent(to task: CaptureTask, document: LegalDocument, prohibitedScenes: LegalDocument) async throws(APIError) -> CaptureTask {
        let updated = try await api.consent(to: task, document: document, prohibitedScenes: prohibitedScenes)
        await store(updated)
        return updated
    }

    public func legalText(_ document: LegalDocument) async throws(APIError) -> String? { try await api.legalText(document) }

    #if canImport(CryptoKit)
    /// Downloads and verifies the instructions, or verifies the saved ones when offline. Throws `APIError` or `TaskBundle.Failure`.
    public func bundle(for task: CaptureTask, verifier: SignedArtifactVerifier) async throws -> TaskBundle {
        guard let reservation = task.summary.usableReservation(on: deviceID, at: now()) else { throw TaskBundle.Failure.expired }
        let key = Self.bundleKey(task.id)
        let response: TaskBundleResponse
        do {
            response = try await api.bundle(task.id)
            // Verified before it is saved, and again on every use.
            let bundle = try TaskBundle(response, verifier: verifier, task: task, reservation: reservation, now: now())
            await save(response, key)
            return bundle
        } catch let failure as TaskBundle.Failure {
            try? await cache.cache(nil, for: key)
            throw failure
        } catch let error as APIError {
            if error != .offline { try? await cache.cache(nil, for: key) }
            let saved: Loaded<TaskBundleResponse> = try await saved(key, after: error)
            return try TaskBundle(saved.value, verifier: verifier, task: task, reservation: reservation, now: now())
        }
    }
    #endif

    private func store(_ task: CaptureTask) async {
        await save(task, Self.taskKey(task.id))
        if task.summary.usableReservation(on: deviceID, at: now()) == nil { try? await cache.cache(nil, for: Self.bundleKey(task.id)) }
    }

    private func forget(_ task: UUID) async {
        try? await cache.cache(nil, for: Self.taskKey(task))
        try? await cache.cache(nil, for: Self.bundleKey(task))
    }

    /// A copy that cannot be saved only costs offline use.
    private func save(_ value: some Encodable, _ key: String) async {
        guard !isClosed else { return }
        try? await cache.cache(try ContractCoder.encoder.encode(value), for: key)
    }

    private func saved<Value: Decodable>(_ key: String, after error: APIError) async throws(APIError) -> Loaded<Value> {
        guard error == .offline, let copy = try? await cache.cached(key),
              let value = try? ContractCoder.decoder.decode(Value.self, from: copy.data) else { throw error }
        return Loaded(value, savedAt: copy.savedAt)
    }
}
