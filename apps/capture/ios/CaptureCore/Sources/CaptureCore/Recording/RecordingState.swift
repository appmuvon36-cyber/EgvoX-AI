import Foundation

/// The part of the recording life cycle that happens on this phone (PRD §6.1). The upload states follow in C5.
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
        .stagedEncrypted: [.discardedByUser],
        .taskExpired: [], .discardedByUser: [],
    ]

    /// Media exists and is not final yet, so it has to be recovered when the app starts.
    public var needsRecovery: Bool { [.recording, .pausedInterrupted, .recordingFailed, .finalizing, .finalizeFailed].contains(self) }
    /// Nothing was recorded and nothing can follow.
    public var isEmpty: Bool { [.created, .preflightFailed, .preflightPassed, .taskExpired, .discardedByUser].contains(self) }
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
    public let reservationID: UUID
    public let deviceID: UUID
    public let profileVersionID: UUID
    public let specificationVersionID: UUID
    public let bindingVersion: Int
    public let fps: Int
    public let minDurationMS: Int
    public let maxDurationMS: Int
    public let orientation: CaptureProfile.Orientation
    public let timezoneOffsetMinutes: Int
    /// The key of this recording only. The app stores the record sealed under the device key, which wraps this one.
    public let mediaKey: Data
    public private(set) var state = RecordingState.created
    public internal(set) var staged: StagedRecording?

    public init(id: UUID = UUID(), task: CaptureTask, reservation: Reservation, profile: CaptureProfile, specificationVersionID: UUID, mediaKey: Data,
                timeZone: TimeZone = .current, now: Date = Date()) {
        self.id = id
        taskID = task.id
        taskTitle = task.summary.title
        reservationID = reservation.id
        deviceID = reservation.deviceID
        profileVersionID = profile.versionID
        self.specificationVersionID = specificationVersionID
        bindingVersion = task.bindingVersion
        fps = profile.fps
        minDurationMS = profile.minDurationMS
        maxDurationMS = profile.maxDurationMS
        orientation = profile.orientation
        timezoneOffsetMinutes = timeZone.secondsFromGMT(for: now) / 60
        self.mediaKey = mediaKey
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
