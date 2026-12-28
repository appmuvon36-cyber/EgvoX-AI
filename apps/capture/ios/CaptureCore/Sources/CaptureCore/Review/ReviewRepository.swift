import Foundation

/// The part of a Work Order's QA that is needed to send recordings. Its amounts are not read.
struct WorkOrderQA: Decodable, Sendable {
    struct File: Decodable, Sendable {
        let mediaFileID: UUID
        let durationMS: Int?

        private enum CodingKeys: String, CodingKey { case mediaFileID = "media_file_id", durationMS = "duration_ms" }
    }

    struct Terms: Decodable, Sendable {
        let unitBasis: String?

        private enum CodingKeys: String, CodingKey { case unitBasis = "unit_basis" }
    }

    let terms: Terms
    let milestones: [ReviewBatch.Milestone]
    /// What may be sent now, files of the Marketplace included.
    let eligibleFiles: [File]

    private enum CodingKeys: String, CodingKey { case terms, milestones, eligibleFiles = "eligible_files" }
}

/// Recordings on the server and their human QA. It uses the routes of the Marketplace, so there is one QA and one decision.
/// Saved copies are for reading. Commands go straight to the server and never wait here.
public actor ReviewRepository {
    private let capture: CaptureAPI
    private let api: APIClient
    private let cache: any CaptureCache
    private var isClosed = false

    public init(capture: CaptureAPI, api: APIClient, cache: any CaptureCache) {
        self.capture = capture
        self.api = api
        self.cache = cache
    }

    /// Called at the end of the session. Nothing is saved afterwards.
    public func close() { isClosed = true }

    private static let listKey = "recordings", reasonsKey = "reason-codes"
    private static func key(_ recording: UUID) -> String { "server-recording/\(recording.wire)" }

    // MARK: Reading

    func savedRecordings() async -> [ServerRecording]? { await saved(Self.listKey) }
    func savedRecording(_ id: UUID) async -> RecordingDetail? { await saved(Self.key(id)) }
    func savedReasons() async -> [ReasonCode]? { await saved(Self.reasonsKey) }

    /// Newest first, as the server sends them.
    func recordings() async throws(APIError) -> [ServerRecording] {
        let recordings = try await capture.recordings()
        await save(recordings, Self.listKey)
        return recordings
    }

    func recording(_ id: UUID) async throws(APIError) -> RecordingDetail {
        do {
            let detail: RecordingDetail = try await capture.send(.get, "capture/recordings/\(id.wire)")
            await save(detail, Self.key(id))
            return detail
        } catch {
            if case .rejected(let status, _, _, _, _) = error, [403, 404, 410].contains(status) { try? await cache.cache(nil, for: Self.key(id)) }
            throw error
        }
    }

    /// Also the inactive codes: those that only the server sets are among them.
    func reasons() async throws(APIError) -> [ReasonCode] {
        struct Page: Decodable { let items: [ReasonCode] }
        let page: Page = try await api.send(APIRequest(.get, "qa/reason-codes", query: [URLQueryItem(name: "include_inactive", value: "true")]))
        await save(page.items, Self.reasonsKey)
        return page.items
    }

    /// The recording alone, or first among all of its Work Order when the price is for a milestone. Files of the Marketplace are left out, because this app did not record them.
    func batch(for detail: RecordingDetail) async throws(APIError) -> ReviewBatch {
        let work: WorkOrderQA = try await api.send(APIRequest(.get, "work-orders/\(detail.workOrderID.wire)/qa"))
        let recorded = Dictionary(try await recordings().compactMap { recording in recording.mediaFileID.map { ($0, recording) } }) { first, _ in first }
        let items = work.eligibleFiles.compactMap { file in
            recorded[file.mediaFileID].map { ReviewBatch.Item(id: file.mediaFileID, taskTitle: $0.taskTitle, recordedAt: $0.createdAt, durationMS: file.durationMS) }
        }
        let isSentTogether = work.terms.unitBasis == "milestone"
        let own = items.filter { $0.id == detail.mediaFileID }
        let ordered = isSentTogether ? own + items.filter { $0.id != detail.mediaFileID } : own
        return ReviewBatch(milestones: work.milestones.filter { $0.status == "pending" }.sorted { $0.sequence < $1.sequence },
                           items: Array(ordered.prefix(ReviewBatch.limit)), isSentTogether: isSentTogether)
    }

    // MARK: Commands

    func submit(_ files: [UUID], of workOrder: UUID, to milestone: UUID, key: String) async throws(APIError) {
        struct Input: Encodable { let milestone_id: String, media_file_ids: [String] }
        try await post("work-orders/\(workOrder.wire)/qa/reviews", Input(milestone_id: milestone.wire, media_file_ids: files.map(\.wire)), key: key)
    }

    /// Takes back everything that was sent together.
    func withdraw(_ review: RecordingDetail.Review) async throws(APIError) {
        try await api.send(APIRequest(.post, "qa/reviews/\(review.id.wire)/withdraw"))
    }

    func dispute(_ review: RecordingDetail.Review, category: String, claim: String, key: String) async throws(APIError) {
        struct Input: Encodable { let review_id: String, category: String, claim: String, item_ids: [String] }
        try await post("qa/disputes", Input(review_id: review.id.wire, category: category, claim: claim, item_ids: [review.itemID.wire]), key: key)
    }

    private func post(_ path: String, _ input: some Encodable, key: String) async throws(APIError) {
        guard let body = try? ContractCoder.encoder.encode(input) else { throw .invalidResponse(requestID: nil) }
        try await api.send(APIRequest(.post, path, body: body, idempotencyKey: key))
    }

    // MARK: Copies

    private func save(_ value: some Encodable, _ key: String) async {
        guard !isClosed else { return }
        try? await cache.cache(try ContractCoder.encoder.encode(value), for: key)
    }

    private func saved<Value: Decodable>(_ key: String) async -> Value? {
        guard let copy = try? await cache.cached(key) else { return nil }
        return try? ContractCoder.decoder.decode(Value.self, from: copy.data)
    }
}
