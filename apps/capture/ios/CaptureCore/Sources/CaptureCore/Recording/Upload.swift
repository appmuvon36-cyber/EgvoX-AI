import Foundation

/// The two files of a recording, with the names of the contract. The small one goes first, so that the server can refuse it
/// before the video is sent.
public enum UploadKind: String, Codable, CaseIterable, Sendable {
    case sidecar, video

    var mimeType: String {
        switch self {
        case .sidecar: "application/x-ndjson"
        case .video: "video/mp4"
        }
    }
}

/// How far the hand-over to the server has come. It is saved with the recording, so that it goes on after any interruption.
public struct Upload: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        /// Names the upload session. The same key opens the same session again; a new one starts the file over.
        var sessionKey = UUID().wire
        /// Where the storage takes the rest of the file.
        var location: URL?
        public internal(set) var sent = 0
        /// The server has been told that the file is complete.
        public internal(set) var isComplete = false
    }

    /// Why the server refused, or why the files cannot be sent.
    public struct Problem: Codable, Equatable, Sendable {
        public enum Local: String, Codable, Sendable { 
            case damagedFile, storageRefused
            /// The server has closed the recording. Its files cannot be sent any more.
            case ended
        }

        public let code: String?
        public let requestID: String?
        public let reasons: [String]
        /// Found by the app, not by the server.
        public let local: Local?

        init(_ local: Local) { (code, requestID, reasons, self.local) = (nil, nil, [], local) }
        init(code: String?, requestID: String?, reasons: [String]) { (self.code, self.requestID, self.reasons, local) = (code, requestID, reasons, nil) }

        public var refusal: CaptureRefusal? { code.flatMap(CaptureRefusal.init(rawValue:)) }
    }

    var registerKey = UUID().wire
    /// The server was asked to register it, and the answer may have been lost.
    var hasAskedToRegister = false
    /// The server's ID, once it has registered the recording. Its slot is then used.
    public internal(set) var recordingID: UUID?
    var lastEventSeq = 0
    var sidecar = File()
    var video = File()
    /// The contributor agreed to send this one with mobile data.
    public internal(set) var allowsMobile = false
    public internal(set) var problem: Problem?

    public var sentBytes: Int { sidecar.sent + video.sent }

    subscript(_ kind: UploadKind) -> File {
        get { kind == .video ? video : sidecar }
        set { if kind == .video { video = newValue } else { sidecar = newValue } }
    }
}

extension RecordingRecord {
    /// It stopped, and trying again could help. A damaged, ended or late recording can only be discarded.
    public var canBeSentAgain: Bool {
        guard state == .uploadFailed || state == .checksumMismatch else { return false }
        let problem = upload?.problem
        return problem?.local != .damagedFile && problem?.local != .ended
            && problem?.refusal != .reservationExpired && problem?.refusal != .taskExpired
    }

    /// While it is being sent it has to be paused first.
    public var canDiscard: Bool { state != .uploading && state.canBecome(.discardedByUser) }

    /// The server uses the slot for this recording, so it has to agree before the files here go.
    public var isRegistered: Bool { upload?.recordingID != nil && upload?.problem?.local != .ended }

    /// The server may have registered it without this phone knowing.
    var mayBeRegistered: Bool { upload.map { $0.hasAskedToRegister && $0.recordingID == nil && $0.problem?.code == nil } ?? false }

    public var uploadBytes: Int { staged.map { $0.video.size + $0.sidecar.size } ?? 0 }

    /// Sent by the contributor: from here on the queue takes it.
    public mutating func send() throws(InvalidTransition) {
        try become(.uploadQueued)
        upload = Upload()
    }

    /// Agrees to the cost for this recording only.
    public mutating func allowMobile() { upload?.allowsMobile = true }

    /// The server refused it, or the files cannot be sent. Only the contributor can go on.
    public mutating func refuse(_ problem: Upload.Problem) throws(InvalidTransition) {
        try become(.uploadFailed)
        upload?.problem = problem
    }

    /// These files arrived different from the ones on this phone and start over. The contributor decides when, because it costs data.
    public mutating func mismatch(_ files: Set<UploadKind>) throws(InvalidTransition) {
        try become(.checksumMismatch)
        for kind in files { upload?[kind] = Upload.File() }
    }

    /// - Parameter reservation: a later reservation of the same task. It is used only while the server has not registered the recording.
    public mutating func retry(for reservation: UUID? = nil) throws(InvalidTransition) {
        try become(.uploadQueued)
        upload?.problem = nil
        if let reservation, reservation != reservationID, upload?.recordingID == nil {
            reservationID = reservation
            acceptUntil = nil
            upload?.registerKey = UUID().wire
        }
    }
}
