import Foundation
import Observation

/// One recording on the server: where it is in QA, and what the contributor may do about it (FR-C-64, 65, 68).
@MainActor
@Observable
public final class RecordingReview: Identifiable {
    public enum Step: Equatable { case status, choosing(ReviewBatch), disputing }
    public enum Work: Sendable { case choosing, submitting, withdrawing, disputing, recordingAgain }
    /// Why a command did not do what was asked, when that is not an error.
    public enum Message: Sendable { case statusChanged, submitBlocked, otherSlotFirst }

    /// The length of a dispute in characters, as the server counts them.
    public nonisolated static let claimLength = 20...4000

    public nonisolated let id: UUID
    public private(set) var detail: RecordingDetail?
    /// Labels by code. Nil until the server has named them once.
    public private(set) var reasons: [String: LocalizedText]?
    public private(set) var step = Step.status
    /// The last answer could not be read again. What is shown may be out of date.
    public private(set) var error: APIError?
    public private(set) var work: Work?
    public private(set) var workError: APIError?
    public private(set) var message: Message?
    /// Kept when a dispute is refused or closed, so that nothing written is lost.
    public var claim = ""

    private var isLoading = false
    /// The server has answered since the screen was opened.
    private var isFresh = false
    /// Files of the open batch that the server has taken. They are not sent twice when a later one fails.
    @ObservationIgnored private var sent: Set<UUID> = []
    @ObservationIgnored private var attempt: (content: [String], key: String)?
    private let reviews: ReviewRepository
    private let tasks: TaskRepository
    private let now: () -> Date
    private let onError: (APIError) -> Void
    private let onChange: () -> Void

    /// - Parameters:
    ///   - onError: called with failures that may concern the whole app.
    ///   - onChange: called after a command, because the list may have changed.
    public init(id: UUID, reviews: ReviewRepository, tasks: TaskRepository, now: @escaping () -> Date = { Date() },
                onError: @escaping (APIError) -> Void, onChange: @escaping () -> Void) {
        self.id = id
        self.reviews = reviews
        self.tasks = tasks
        self.now = now
        self.onError = onError
        self.onChange = onChange
    }

    /// Commands are offered only on data that the server has just confirmed.
    public var isReady: Bool { isFresh && !isLoading && work == nil }

    public var trimmedClaim: String { claim.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var canDispute: Bool { isReady && Self.claimLength.contains(trimmedClaim.unicodeScalars.count) }

    /// Shows the saved copy first, then what the server says now.
    public func refresh() async {
        guard !isLoading, work == nil else { return }
        isLoading = true
        defer { isLoading = false }
        if detail == nil {
            let labels = await reviews.savedReasons()
            let saved = await reviews.savedRecording(id)
            reasons = labels.map(Self.byCode)
            detail = saved
        }
        await load()
    }

    /// What was said about the last command is over.
    public func leave() {
        isFresh = false
        (message, workError) = (nil, nil)
    }

    public func close() {
        step = .status
        workError = nil
    }

    public func chooseBatch() async {
        await perform(.choosing) { detail throws(APIError) in
            let batch = try await self.reviews.batch(for: detail)
            guard !batch.milestones.isEmpty, batch.items.contains(where: { $0.id == detail.mediaFileID }) else { return false }
            self.sent = []
            self.step = .choosing(batch)
            return true
        }
    }

    public func submit(_ files: [UUID], to milestone: UUID) async {
        guard case .choosing(let batch) = step else { return }
        let groups = batch.isSentTogether ? [files] : files.map { [$0] }
        await perform(.submitting) { detail throws(APIError) in
            for group in groups where !self.sent.isSuperset(of: group) {
                try await self.once([detail.workOrderID.wire, milestone.wire] + group.map(\.wire)) { key throws(APIError) in
                    try await self.reviews.submit(group, of: detail.workOrderID, to: milestone, key: key)
                }
                self.sent.formUnion(group)
            }
            return true
        }
    }

    public func withdraw() async {
        await perform(.withdrawing) { detail throws(APIError) in
            guard let review = detail.qa.review else { return false }
            try await self.reviews.withdraw(review)
            return true
        }
    }

    public func openDispute() {
        guard isReady, detail?.qa.disputeCategory != nil else { return }
        (message, workError) = (nil, nil)
        step = .disputing
    }

    public func dispute() async {
        guard canDispute else { return }
        let claim = trimmedClaim
        await perform(.disputing) { detail throws(APIError) in
            guard let review = detail.qa.review, let category = detail.qa.disputeCategory else { return false }
            try await self.once([review.id.wire, review.itemID.wire, category, claim]) { key throws(APIError) in
                try await self.reviews.dispute(review, category: category, claim: claim, key: key)
            }
            self.claim = ""
            return true
        }
    }

    /// Asks for the slot first, so that nobody records a video that the server would not take. Returns the task to prepare.
    public func recordAgain(language: String) async -> CaptureTask? {
        var opened: CaptureTask?
        await perform(.recordingAgain) { detail throws(APIError) in
            let task = try await self.tasks.task(detail.taskID, language: language)
            guard task.savedAt == nil else { throw .offline }
            guard let reservation = task.value.summary.reservation, reservation.isOpen(at: self.now()) else { return false }
            if reservation.id == detail.reservationID { opened = task.value } else { self.message = .otherSlotFirst }
            return true
        }
        return opened
    }

    /// A command without an answer is repeated with the same key, so the server carries it out once.
    private func once(_ content: [String], _ command: (String) async throws(APIError) -> Void) async throws(APIError) {
        let key = attempt?.content == content ? attempt!.key : UUID().wire
        attempt = (content, key)
        do { try await command(key) } catch {
            if error.isDefinite { attempt = nil }
            throw error
        }
        attempt = nil
    }

    /// `command` returns false when what the server says now no longer allows it.
    private func perform(_ work: Work, _ command: (RecordingDetail) async throws(APIError) -> Bool) async {
        guard isReady, let detail else { return }
        self.work = work
        (message, workError) = (nil, nil)
        defer { self.work = nil }
        var isAllowed = true
        var failure: APIError?
        do { isAllowed = try await command(detail) } catch {
            failure = error
            onError(error)
        }
        let isConflict = !isAllowed || failure?.isConflict == true
        let writes = work != .choosing && work != .recordingAgain
        if isConflict {
            if await load() {
                let isStillOffered = self.detail?.qa.canSubmit == true && (work == .submitting || work == .choosing)
                message = isStillOffered ? .submitBlocked : .statusChanged
            }
        } else {
            workError = failure
            if failure?.isDefinite ?? writes { await load() }
        }
        if isConflict || (failure == nil && writes) { step = .status }
        if writes { onChange() }
    }

    @discardableResult
    private func load() async -> Bool {
        do {
            let detail = try await reviews.recording(id)
            self.detail = detail
            if !detail.reasons.isEmpty { reasons = Self.byCode(try await reviews.reasons()) }
            (error, isFresh) = (nil, true)
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            (self.error, isFresh) = (error, false)
            onError(error)
            return false
        }
    }

    private static func byCode(_ codes: [ReasonCode]) -> [String: LocalizedText] { Dictionary(codes.map { ($0.code, $0.label) }) { first, _ in first } }
}

private extension APIError {
    var isConflict: Bool { if case .rejected(status: 409, _, _, _, _) = self { true } else { false } }
    /// The server has decided and did not carry it out.
    var isDefinite: Bool { if case .rejected(status: 400..<500, _, _, _, _) = self { true } else { false } }
}
