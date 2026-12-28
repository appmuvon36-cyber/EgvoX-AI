import Foundation

/// Takes one recording from the phone to the server: registration, event log, both files, confirmation (FR-C-26, FR-C-30 to
/// FR-C-35). Every finished step is saved before the next one, so it can be stopped anywhere and called again.
public struct RecordingUploader: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The server has checked both files. Only now may the copy on this phone go (FR-C-35).
        case confirmed
        /// Everything was sent and the server has not finished checking.
        case waiting
        /// These files arrived different from the ones on this phone.
        case mismatch(Set<UploadKind>)
        /// Only the contributor can go on.
        case refused(Upload.Problem)
    }

    /// Changes and saves the progress, and returns the saved value. It throws when the recording is no longer being sent.
    public typealias Save = @Sendable (@escaping @Sendable (inout Upload) -> Void) async throws -> Upload

    private static let maxEvents = 500
    private static let maxBatchBytes = 200 * 1024
    private static let maxRenewals = 2

    private let api: CaptureAPI
    private var tus: TusClient

    /// - Parameter project: the address of the Supabase project, the only place that files are sent to.
    public init(api: CaptureAPI, project: URL, transport: any HTTPTransport, chunks: any ChunkTransport) {
        self.api = api
        tus = TusClient(project: project, transport: transport, chunks: chunks)
    }

    /// Throws `APIError` when it should be tried again later. `progress` reports all bytes of the recording that have left the phone.
    /// - Parameter overMobile: when false, iOS itself keeps the files off mobile data, also while the app is suspended.
    public func run(_ record: RecordingRecord, files: RecordingFiles, overMobile: Bool, save: Save,
                    progress: @escaping @Sendable (Int) -> Void) async throws -> Outcome {
        var sender = self
        sender.tus.overMobile = overMobile
        do { return try await sender.send(record, files, save, progress) } catch let error as APIError {
            guard case .rejected(let status, let code, _, let requestID, let details) = error, !Self.passes(status) else { throw error }
            return .refused(.init(code: code, requestID: requestID, reasons: details.reasons))
        }
    }

    /// What the server says about a recording that has been sent.
    public func check(_ record: RecordingRecord) async throws(APIError) -> Outcome {
        let recordings = try await api.recordings()
        return recordings.first { $0.id == record.upload?.recordingID }.map(Self.judge) ?? .waiting
    }

    /// Gives up a recording that the server has not received completely. Returns once the server no longer counts on it.
    func discard(_ record: RecordingRecord) async throws(APIError) {
        var id = record.isRegistered ? record.upload?.recordingID : nil
        if record.mayBeRegistered { id = try await api.recordings().first { $0.clientRecordingID == record.id }?.id }
        guard let id else { return }
        let server = try await api.discard(id, isDamaged: record.upload?.problem?.local == .damagedFile)
        guard server.state == "DISCARDED_BY_USER" else { throw .invalidResponse(requestID: nil) }
    }

    func history() async throws(APIError) -> [ServerRecording] { try await api.recordings() }

    /// Whether a refusal ends by itself.
    private static func passes(_ status: Int) -> Bool { [401, 408, 425, 429].contains(status) || status >= 500 }

    private static func judge(_ server: ServerRecording) -> Outcome {
        if server.isVerified { return .confirmed }
        // Ended without both files having been verified, so nothing more is taken for it.
        if ["REJECTED", "POLICY_BLOCKED", "PROCESSING_FAILED", "DISCARDED_BY_USER"].contains(server.state) { return .refused(.init(.ended)) }
        guard server.state == "CHECKSUM_MISMATCH" else { return .waiting }
        let files = Set(server.pendingUploads.compactMap(UploadKind.init(rawValue:)))
        return .mismatch(files.isEmpty ? Set(UploadKind.allCases) : files)
    }

    private func send(_ record: RecordingRecord, _ files: RecordingFiles, _ save: Save, _ progress: @escaping @Sendable (Int) -> Void) async throws -> Outcome {
        guard let staged = record.staged else { return .refused(.init(.damagedFile)) }
        let id = try await register(record, staged, save)
        try await sendEvents(id, record.id, staged.events, save)
        var server: ServerRecording?
        for kind in UploadKind.allCases {
            do { server = try await sendFile(id, kind, kind == .video ? staged.video : staged.sidecar, files, save, progress) ?? server } catch let error as APIError {
                guard error.captureRefusal == .checksumMismatch else { throw error }
                return .mismatch([kind])
            } catch TusClient.Failure.refused {
                return .refused(.init(.storageRefused))
            } catch is SealedFileError {
                return .refused(.init(.damagedFile))
            }
        }
        if let server { return Self.judge(server) }
        return try await api.recordings().first { $0.id == id }.map(Self.judge) ?? .waiting
    }

    private func register(_ record: RecordingRecord, _ staged: StagedRecording, _ save: Save) async throws -> UUID {
        let upload = try await save { if $0.recordingID == nil { $0.hasAskedToRegister = true } }
        if let id = upload.recordingID { return id }
        var server: ServerRecording
        do { server = try await api.register(record, staged, key: upload.registerKey) } catch {
            guard Self.isKeyConflict(error) else { throw error }
            server = try await api.register(record, staged, key: try await save { $0.registerKey = UUID().wire }.registerKey)
        }
        let (id, seq) = (server.id, server.lastEventSeq)
        _ = try await save { ($0.recordingID, $0.lastEventSeq) = (id, seq) }
        return id
    }

    private func sendEvents(_ id: UUID, _ record: UUID, _ events: [RecordingEvent], _ save: Save) async throws {
        var last = try await save { _ in }.lastEventSeq
        var isCorrected = false
        while true {
            let batch = try Self.batch(events.filter { $0.seq > last })
            if batch.isEmpty { return }
            let next: Int
            do { next = try await api.append(batch, of: record, to: id) } catch {
                guard case .rejected(_, "event_sequence_conflict", _, _, let details) = error, let known = details.lastEventSeq, !isCorrected else { throw error }
                isCorrected = true
                next = known
            }
            guard next != last else { throw APIError.invalidResponse(requestID: nil) }
            last = next
            _ = try await save { $0.lastEventSeq = next }
        }
    }

    /// Stays below the limits of the contract: 500 events and 256 KiB in one request.
    private static func batch(_ events: [RecordingEvent]) throws -> [RecordingEvent] {
        var bytes = 0
        var batch: [RecordingEvent] = []
        for event in events.prefix(maxEvents) {
            bytes += try ContractCoder.encoder.encode(event).count + 1
            if bytes > maxBatchBytes, !batch.isEmpty { break }
            batch.append(event)
        }
        return batch
    }

    /// Nil when the file had been completed before.
    private func sendFile(_ id: UUID, _ kind: UploadKind, _ staged: StagedRecording.File, _ files: RecordingFiles, _ save: Save,
                          _ progress: @escaping @Sendable (Int) -> Void) async throws -> ServerRecording? {
        var renewals = 0
        while true {
            let upload = try await save { _ in }
            let file = upload[kind]
            if file.isComplete { return nil }
            let before = upload.sentBytes - file.sent
            do {
                let session = try await api.openSession(id, kind, staged, key: file.sessionKey)
                try await transfer(session.upload, kind, file, staged, files, save) { progress(before + $0) }
                let server = try await api.complete(id, session: session.id, staged)
                _ = try await save {
                    $0[kind].sent = staged.size
                    $0[kind].isComplete = true
                }
                return server
            } catch TusClient.Failure.gone {
                renewals += 1
                guard renewals <= Self.maxRenewals else { throw APIError.rejected(status: 503, code: nil, message: nil, requestID: nil) }
                _ = try await save { $0[kind] = Upload.File() }
            } catch let error as APIError {
                guard case .rejected(_, let code, _, _, _) = error else { throw error }
                if code == "recording_already_registered" { return nil }
                renewals += 1
                guard renewals <= Self.maxRenewals else { throw error }
                // An ended session answers its old key with one of these.
                if code == "upload_session_expired" || Self.isKeyConflict(error) {
                    _ = try await save { $0[kind] = Upload.File() }
                } else if code != CaptureRefusal.uploadIncomplete.rawValue { throw error }
            }
        }
    }

    private func transfer(_ target: UploadTarget, _ kind: UploadKind, _ file: Upload.File, _ staged: StagedRecording.File, _ files: RecordingFiles, _ save: Save,
                          _ progress: @escaping @Sendable (Int) -> Void) async throws {
        guard target.proto == "tus", target.chunkSize > 0 else { throw APIError.invalidResponse(requestID: nil) }
        let contents = try StagedContents(files, kind)
        guard contents.size == staged.size else { throw SealedFileError.damaged }
        let location: URL
        var offset = 0
        if let known = file.location {
            location = known
            offset = try await tus.offset(target, known)
        } else { location = try await tus.create(target, size: staged.size) }
        while true {
            let sent = offset
            _ = try await save {
                $0[kind].location = location
                $0[kind].sent = sent
            }
            progress(offset)
            if offset >= staged.size { return }
            let part = try contents.read(offset, count: min(target.chunkSize, staged.size - offset))
            let next = try await tus.append(target, location, part, at: offset, progress: progress)
            // Nothing was taken: better to wait than to send the same part over and over.
            guard next != offset else { throw APIError.offline }
            offset = next
        }
    }

    private static func isKeyConflict(_ error: APIError) -> Bool {
        guard case .rejected(_, "idempotency_key_conflict", _, _, _) = error else { return false }
        return true
    }
}

/// A finished file, decrypted in memory only.
struct StagedContents: Sendable {
    let size: Int
    private let files: RecordingFiles
    /// The sidecar is small and stored as a list. The video is opened again for each part, because `SealedFile` belongs to one thread.
    private let sidecar: Data?

    init(_ files: RecordingFiles, _ kind: UploadKind) throws {
        self.files = files
        sidecar = kind == .sidecar ? try files.sidecarContents() : nil
        size = try sidecar?.count ?? files.openVideo().size
    }

    func read(_ offset: Int, count: Int) throws -> Data {
        if let sidecar { return Data(sidecar.dropFirst(offset).prefix(count)) }
        let part = try files.openVideo().read(offset, count: count)
        guard part.count == count else { throw SealedFileError.damaged }
        return part
    }
}
