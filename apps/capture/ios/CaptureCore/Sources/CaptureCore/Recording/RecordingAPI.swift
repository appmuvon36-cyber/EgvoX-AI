import Foundation

/// A recording as the server knows it. Its state is shown, never decided here.
public struct ServerRecording: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let clientRecordingID: UUID
    public let taskID: UUID
    public let state: String
    public let isVerified: Bool
    public let pendingUploads: [String]
    let lastEventSeq: Int
    public let createdAt: Date
    public let updatedAt: Date
    let mediaFileID: UUID?
    // A server before C10 leaves these out.
    public let taskTitle: String?
    /// The recording can go to QA now.
    public let canSubmit: Bool

    private enum CodingKeys: String, CodingKey {
        case updatedAt = "updated_at", mediaFileID = "media_file_id", taskTitle = "task_title", canSubmit = "can_submit"
        case id, state, clientRecordingID = "client_recording_id", taskID = "task_id", isVerified = "sha256_verified"
        case pendingUploads = "pending_uploads", lastEventSeq = "last_event_seq", createdAt = "created_at"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        clientRecordingID = try values.decode(UUID.self, forKey: .clientRecordingID)
        taskID = try values.decode(UUID.self, forKey: .taskID)
        state = try values.decode(String.self, forKey: .state)
        isVerified = try values.decode(Bool.self, forKey: .isVerified)
        pendingUploads = try values.decode([String].self, forKey: .pendingUploads)
        lastEventSeq = try values.decode(Int.self, forKey: .lastEventSeq)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        mediaFileID = try values.decodeIfPresent(UUID.self, forKey: .mediaFileID)
        taskTitle = try values.decodeIfPresent(String.self, forKey: .taskTitle)
        canSubmit = try values.decodeIfPresent(Bool.self, forKey: .canSubmit) ?? false
    }

    /// What has not arrived yet belongs to the queue of the phone that sends it.
    public var hasArrived: Bool { isVerified || state == "UPLOADED" }
    /// A person has decided.
    public var isDecided: Bool { ["ACCEPTED", "REVISION_REQUIRED", "REJECTED"].contains(state) }
}

/// Where a file goes. The headers carry a short-lived token; they are neither saved nor logged.
struct UploadTarget: Decodable, Sendable {
    let proto: String
    let endpoint: URL
    let headers: [String: String]
    let metadata: [String: String]
    let chunkSize: Int

    private enum CodingKeys: String, CodingKey { case proto = "protocol", endpoint, headers, metadata, chunkSize = "chunk_size" }
}

struct UploadSession: Decodable, Sendable {
    let id: UUID
    let upload: UploadTarget
}

/// Recording endpoints of C4 and C5. Every command can be repeated with its own key.
extension CaptureAPI {
    private struct Input: Encodable {
        struct File: Encodable {
            let sha256: String
            let size_bytes: Int
        }

        let client_recording_id: String
        let reservation_id: String
        let profile_version_id: String
        let specification_version_id: String
        let started_at: Date
        let duration_ms: Int
        let width: Int
        let height: Int
        let fps_milli: Int
        let video_codec: DeviceRegistration.VideoMode.Codec
        let has_audio = false
        let orientation: CaptureProfile.Orientation
        let timezone_offset_minutes: Int
        let sidecar: File
    }

    struct EventBatch: Encodable {
        let schema_version = DocumentReader.schemaVersion
        let artifact_type = "recording_event_log"
        let source = "device_advisory"
        let client_recording_id: String
        let events: [RecordingEvent]
    }

    private struct Ack: Decodable, Sendable { let last_seq: Int }

    private struct SessionInput: Encodable {
        let kind: UploadKind
        let mime_type: String
        let size_bytes: Int
        let sha256: String
    }

    private struct CompleteInput: Encodable {
        let upload_session_id: String
        let sha256: String
        let size_bytes: Int
    }

    private struct Page: Decodable, Sendable {
        let items: [ServerRecording]
        let next_cursor: String?
    }

    func register(_ record: RecordingRecord, _ staged: StagedRecording, key: String) async throws(APIError) -> ServerRecording {
        let input = Input(
            client_recording_id: record.id.wire, reservation_id: record.reservationID.wire, profile_version_id: record.profileVersionID.wire,
            specification_version_id: record.specificationVersionID.wire, started_at: staged.startedAt, duration_ms: staged.durationMS,
            width: staged.format.width, height: staged.format.height, fps_milli: staged.fpsMilli, video_codec: staged.format.codec,
            orientation: staged.format.width >= staged.format.height ? .landscape : .portrait, timezone_offset_minutes: record.timezoneOffsetMinutes,
            sidecar: .init(sha256: staged.sidecar.sha256, size_bytes: staged.sidecar.size))
        return try await send(.post, "capture/recordings", body: Self.body(input), idempotencyKey: key)
    }

    /// Returns the last event that the server has.
    func append(_ events: [RecordingEvent], of record: UUID, to recording: UUID) async throws(APIError) -> Int {
        let batch = EventBatch(client_recording_id: record.wire, events: events)
        let ack: Ack = try await send(.post, "capture/recordings/\(recording.wire)/events", body: Self.body(batch),
                                      idempotencyKey: "events-\(record.wire)-\(events.first?.seq ?? 0)-\(events.last?.seq ?? 0)")
        return ack.last_seq
    }

    func openSession(_ recording: UUID, _ kind: UploadKind, _ file: StagedRecording.File, key: String) async throws(APIError) -> UploadSession {
        let input = SessionInput(kind: kind, mime_type: kind.mimeType, size_bytes: file.size, sha256: file.sha256)
        return try await send(.post, "capture/recordings/\(recording.wire)/upload-session", body: Self.body(input), idempotencyKey: key)
    }

    func complete(_ recording: UUID, session: UUID, _ file: StagedRecording.File) async throws(APIError) -> ServerRecording {
        let input = CompleteInput(upload_session_id: session.wire, sha256: file.sha256, size_bytes: file.size)
        return try await send(.post, "capture/recordings/\(recording.wire)/complete", body: Self.body(input), idempotencyKey: "complete-\(session.wire)")
    }

    func discard(_ recording: UUID, isDamaged: Bool) async throws(APIError) -> ServerRecording {
        try await send(.post, "capture/recordings/\(recording.wire)/discard", body: Self.body(["reason": isDamaged ? "local_file_damaged" : "not_wanted"]))
    }

    /// Newest first, as the server sends them.
    func recordings() async throws(APIError) -> [ServerRecording] {
        var recordings: [ServerRecording] = []
        var cursor: String?
        repeat {
            let page: Page = try await send(.get, "capture/recordings", query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
            recordings += page.items
            cursor = page.next_cursor == cursor ? nil : page.next_cursor
        } while cursor != nil
        return recordings
    }

    private static func body(_ input: some Encodable) throws(APIError) -> Data {
        do { return try ContractCoder.encoder.encode(input) } catch { throw .invalidResponse(requestID: nil) }
    }
}
