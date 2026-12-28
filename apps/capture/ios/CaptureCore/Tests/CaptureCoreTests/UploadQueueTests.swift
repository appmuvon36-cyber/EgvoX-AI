import Foundation
import XCTest
@testable import CaptureCore

private actor MemoryRecordings: RecordingStore {
    private var records: [UUID: RecordingRecord] = [:]
    private var folders: [UUID: RecordingFiles] = [:]
    private(set) var deleted: [UUID] = []

    func add(_ record: RecordingRecord, _ files: RecordingFiles) { (records[record.id], folders[record.id]) = (record, files) }
    func recordings() -> [RecordingRecord] { records.values.sorted { $0.staged!.startedAt > $1.staged!.startedAt } }
    func files(for record: RecordingRecord) throws -> RecordingFiles { try XCTUnwrap(folders[record.id]) }

    func amend(_ id: UUID, _ change: @escaping @Sendable (inout RecordingRecord) throws -> Void) throws -> RecordingRecord? {
        guard var record = records[id] else { return nil }
        try change(&record)
        records[id] = record
        return record
    }

    func delete(_ id: UUID) {
        records[id] = nil
        deleted.append(id)
    }
}

@MainActor
final class UploadQueueTests: XCTestCase {
    private var folder: URL!
    private var queue: UploadQueue!
    private let server = StubStorage()
    private let store = MemoryRecordings()
    private var reservation: UUID?

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let uploads = try await testUploads(server)
        queue = UploadQueue(store: store, uploader: uploads.uploader, reviews: uploads.reviews, allowsMobile: false, currentReservation: { [unowned self] _ in reservation },
                            sleep: { try await Task.sleep(for: $0 / 1000) })
    }

    override func tearDown() async throws {
        await queue.close()
        try FileManager.default.removeItem(at: folder)
    }

    private func add(_ change: (inout RecordingRecord) throws -> Void = { try $0.send() }) async throws -> UUID {
        var (record, files) = try stagedRecording(in: folder.appending(path: UUID().uuidString))
        try change(&record)
        await store.add(record, files)
        return record.id
    }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0..<2000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Never: \(what), \(queue.recordings.map(\.state))", file: file, line: line)
    }

    private func state(_ id: UUID) -> RecordingState? { queue.recordings.first { $0.id == id }?.state }

    func testSendsOnWiFiAndDeletesOnlyWhatIsConfirmed() async throws {
        let id = try await add { _ in }
        queue.network = .wifi
        queue.start()
        await wait("idle") { queue.isIdle }
        XCTAssertEqual(state(id), .stagedEncrypted, "Nothing leaves the phone before the contributor sends it")
        let quiet = await server.calls
        XCTAssertEqual(quiet, [])

        await server.set { $0.verifiesAtOnce = false }
        await queue.send(id)
        await wait("sent") { state(id) == .uploaded }
        var deleted = await store.deleted
        XCTAssertEqual(deleted, [])
        await server.verifyAll()
        await wait("confirmed") { queue.recordings.isEmpty && queue.history != nil && queue.isIdle }
        deleted = await store.deleted
        XCTAssertEqual(deleted, [id])
        XCTAssertEqual(queue.history?.map(\.isVerified), [true])
    }

    func testMobileDataNeedsPermission() async throws {
        let id = try await add()
        queue.network = .mobile
        queue.start()
        await wait("idle") { queue.isIdle }
        XCTAssertEqual(state(id), .uploadQueued)
        XCTAssertFalse(queue.mayUseNetwork(queue.recordings[0]))
        await queue.allowMobile(id)
        await wait("confirmed") { queue.recordings.isEmpty }
        let cellular = await server.cellular
        XCTAssertEqual(cellular, [true])
    }

    func testProfileCanForbidMobileData() async throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(testRecord())) as! [String: Any]
        let strict = try JSONDecoder().decode(RecordingRecord.self, from: JSONSerialization.data(withJSONObject: object.merging(["needsWiFi": true]) { $1 }))
        queue.network = .mobile
        queue.allowsMobile = true
        XCTAssertFalse(queue.mayUseNetwork(strict))
        XCTAssertTrue(queue.mayUseNetwork(try testRecord()))
        queue.network = .wifi
        XCTAssertTrue(queue.mayUseNetwork(strict))
    }

    func testStopsForTheContributorTheNetworkAndTheCamera() async throws {
        let id = try await add()
        await server.set { $0.holdsChunks = true }
        queue.network = .wifi
        queue.start()
        await wait("uploading") { state(id) == .uploading }
        await queue.pause(id)
        await wait("idle") { queue.isIdle }
        XCTAssertEqual(state(id), .uploadPaused)

        await queue.resume(id)
        await wait("uploading") { state(id) == .uploading }
        queue.network = .mobile
        await wait("queued") { state(id) == .uploadQueued && queue.isIdle }
        queue.network = .wifi
        await wait("uploading") { state(id) == .uploading }
        queue.isRecording = true
        await wait("queued") { state(id) == .uploadQueued && queue.isIdle }

        await server.set { $0.holdsChunks = false }
        queue.isRecording = false
        await wait("confirmed") { queue.recordings.isEmpty }
        // The list is fetched just after the recording has left the queue.
        var registrations = 0
        for _ in 0..<2000 where registrations < 2 {
            registrations = await server.calls.filter { $0 == "recordings" }.count
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(registrations, 2, "Registered once, listed once at the end")
    }

    func testTriesAgainAfterAFailure() async throws {
        _ = try await add()
        await server.set { $0.failures["upload-session"] = [HTTPResult(status: 503), HTTPResult(status: 503)] }
        queue.network = .wifi
        queue.start()
        await wait("confirmed") { queue.recordings.isEmpty }
    }

    func testGoesOnAfterTheAppWasClosed() async throws {
        let id = try await add {
            try $0.send()
            try $0.become(.uploading)
        }
        queue.start()
        await wait("queued") { state(id) == .uploadQueued }
        queue.network = .wifi
        await wait("confirmed") { queue.recordings.isEmpty }
    }

    func testRefusalWaitsForTheContributor() async throws {
        let id = try await add()
        let answer = try refusal(409, "slot_already_recorded")
        await server.set { $0.failures["recordings"] = [answer] }
        queue.network = .wifi
        queue.start()
        await wait("refused") { state(id) == .uploadFailed && queue.isIdle }
        queue.network = .none
        queue.network = .wifi
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(state(id), .uploadFailed, "Never repeated on its own")
        XCTAssertTrue(queue.recordings[0].canBeSentAgain)
        try await queue.discard(id)
        XCTAssertTrue(queue.recordings.isEmpty)
    }

    func testAnEndedReservationIsReplacedOnce() async throws {
        let id = try await add(), next = UUID()
        let answer = try refusal(409, "reservation_expired")
        await server.set { $0.failures["recordings"] = [answer, answer] }
        reservation = next
        queue.network = .wifi
        queue.start()
        await wait("refused twice") { state(id) == .uploadFailed && queue.recordings[0].reservationID == next && queue.isIdle }
        XCTAssertFalse(queue.recordings[0].canBeSentAgain, "Too late")
        await queue.retry(id)
        await wait("confirmed") { queue.recordings.isEmpty }
        let registrations = await server.registrations
        XCTAssertEqual(Array(registrations.values), [next.wire])
    }

    func testARecordingThatTheServerEndedCanOnlyBeDiscarded() async throws {
        let id = try await add()
        await server.set { $0.verifiesAtOnce = false }
        queue.network = .wifi
        queue.start()
        await wait("sent") { state(id) == .uploaded }
        await server.set { $0.ended = "REJECTED" }
        await wait("ended") { state(id) == .uploadFailed && queue.isIdle }
        XCTAssertFalse(queue.recordings[0].canBeSentAgain)
        await queue.retry(id)
        XCTAssertEqual(state(id), .uploadFailed)
        try await queue.discard(id)
        XCTAssertTrue(queue.recordings.isEmpty)
    }

    func testARegisteredRecordingIsKeptUntilTheServerAgrees() async throws {
        let id = try await add(), offline = HTTPResult(status: 503)
        await server.set {
            $0.holdsChunks = true
            $0.failures["discard"] = [offline]
        }
        queue.network = .wifi
        queue.start()
        await wait("registered") { queue.recordings.first?.upload?.recordingID != nil && state(id) == .uploading }
        try await queue.discard(id)
        XCTAssertEqual(state(id), .uploading, "Paused first")
        await queue.pause(id)
        do {
            try await queue.discard(id)
            XCTFail("Expected an error")
        } catch {}
        XCTAssertEqual(state(id), .uploadPaused)
        var deleted = await store.deleted
        XCTAssertEqual(deleted, [])

        try await queue.discard(id)
        XCTAssertTrue(queue.recordings.isEmpty)
        deleted = await store.deleted
        XCTAssertEqual(deleted, [id])
        let reason = await server.reason
        XCTAssertEqual(reason, "not_wanted")
    }

    func testARecordingThatArrivedCannotBeDiscarded() async throws {
        let id = try await add(), answer = try refusal(409, "recording_not_discardable")
        await server.set {
            $0.holdsChunks = true
            $0.failures["discard"] = [answer]
        }
        queue.network = .wifi
        queue.start()
        await wait("registered") { queue.recordings.first?.upload?.recordingID != nil && state(id) == .uploading }
        await queue.pause(id)
        do {
            try await queue.discard(id)
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error.captureRefusal, .notDiscardable) }
        XCTAssertEqual(state(id), .uploadPaused)
    }

    func testALostRegistrationIsAlsoDiscardedOnTheServer() async throws {
        let id = try await add()
        await server.set { $0.losesRegistration = true }
        queue.network = .wifi
        queue.start()
        await wait("queued") { queue.recordings.first?.upload?.hasAskedToRegister == true && state(id) == .uploadQueued }
        queue.network = .none
        try await queue.discard(id)
        XCTAssertTrue(queue.recordings.isEmpty)
        let reason = await server.reason
        XCTAssertEqual(reason, "not_wanted")
    }
}
