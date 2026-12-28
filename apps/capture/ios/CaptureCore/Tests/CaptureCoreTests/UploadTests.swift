import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CaptureCore

/// The recording endpoints and the storage behind them, in memory. Hashes are checked as in the contract.
actor StubStorage: HTTPTransport, ChunkTransport {
    private struct Session { var kind = "", size = 0, sha = "", isExpired = false }

    private(set) var calls: [String] = []
    private(set) var events: [Int] = []
    private(set) var registrations: [String: String] = [:]
    private(set) var uploads: [String: Data] = [:]
    private(set) var hosts: Set<String> = []
    private var sessions: [String: Session] = [:]
    private var keys: [String: String] = [:]
    private var verified: Set<String> = []
    private var mismatched: Set<String> = []
    private let recording = "00000000-0000-4000-8000-0000000000aa"

    // Faults, each used once unless said otherwise.
    var failures: [String: [HTTPResult]] = [:]
    var chunksUntilOffline: Int?
    var partial = false
    /// No part arrives until this ends or the sender gives up.
    var holdsChunks = false
    private(set) var cellular: Set<Bool> = []
    var verifiesAtOnce = true
    var ended: String?
    /// The recording is registered, but the answer never arrives.
    var losesRegistration = false
    private(set) var reason: String?
    var corrupts: String?
    var endpoint = "https://auth.example.invalid/storage/v1/upload/resumable"

    func set(_ change: @Sendable (isolated StubStorage) -> Void) { change(self) }
    func verifyAll() { verified = ["video", "sidecar"] }
    func expireSessions() { for key in sessions.keys { sessions[key]?.isExpired = true } }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let url = request.url!, method = request.httpMethod ?? "GET"
        hosts.insert(url.host() ?? "")
        let name = url.path.contains("/upload/resumable") ? (method == "HEAD" ? "offset" : "create") : url.lastPathComponent
        calls.append(name)
        if var queue = failures[name], !queue.isEmpty {
            defer { failures[name] = queue }
            return queue.removeFirst()
        }
        let key = request.value(forHTTPHeaderField: "Idempotency-Key") ?? ""
        let body = (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        switch name {
        case "recordings" where method == "GET":
            return try json(200, ["items": registrations.isEmpty ? [] : [mirror()], "next_cursor": NSNull()])
        case "recordings":
            registrations[body["client_recording_id"] as! String] = body["reservation_id"] as? String
            if losesRegistration { throw URLError(.networkConnectionLost) }
            return try json(201, mirror())
        case "events":
            let numbers = (body["events"] as! [[String: Any]]).map { $0["seq"] as! Int }
            guard numbers.first == (events.last ?? 0) + 1 else { return try refusal(409, "event_sequence_conflict", ["last_seq": events.last ?? 0]) }
            events += numbers
            return try json(200, ["accepted": numbers.count, "duplicates": 0, "last_seq": events.last!])
        case "upload-session":
            let id = keys[key] ?? UUID().wire
            keys[key] = id
            if sessions[id]?.isExpired == true { return try refusal(410, "upload_session_expired") }
            sessions[id] = Session(kind: body["kind"] as! String, size: body["size_bytes"] as! Int, sha: body["sha256"] as! String)
            return try json(201, ["id": id, "status": "created", "expires_at": "2027-01-15T08:00:00.000Z", "upload": [
                "protocol": "tus", "endpoint": endpoint, "headers": ["x-signature": "token"], "metadata": ["objectName": id], "chunk_size": 100_000,
            ] as [String: Any]])
        case "create":
            let id = String(decoding: Data(base64Encoded: String(request.value(forHTTPHeaderField: "Upload-Metadata")!.dropFirst("objectName ".count)))!, as: UTF8.self)
            uploads[id] = Data()
            return HTTPResult(status: 201, headers: ["Location": "/storage/v1/upload/resumable/\(id)"])
        case "offset":
            let id = url.lastPathComponent
            guard let data = uploads[id], sessions[id]?.isExpired != true else { return HTTPResult(status: 404) }
            return HTTPResult(status: 200, headers: ["Upload-Offset": String(data.count)])
        case "discard":
            ended = "DISCARDED_BY_USER"
            reason = body["reason"] as? String
            return try json(200, mirror())
        case "complete":
            let session = sessions[body["upload_session_id"] as! String]!, data = uploads[body["upload_session_id"] as! String]!
            guard data.count == session.size else { return try refusal(409, "upload_incomplete") }
            var hash = TestHash()
            hash.update(corrupts == session.kind ? Data() : data)
            if corrupts == session.kind { corrupts = nil }
            guard hash.hex() == session.sha else { return try refusal(422, "checksum_mismatch") }
            if verifiesAtOnce { verified.insert(session.kind) }
            return try json(200, mirror())
        default: return HTTPResult(status: 500)
        }
    }

    func send(_ request: URLRequest, body: Data, progress: @escaping @Sendable (Int) -> Void) async throws -> HTTPResult {
        calls.append("chunk")
        cellular.insert(request.allowsCellularAccess)
        while holdsChunks { try await Task.sleep(for: .milliseconds(2)) }
        if let left = chunksUntilOffline {
            if left == 0 {
                chunksUntilOffline = nil
                throw URLError(.networkConnectionLost)
            }
            chunksUntilOffline = left - 1
        }
        let id = request.url!.lastPathComponent
        guard let data = uploads[id], sessions[id]?.isExpired != true else { return HTTPResult(status: 404) }
        guard request.value(forHTTPHeaderField: "Upload-Offset") == String(data.count) else { return HTTPResult(status: 409) }
        progress(body.count)
        uploads[id]! += partial ? body.prefix(body.count / 2) : body
        partial = false
        return HTTPResult(status: 204, headers: ["Upload-Offset": String(uploads[id]!.count)])
    }

    private func mirror() -> [String: Any] {
        ["id": recording, "client_recording_id": registrations.keys.first!, "task_id": UUID().wire, "state": ended ?? (verified.count == 2 ? "SERVER_REGISTERED" : "UPLOADING"),
         "sha256_verified": verified.count == 2, "pending_uploads": ["video", "sidecar"].filter { !verified.contains($0) }, "last_event_seq": events.last ?? 0,
         "created_at": "2027-01-15T08:00:00.000Z"]
    }

    func contents(_ kind: String) -> [Data] { sessions.filter { $0.value.kind == kind }.compactMap { uploads[$0.key] } }
}

func refusal(_ status: Int, _ code: String, _ details: [String: Any] = [:]) throws -> HTTPResult {
    try json(status, ["error": ["code": code, "message": "No", "details": details, "request_id": "r"] as [String: Any]])
}

/// About 360 KB of video, so four parts.
func stagedRecording(in folder: URL) throws -> (RecordingRecord, RecordingFiles) {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var record = try testRecord()
    let files = RecordingFiles(folder: folder, id: record.id, crypto: testRecordingCrypto)
    let writer = try RecordingWriter(files: files, record: record, hasMotion: false, reserveBytes: 10) { (referenceDate, 0) }
    for index in 0..<90 {
        try writer.add(EncodedFrame(data: Data(repeating: UInt8(index), count: 4000), time: Int64(index) * 33_333_333, exposureUS: 8000, isKey: index % 30 == 0,
                                    format: VideoFormat(codec: .h264, width: 1920, height: 1080, configuration: Data([1]))))
    }
    try writer.close()
    let result = try RecordingFinisher(files: files).finish()
    for state in [RecordingState.preflightPassed, .recording, .finalizing] { try record.become(state) }
    try record.stage(result)
    return (record, files)
}

func testUploader(_ server: StubStorage) async throws -> RecordingUploader { try await testUploads(server).uploader }

func testUploads(_ server: StubStorage) async throws -> (uploader: RecordingUploader, reviews: ReviewRepository) {
    let sessions = SessionManager(auth: AuthClient(configuration: try testConfiguration(), transport: server), store: MemoryStore(testSession()), now: { referenceDate })
    try await sessions.restore()
    let client = APIClient(configuration: try testConfiguration(), sessions: sessions, transport: server, language: { "en" })
    let api = CaptureAPI(api: client, deviceID: UUID()) { throw APIError.offline }
    return (RecordingUploader(api: api, project: try testConfiguration().supabaseURL, transport: server, chunks: server),
            ReviewRepository(capture: api, api: client, cache: MemoryCache()))
}

final class UploadTests: XCTestCase {
    private var folder: URL!
    private let server = StubStorage()

    private actor Store {
        var record: RecordingRecord
        var isClosed = false
        init(_ record: RecordingRecord) { self.record = record }
        func change(_ change: @Sendable (inout Upload) -> Void) throws -> Upload {
            guard !isClosed, var upload = record.upload else { throw CancellationError() }
            change(&upload)
            // What is saved has to survive the end of the app.
            record.upload = try JSONDecoder().decode(Upload.self, from: JSONEncoder().encode(upload))
            return upload
        }
        func edit(_ change: @Sendable (inout RecordingRecord) throws -> Void) rethrows { try change(&record) }
        func close() { isClosed = true }
    }

    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func add(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func staged() throws -> (Store, RecordingFiles) {
        var (record, files) = try stagedRecording(in: folder)
        try record.send()
        try record.become(.uploading)
        return (Store(record), files)
    }

    private func uploader() async throws -> RecordingUploader { try await testUploader(server) }

    private func run(_ store: Store, _ files: RecordingFiles, _ sent: Sent = Sent()) async throws -> RecordingUploader.Outcome {
        try await uploader().run(await store.record, files: files, overMobile: false, save: { try await store.change($0) }) { sent.add($0) }
    }

    func testSendsEverythingOnce() async throws {
        let (store, files) = try staged()
        let sent = Sent()
        let outcome = try await run(store, files, sent)
        XCTAssertEqual(outcome, .confirmed)
        let video = try files.openVideo()
        let arrived = await server.contents("video")
        XCTAssertEqual(arrived, [try video.read(0, count: video.size)])
        let sidecar = await server.contents("sidecar")
        XCTAssertEqual(sidecar, [try files.sidecarContents()])
        let events = await server.events
        let record = await store.record
        XCTAssertEqual(events, record.staged?.events.map(\.seq))
        XCTAssertEqual(record.upload?.sentBytes, record.uploadBytes)
        XCTAssertEqual(sent.all.last, record.uploadBytes)
        XCTAssertEqual(sent.all, sent.all.sorted())
        let hosts = await server.hosts
        XCTAssertEqual(hosts, ["api.example.invalid", "auth.example.invalid"])

        // Called again, nothing is sent a second time (FR-C-33).
        let before = await server.calls.count
        let again = try await run(store, files)
        XCTAssertEqual(again, .confirmed)
        let calls = await server.calls.dropFirst(before)
        XCTAssertEqual(Array(calls), ["recordings"])
    }

    func testContinuesAfterAnInterruption() async throws {
        let (store, files) = try staged()
        await server.set { $0.chunksUntilOffline = 3 }
        await assertThrows(APIError.offline) { _ = try await self.run(store, files) }
        let sent = await store.record.upload?.video.sent
        XCTAssertEqual(sent, 200_000)
        await server.set { $0.partial = true }
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .confirmed)
        let calls = await server.calls
        XCTAssertEqual(calls.filter { $0 == "create" }.count, 2, "One upload for each file")
        XCTAssertEqual(calls.filter { $0 == "offset" }.count, 1)
        let video = try files.openVideo()
        let arrived = await server.contents("video")
        XCTAssertEqual(arrived, [try video.read(0, count: video.size)])
    }

    func testAnEndedSessionIsReplaced() async throws {
        let (store, files) = try staged()
        await server.set { $0.chunksUntilOffline = 2 }
        await assertThrows(APIError.offline) { _ = try await self.run(store, files) }
        await server.expireSessions()
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .confirmed)
    }

    func testEventsGoOnWhereTheServerStands() async throws {
        let (store, files) = try staged()
        // The answer to the first batch was lost.
        _ = try await run(store, files)
        await store.edit { $0.upload?.lastEventSeq = 0 }
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .confirmed)
        let events = await server.events
        XCTAssertEqual(events, Array(1...events.count))
    }

    func testWaitsUntilTheServerHasCheckedTheFiles() async throws {
        let (store, files) = try staged()
        await server.set { $0.verifiesAtOnce = false }
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .waiting)
        let record = await store.record
        let waiting = try await uploader().check(record)
        XCTAssertEqual(waiting, .waiting)
        await server.verifyAll()
        let checked = try await uploader().check(record)
        XCTAssertEqual(checked, .confirmed)
    }

    func testADamagedTransferStartsOverWhenAskedTo() async throws {
        let (store, files) = try staged()
        await server.set { $0.corrupts = "video" }
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .mismatch([.video]))
        try await store.edit {
            try $0.mismatch([.video])
            try $0.retry()
            try $0.become(.uploading)
        }
        let sent = await store.record.upload
        XCTAssertEqual(sent?.video.sent, 0)
        XCTAssertEqual(sent?.sidecar.isComplete, true)
        let again = try await run(store, files)
        XCTAssertEqual(again, .confirmed)
    }

    func testARefusalKeepsTheRecording() async throws {
        let (store, files) = try staged()
        let refusals = [try refusal(403, "task_not_eligible", ["reasons": ["country_not_allowed"]]), try refusal(409, "reservation_expired")]
        await server.set { $0.failures["recordings"] = refusals }
        let first = try await run(store, files)
        guard case .refused(let problem) = first else { return XCTFail("\(first)") }
        XCTAssertEqual(problem.refusal, .taskNotEligible)
        XCTAssertEqual(problem.reasons, ["country_not_allowed"])
        try await store.edit { try $0.refuse(problem) }
        var record = await store.record
        XCTAssertTrue(record.canDiscard)

        // Offline for so long that the reservation ended, and the task was reserved again.
        let second = UUID(), key = record.upload?.registerKey
        try record.retry(for: second)
        XCTAssertEqual(record.reservationID, second)
        XCTAssertNotEqual(record.upload?.registerKey, key)
        XCTAssertNil(record.upload?.problem)
        try record.become(.uploading)
        let expired = try await run(Store(record), files)
        guard case .refused(let expiry) = expired else { return XCTFail("\(expired)") }
        XCTAssertEqual(expiry.refusal, .reservationExpired)
        let outcome = try await run(Store(record), files)
        XCTAssertEqual(outcome, .confirmed)
        let registrations = await server.registrations
        XCTAssertEqual(registrations, [record.id.wire: second.wire])
    }

    func testABusyServerIsTriedAgainLater() async throws {
        let (store, files) = try staged()
        await server.set { $0.failures["upload-session"] = [HTTPResult(status: 503)] }
        do {
            _ = try await run(store, files)
            XCTFail("Expected an error")
        } catch let error as APIError {
            guard case .rejected(status: 503, _, _, _, _) = error else { return XCTFail("\(error)") }
        }
    }

    func testDamagedFileIsNotSent() async throws {
        let (store, files) = try staged()
        let url = folder.appending(path: "video")
        var bytes = try Data(contentsOf: url)
        bytes[150_000] ^= 1
        try bytes.write(to: url)
        let outcome = try await run(store, files)
        XCTAssertEqual(outcome, .refused(.init(.damagedFile)))
        let calls = await server.calls
        XCTAssertEqual(calls.last, "chunk")
        XCTAssertFalse(calls.dropFirst(calls.lastIndex(of: "create")!).contains("complete"))
    }

    func testFilesOnlyGoToTheProject() async throws {
        for endpoint in ["https://evil.invalid/upload/resumable", "http://auth.example.invalid/upload/resumable", "https://auth.example.invalid:444/upload/resumable"] {
            let (store, files) = try staged()
            await server.set { $0.endpoint = endpoint }
            await assertThrows(APIError.invalidResponse(requestID: nil)) { _ = try await self.run(store, files) }
            try FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let hosts = await server.hosts
        XCTAssertEqual(hosts, ["api.example.invalid"])
    }

    func testStopsWhenItIsPaused() async throws {
        let (store, files) = try staged()
        await store.close()
        do {
            _ = try await run(store, files)
            XCTFail("Expected an error")
        } catch { XCTAssertTrue(error is CancellationError) }
        let calls = await server.calls
        XCTAssertTrue(calls.isEmpty)
    }
}
