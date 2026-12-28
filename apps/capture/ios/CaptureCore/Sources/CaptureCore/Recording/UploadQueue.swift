import Foundation
import Observation

/// The recordings of one account on this phone. `amend` is the only way to change one that has been sent, so that the queue,
/// the uploader and the screens never overwrite each other.
public protocol RecordingStore: Sendable {
    /// Recordings that hold media, newest first.
    func recordings() async throws -> [RecordingRecord]
    /// Reads, changes and saves in one step. Returns nil when the recording is gone, and saves nothing when `change` throws.
    func amend(_ id: UUID, _ change: @escaping @Sendable (inout RecordingRecord) throws -> Void) async throws -> RecordingRecord?
    func delete(_ id: UUID) async throws
    func files(for record: RecordingRecord) async throws -> RecordingFiles
}

/// Sends recordings one after another, oldest first, and says why one does not move (FR-C-32 to FR-C-35).
@MainActor
@Observable
public final class UploadQueue {
    public enum Network: Sendable { case none, wifi, mobile }

    /// All recordings on this phone, newest first, whether sent or not.
    public private(set) var recordings: [RecordingRecord] = []
    /// Bytes of the recording being sent that have left the phone.
    public private(set) var progress: [UUID: Int] = [:]
    /// What the server has, newest first. A saved copy until it has answered.
    public private(set) var history: [ServerRecording]?
    public private(set) var historyError: APIError?
    public private(set) var isRefreshing = false
    /// Nothing is left that this phone could do now.
    public private(set) var isIdle = true

    public var network = Network.none { didSet { if network != oldValue { conditionsChanged() } } }
    /// The setting. One recording can also be allowed on its own.
    public var allowsMobile: Bool { didSet { if allowsMobile != oldValue { conditionsChanged() } } }
    /// The camera has priority over the network, the processor and the battery.
    public var isRecording = false { didSet { if isRecording != oldValue { conditionsChanged() } } }
    /// Called with failures that may concern the whole app.
    @ObservationIgnored public var onError: (APIError) -> Void = { _ in }

    private let store: any RecordingStore
    private let uploader: RecordingUploader
    private let reviews: ReviewRepository
    /// The reservation that now holds a slot of this task for this phone.
    private let currentReservation: @MainActor (UUID) async -> UUID?
    private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var isWoken = false
    @ObservationIgnored private var failures = 0
    /// The server is being asked to give these up, so they are not sent meanwhile.
    @ObservationIgnored private var discarding: Set<UUID> = []
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var current: (id: UUID, overMobile: Bool, task: Task<RecordingUploader.Outcome, any Error>)?

    static let firstRetry = 5, lastRetry = 300

    public init(store: any RecordingStore, uploader: RecordingUploader, reviews: ReviewRepository, allowsMobile: Bool, currentReservation: @escaping @MainActor (UUID) async -> UUID?,
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.store = store
        self.uploader = uploader
        self.reviews = reviews
        self.allowsMobile = allowsMobile
        self.currentReservation = currentReservation
        self.sleep = sleep
    }

    /// Goes on with what an earlier run of the app left behind.
    public func start() {
        guard loop == nil else { return }
        isIdle = false
        loop = Task {
            await reload()
            for record in recordings where record.state == .uploading { await requeue(record.id) }
            while !Task.isCancelled {
                let isDone = await pass()
                failures = isDone ? 0 : failures + 1
                isIdle = isDone && !recordings.contains(where: isWaiting)
                await pause(isDone ? nil : .seconds(min(Self.firstRetry << min(failures - 1, 10), Self.lastRetry)))
            }
        }
    }

    /// Ends all work. What was sent so far stays saved.
    public func close() async {
        loop?.cancel()
        sleeper?.cancel()
        current?.task.cancel()
        await loop?.value
    }

    // MARK: What the contributor does

    public func send(_ id: UUID) async { await change(id) { try $0.send() } }
    public func pause(_ id: UUID) async { await change(id) { try $0.become(.uploadPaused) } }

    public func resume(_ id: UUID) async {
        await change(id) {
            guard $0.state == .uploadPaused else { return }
            try $0.become(.uploadQueued)
        }
    }

    public func retry(_ id: UUID) async {
        await change(id) {
            guard [.uploadFailed, .checksumMismatch].contains($0.state), $0.upload?.problem?.local != .ended else { return }
            try $0.retry()
        }
    }

    /// Agrees to the cost for this one recording.
    public func allowMobile(_ id: UUID) async { await change(id) { $0.allowMobile() } }

    /// Deletes a recording once the server, if it knows it, has agreed. A failure keeps everything.
    public func discard(_ id: UUID) async throws(APIError) {
        guard let record = recordings.first(where: { $0.id == id }), record.canDiscard, discarding.insert(id).inserted else { return }
        defer { discarding.remove(id) }
        do { try await uploader.discard(record) } catch {
            onError(error)
            // It arrived after all, or has ended. Its present state decides what happens to the files.
            if error.captureRefusal == .notDiscardable, let outcome = try? await uploader.check(record) { _ = try? await settle(id, outcome) }
            throw error
        }
        let discarded = try? await store.amend(id) { record in
            guard record.canDiscard else { throw RecordingRecord.InvalidTransition(from: record.state, to: .discardedByUser) }
            try record.become(.discardedByUser)
        }
        if discarded != nil { try? await store.delete(id) }
        await reload()
    }

    /// Reads the list again after something else has changed it.
    public func reload() async {
        while true {
            let before = revision
            guard let found = try? await store.recordings() else { return }
            if before == revision { return recordings = found }
        }
    }

    public func refreshHistory() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if history == nil { history = await reviews.savedRecordings() }
        do {
            history = try await reviews.recordings()
            historyError = nil
        } catch {
            historyError = error
            onError(error)
        }
    }

    /// Whether this recording may use the present network.
    public func mayUseNetwork(_ record: RecordingRecord) -> Bool {
        switch network {
        case .none: false
        case .wifi: true
        case .mobile: mayUseMobile(record)
        }
    }

    private func mayUseMobile(_ record: RecordingRecord) -> Bool {
        record.needsWiFi != true && (allowsMobile || record.upload?.allowsMobile == true)
    }

    // MARK: Queue

    private func isWaiting(_ record: RecordingRecord) -> Bool {
        if discarding.contains(record.id) { return false }
        return switch record.state {
        case .uploadQueued: !isRecording && mayUseNetwork(record)
        // Only a question to the server, which costs next to nothing.
        case .uploaded: !isRecording && network != .none
        default: false
        }
    }

    /// Returns false when something should be tried again after a while.
    private func pass() async -> Bool {
        var isDone = true
        for id in recordings.reversed().map(\.id) {
            guard !Task.isCancelled else { break }
            guard let record = recordings.first(where: { $0.id == id }), isWaiting(record) else { continue }
            isIdle = false
            if await !deliver(record) { isDone = false }
        }
        return isDone
    }

    private func deliver(_ record: RecordingRecord) async -> Bool {
        let id = record.id
        do {
            if record.state == .uploaded { return try await settle(id, uploader.check(record)) }
            guard let started = try await amend(id, { try $0.become(.uploading) }) else { return true }
            let files = try await store.files(for: started)
            let overMobile = mayUseMobile(started)
            let (save, progress) = (save(id), progress(id))
            let task = Task { [uploader] in try await uploader.run(started, files: files, overMobile: overMobile, save: save, progress: progress) }
            current = (id, overMobile, task)
            stopIfForbidden()
            defer {
                current = nil
                self.progress[id] = nil
            }
            return try await settle(id, task.value)
        } catch {
            await requeue(id)
            if let error = error as? APIError { onError(error) }
            // Stopped on purpose: whatever stopped it will also start it again.
            return error is CancellationError
        }
    }

    /// Saves a step of the uploader, and stops it once the recording is no longer being sent.
    private func save(_ id: UUID) -> RecordingUploader.Save {
        { [weak self] change in
            let saved = try await self?.amend(id) { record in
                guard record.state == .uploading, var upload = record.upload else { throw CancellationError() }
                change(&upload)
                record.upload = upload
            }
            guard let upload = saved?.upload else { throw CancellationError() }
            return upload
        }
    }

    private func progress(_ id: UUID) -> @Sendable (Int) -> Void {
        { [weak self] bytes in
            Task { @MainActor in if let self, self.current?.id == id { self.progress[id] = bytes } }
        }
    }

    private func settle(_ id: UUID, _ outcome: RecordingUploader.Outcome) async throws -> Bool {
        switch outcome {
        case .confirmed:
            try await store.delete(id)
            await reload()
            await refreshHistory()
        case .waiting:
            _ = try await amend(id) { if $0.state == .uploading { try $0.become(.uploaded) } }
            return false
        case .mismatch(let files): _ = try await amend(id) { if $0.state.canBecome(.checksumMismatch) { try $0.mismatch(files) } }
        case .refused(let problem):
            guard let record = try await amend(id, { if $0.state.canBecome(.uploadFailed) { try $0.refuse(problem) } }), problem.refusal == .reservationExpired else { break }
            // It ended while the phone was offline. If the task was reserved again since, that one is used, once.
            guard let reservation = await currentReservation(record.taskID), reservation != record.reservationID else { break }
            _ = try await amend(id) { if $0.state == .uploadFailed { try $0.retry(for: reservation) } }
            wake()
        }
        return true
    }

    private func requeue(_ id: UUID) async {
        _ = try? await amend(id) { if $0.state == .uploading { try $0.become(.uploadQueued) } }
    }

    /// Changes one recording and shows the result.
    private func amend(_ id: UUID, _ change: @escaping @Sendable (inout RecordingRecord) throws -> Void) async throws -> RecordingRecord? {
        let record = try await store.amend(id, change)
        revision += 1
        if let record, let index = recordings.firstIndex(where: { $0.id == id }) { recordings[index] = record }
        return record
    }

    private func change(_ id: UUID, _ change: @escaping @Sendable (inout RecordingRecord) throws -> Void) async {
        _ = try? await amend(id, change)
        failures = 0
        conditionsChanged()
    }

    private func conditionsChanged() {
        stopIfForbidden()
        wake()
    }

    private func stopIfForbidden() {
        guard let current else { return }
        let record = recordings.first { $0.id == current.id }
        let mayGoOn = record.map { $0.state == .uploading && !isRecording && mayUseNetwork($0) && (!current.overMobile || mayUseMobile($0)) } ?? false
        if !mayGoOn { current.task.cancel() }
    }

    private func wake() {
        isWoken = true
        if recordings.contains(where: isWaiting) { isIdle = false }
        sleeper?.cancel()
    }

    /// Without anything to retry, only the network, the camera or the contributor can change something.
    private func pause(_ duration: Duration?) async {
        if !isWoken, !Task.isCancelled {
            let task = Task { [sleep] in _ = try? await sleep(duration ?? .seconds(86_400)) }
            sleeper = task
            await task.value
            sleeper = nil
        }
        isWoken = false
    }
}
