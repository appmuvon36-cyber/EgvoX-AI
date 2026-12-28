import AVFoundation
import CaptureCore
import XCTest
@testable import EgvoXCapture

/// The real encoder, files and player with drawn frames in place of the camera.
final class RecordingTests: XCTestCase {
    private var keychain = Keychain()
    private var directory = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        keychain = Keychain(service: "tests.\(UUID().uuidString)")
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try keychain.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private var library: RecordingLibrary { RecordingLibrary(support: directory, account: "account-1", keychain: keychain) }

    private func newRecord(maxBytes: Int = 1_900_000_000) throws -> RecordingRecord {
        var record = try JSONDecoder().decode(RecordingRecord.self, from: JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString, "taskID": UUID().uuidString, "taskTitle": "Private title", "reservationID": UUID().uuidString,
            "deviceID": UUID().uuidString, "profileVersionID": UUID().uuidString, "specificationVersionID": UUID().uuidString, "bindingVersion": 1,
            "fps": 30, "maxVideoBytes": maxBytes, "minDurationMS": 1000, "maxDurationMS": 60_000, "orientation": "landscape", "timezoneOffsetMinutes": 420,
            "mediaKey": RecordingCrypto.newKey().base64EncodedString(), "state": "CREATED",
        ] as [String: Any]))
        try record.become(.preflightPassed)
        return record
    }

    /// Records for `seconds` and returns the engine, still open.
    private func record(_ record: RecordingRecord, in library: RecordingLibrary, seconds: Double) async throws -> (RecordingEngine, DrawnFrames) {
        let source = DrawnFrames(fps: 30)
        let engine = RecordingEngine(source: source, codecs: [.hevc, .h264], needsMotion: false, record: record, files: try await library.files(for: record))
        source.start { engine.handle($0) }
        try await engine.begin()
        try await Task.sleep(for: .seconds(seconds))
        return (engine, source)
    }

    func testRecordedVideoPlaysAndIsEncrypted() async throws {
        let library = library
        var record = try newRecord()
        try await library.save(record)
        let (engine, source) = try await self.record(record, in: library, seconds: 2)
        try record.become(.recording)
        engine.interrupt(.incomingCall)
        for await update in engine.updates { if case .paused(let reason) = update { XCTAssertEqual(reason, .incomingCall); break } }
        try await engine.resume()
        try await Task.sleep(for: .seconds(1.5))
        try await engine.finish()
        source.stop()

        let finished = try await library.finish(record)
        let staged = try XCTUnwrap(finished?.staged)
        XCTAssertEqual(staged.interruptions, 1)
        XCTAssertEqual(staged.format.width, 640)
        XCTAssertTrue((2000...5000).contains(staged.durationMS), "\(staged.durationMS)")

        let files = try await library.files(for: record)
        let video = try SealedVideo(files: files)
        let asset = video.asset()
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds * 1000, Double(staged.durationMS), accuracy: 50)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 640, height: 360))
        let metadata = try await asset.load(.metadata)
        XCTAssertTrue(metadata.isEmpty, "No location or other metadata")

        // Every frame decodes. AVAssetReader needs a file, so this copy exists in the test only.
        let copy = directory.appending(path: "copy.mp4")
        let file = try files.openVideo()
        try file.read(0, count: file.size).write(to: copy)
        let local = AVURLAsset(url: copy)
        let reader = try AVAssetReader(asset: local)
        let localTracks = try await local.loadTracks(withMediaType: .video)
        let localTrack = try XCTUnwrap(localTracks.first)
        let output = AVAssetReaderTrackOutput(track: localTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        while let sample = output.copyNextSampleBuffer() { if CMSampleBufferGetImageBuffer(sample) != nil { frames += 1 } }
        XCTAssertEqual(reader.status, .completed, "\(String(describing: reader.error))")
        XCTAssertEqual(frames, staged.frames)

        // Nothing readable on disk, and nothing in backups.
        let root = directory.appending(path: "Recordings")
        let paths = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL])
        XCTAssertGreaterThanOrEqual(paths.count, 4)
        for path in paths where !path.hasDirectoryPath {
            let bytes = try Data(contentsOf: path)
            for text in ["ftyp", "moov", "avcC", "hvcC", "recording_sidecar", "Private title"] { XCTAssertNil(bytes.range(of: Data(text.utf8)), "\(text) in \(path.lastPathComponent)") }
        }
        let account = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        XCTAssertEqual(try account.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testRecordingEndsAtTheSizeLimit() async throws {
        let library = library
        var record = try newRecord(maxBytes: 100_000)
        try await library.save(record)
        let (engine, source) = try await self.record(record, in: library, seconds: 0)
        try record.become(.recording)
        for await update in engine.updates { if update == .reachedSize { break } }
        try await engine.finish()
        source.stop()
        let finished = try await library.finish(record)
        let staged = try XCTUnwrap(finished?.staged)
        XCTAssertLessThanOrEqual(staged.video.size, 100_000)
        XCTAssertGreaterThan(staged.frames, 0)
    }

    func testRecordingSurvivesTheEndOfTheAppAndOtherAccounts() async throws {
        let library = library
        var record = try newRecord()
        try await library.save(record)
        try record.become(.recording)
        try await library.save(record)
        let (engine, source) = try await self.record(record, in: library, seconds: 2.5)
        source.stop()
        engine.interrupt(.appBackgrounded)
        for await update in engine.updates { if case .paused = update { break } }

        // Another account sees nothing of it.
        let other = RecordingLibrary(support: directory, account: "account-2", keychain: keychain)
        try await other.recover(closedBy: .processKilled)
        let foreign = try await other.recordings()
        XCTAssertTrue(foreign.isEmpty)

        let reopened = self.library
        try await reopened.recover(closedBy: .processKilled)
        let found = try await reopened.recordings()
        XCTAssertEqual(found.map(\.state), [.stagedEncrypted])
        XCTAssertEqual(found.first?.staged?.isRecovered, true)

        try await reopened.delete(record.id)
        let left = try await reopened.recordings()
        XCTAssertTrue(left.isEmpty)
    }

    func testChangesAreSavedWholeOrNotAtAll() async throws {
        let library = library
        var record = try newRecord()
        try record.become(.recording)
        try await library.save(record)
        let changed = try await library.amend(record.id) { try $0.become(.pausedInterrupted) }
        XCTAssertEqual(changed?.state, .pausedInterrupted)
        do {
            _ = try await library.amend(record.id) {
                try $0.become(.recording)
                throw CancellationError()
            }
            XCTFail("Expected an error")
        } catch {}
        var found = try await self.library.recordings()
        XCTAssertEqual(found.map(\.state), [.pausedInterrupted])
        let missing = try await library.amend(UUID()) { _ in }
        XCTAssertNil(missing)

        await library.deleteAll()
        found = try await self.library.recordings()
        XCTAssertTrue(found.isEmpty)
    }

    func testCancelledCountdownLeavesNothing() async throws {
        let library = library
        try await library.save(try newRecord())
        try await library.recover(closedBy: .processKilled)
        let left = try await library.recordings()
        XCTAssertTrue(left.isEmpty)
    }
}
