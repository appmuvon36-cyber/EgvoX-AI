import Foundation

/// The part of the recording life cycle that happens on this phone (PRD §6.1). A recording that the server has verified is
/// deleted here; from then on only the server knows its state.
public enum RecordingState: String, Codable, CaseIterable, Sendable {
    case created = "CREATED"
    case preflightFailed = "PREFLIGHT_FAILED"
    case preflightPassed = "PREFLIGHT_PASSED"
    case recording = "RECORDING"
    case pausedInterrupted = "PAUSED_INTERRUPTED"
    case recordingFailed = "RECORDING_FAILED"
    case finalizing = "FINALIZING"
    case finalizeFailed = "FINALIZE_FAILED"
    case stagedEncrypted = "STAGED_ENCRYPTED"
    case uploadQueued = "UPLOAD_QUEUED"
    case uploading = "UPLOADING"
    case uploadPaused = "UPLOAD_PAUSED"
    case uploadFailed = "UPLOAD_FAILED"
    /// Everything was sent; the server is checking the files.
    case uploaded = "UPLOADED"
    case checksumMismatch = "CHECKSUM_MISMATCH"
    case taskExpired = "TASK_EXPIRED"
    case discardedByUser = "DISCARDED_BY_USER"

    public func canBecome(_ next: RecordingState) -> Bool { Self.transitions[self]!.contains(next) }

    private static let transitions: [RecordingState: Set<RecordingState>] = [
        .created: [.preflightPassed, .preflightFailed, .taskExpired, .discardedByUser],
        .preflightFailed: [.preflightPassed, .taskExpired, .discardedByUser],
        .preflightPassed: [.recording, .preflightFailed, .taskExpired, .discardedByUser],
        .recording: [.pausedInterrupted, .finalizing, .recordingFailed],
        .pausedInterrupted: [.recording, .finalizing, .recordingFailed],
        // What was recorded before a failure can still be saved.
        .recordingFailed: [.finalizing, .discardedByUser],
        .finalizing: [.stagedEncrypted, .finalizeFailed],
        .finalizeFailed: [.finalizing, .discardedByUser],
        .stagedEncrypted: [.uploadQueued, .discardedByUser],
        .uploadQueued: [.uploading, .uploadPaused, .discardedByUser],
        .uploading: [.uploadQueued, .uploadPaused, .uploadFailed, .uploaded, .checksumMismatch, .discardedByUser],
        .uploadPaused: [.uploadQueued, .discardedByUser],
        .uploadFailed: [.uploadQueued, .discardedByUser],
        .uploaded: [.checksumMismatch, .uploadFailed],
        .checksumMismatch: [.uploadQueued, .discardedByUser],
        .taskExpired: [], .discardedByUser: [],
    ]

    /// Media exists and is not final yet, so it has to be recovered when the app starts.
    public var needsRecovery: Bool { [.recording, .pausedInterrupted, .recordingFailed, .finalizing, .finalizeFailed].contains(self) }
    /// Nothing was recorded and nothing can follow.
    public var isEmpty: Bool { [.created, .preflightFailed, .preflightPassed, .taskExpired, .discardedByUser].contains(self) }
    /// The queue works on it without the contributor.
    public var isUnderway: Bool { [.uploadQueued, .uploading, .uploaded].contains(self) }
    /// The contributor has sent it, and it is still on this phone.
    public var isSent: Bool { [.uploadQueued, .uploading, .uploadPaused, .uploadFailed, .uploaded, .checksumMismatch].contains(self) }
}

/// One recording as this phone knows it. It is saved at every change of state.
public struct RecordingRecord: Codable, Equatable, Identifiable, Sendable {
    public struct InvalidTransition: Error, Equatable {
        public let from: RecordingState
        public let to: RecordingState
    }

    /// The contract's `client_recording_id`.
    public let id: UUID
    public let taskID: UUID
    public let taskTitle: String
    /// A reservation that ended while the phone was offline may be replaced by a later one of the same task.
    public internal(set) var reservationID: UUID
    /// Shown until the server has registered the recording. Nothing is refused or deleted because of it.
    public internal(set) var acceptUntil: Date?
    public let deviceID: UUID
    public let profileVersionID: UUID
    public let specificationVersionID: UUID
    public let bindingVersion: Int
    public let fps: Int
    public let minDurationMS: Int
    public let maxDurationMS: Int
    /// The largest video that the server accepted when the instructions were fetched. Nil in recordings made before this rule.
    public let maxVideoBytes: Int?
    /// The video ended because the next frame would have made it larger than that.
    public var endedBySize: Bool?
    public let orientation: CaptureProfile.Orientation
    public let timezoneOffsetMinutes: Int
    /// The key of this recording only. The app stores the record sealed under the device key, which wraps this one.
    public let mediaKey: Data
    public private(set) var state = RecordingState.created
    public internal(set) var staged: StagedRecording?
    /// Set once the contributor has sent the recording.
    public internal(set) var upload: Upload?
    /// The profile forbids mobile data, whatever the contributor chooses. Nil in recordings made before C5.
    public let needsWiFi: Bool?
    /// Set at the start when the phone gives advice. Nil in recordings made before C6.
    public let guidance: GuidanceTerms?
    /// The sentences of the catalog by key, for the review. Nil without prompts.
    public let sentences: [String: LocalizedText]?

    public init(id: UUID = UUID(), task: CaptureTask, reservation: Reservation, profile: CaptureProfile, specificationVersionID: UUID, maxVideoBytes: Int, mediaKey: Data, guidance: GuidanceTerms? = nil, prompts: PromptTerms? = nil,
                timeZone: TimeZone = .current, now: Date = Date()) {
        self.id = id
        taskID = task.id
        taskTitle = task.summary.title
        reservationID = reservation.id
        acceptUntil = reservation.acceptUntil
        deviceID = reservation.deviceID
        profileVersionID = profile.versionID
        self.specificationVersionID = specificationVersionID
        bindingVersion = task.bindingVersion
        fps = profile.fps
        minDurationMS = profile.minDurationMS
        maxDurationMS = profile.maxDurationMS
        self.maxVideoBytes = maxVideoBytes
        orientation = profile.orientation
        timezoneOffsetMinutes = timeZone.secondsFromGMT(for: now) / 60
        self.mediaKey = mediaKey
        needsWiFi = profile.uploadNetwork == .wifiOnly
        self.guidance = guidance
        sentences = prompts?.sentences
    }

    public mutating func become(_ next: RecordingState) throws(InvalidTransition) {
        guard state.canBecome(next) else { throw InvalidTransition(from: state, to: next) }
        state = next
    }

    public mutating func stage(_ result: StagedRecording) throws(InvalidTransition) {
        try become(.stagedEncrypted)
        staged = result
    }
}

/// Facts about the finished files. Hashes and sizes are those of the contents before encryption.
public struct StagedRecording: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public let sha256: String
        public let size: Int
    }

    public let startedAt: Date
    public let durationMS: Int
    public let frames: Int
    public let fpsMilli: Int
    public let format: VideoFormat
    public let interruptions: Int
    /// The app was closed while recording and this file was rebuilt from what had been saved.
    public let isRecovered: Bool
    public let video: File
    public let sidecar: File
    public let events: [RecordingEvent]
}
