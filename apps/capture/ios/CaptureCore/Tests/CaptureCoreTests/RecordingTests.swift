import Foundation
import XCTest
@testable import CaptureCore

/// Stands in for AES-GCM on Linux: reversible, and any change of contents, label or length is detected.
private let testCipher = PieceCipher(overhead: 28) { clear, label in
    Data(clear.map { $0 ^ 0x5A }) + checksum(clear, label)
} open: { sealed, label in
    let clear = Data(sealed.dropLast(28).map { $0 ^ 0x5A })
    guard Data(sealed.suffix(28)) == checksum(clear, label) else { throw SealedFileError.damaged }
    return clear
}

private func checksum(_ parts: Data...) -> Data {
    var value: UInt64 = 14_695_981_039_346_656_037
    for part in parts { for byte in part { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 } }
    return Data(String(format: "%028llx", value).utf8)
}

struct TestHash: ContentHash {
    private var contents = Data()
    mutating func update(_ data: Data) { contents += data }
    func hex() -> String { String(decoding: checksum(contents), as: UTF8.self) }
}

let testRecordingCrypto = RecordingCrypto(cipher: testCipher) { TestHash() }

func testRecord(fps: Int = 30, minMS: Int = 1000, maxMS: Int = 60_000, maxBytes: Int = 1_900_000_000) throws -> RecordingRecord {
    try JSONDecoder().decode(RecordingRecord.self, from: JSONSerialization.data(withJSONObject: [
        "maxVideoBytes": maxBytes,
        "id": "00000000-0000-4000-8000-000000000004", "taskID": UUID().uuidString, "taskTitle": "Test", "reservationID": UUID().uuidString,
        "deviceID": UUID().uuidString, "profileVersionID": "00000000-0000-4000-8000-000000000001", "specificationVersionID": UUID().uuidString,
        "bindingVersion": 1, "fps": fps, "minDurationMS": minMS, "maxDurationMS": maxMS, "orientation": "landscape", "timezoneOffsetMinutes": 420,
        "mediaKey": Data(count: 32).base64EncodedString(), "state": "CREATED",
    ] as [String: Any]))
}

final class RecordingStateTests: XCTestCase {
    /// Every pair of states, so that a new transition cannot appear unnoticed.
    func testAllTransitions() throws {
        let allowed: Set<String> = [
            "CREATED>PREFLIGHT_PASSED", "CREATED>PREFLIGHT_FAILED", "CREATED>TASK_EXPIRED", "CREATED>DISCARDED_BY_USER",
            "PREFLIGHT_FAILED>PREFLIGHT_PASSED", "PREFLIGHT_FAILED>TASK_EXPIRED", "PREFLIGHT_FAILED>DISCARDED_BY_USER",
            "PREFLIGHT_PASSED>RECORDING", "PREFLIGHT_PASSED>PREFLIGHT_FAILED", "PREFLIGHT_PASSED>TASK_EXPIRED", "PREFLIGHT_PASSED>DISCARDED_BY_USER",
            "RECORDING>PAUSED_INTERRUPTED", "RECORDING>FINALIZING", "RECORDING>RECORDING_FAILED",
            "PAUSED_INTERRUPTED>RECORDING", "PAUSED_INTERRUPTED>FINALIZING", "PAUSED_INTERRUPTED>RECORDING_FAILED",
            "RECORDING_FAILED>FINALIZING", "RECORDING_FAILED>DISCARDED_BY_USER",
            "FINALIZING>STAGED_ENCRYPTED", "FINALIZING>FINALIZE_FAILED",
            "FINALIZE_FAILED>FINALIZING", "FINALIZE_FAILED>DISCARDED_BY_USER",
            "STAGED_ENCRYPTED>UPLOAD_QUEUED", "STAGED_ENCRYPTED>DISCARDED_BY_USER",
            "UPLOAD_QUEUED>UPLOADING", "UPLOAD_QUEUED>UPLOAD_PAUSED", "UPLOAD_QUEUED>DISCARDED_BY_USER",
            "UPLOADING>UPLOAD_QUEUED", "UPLOADING>UPLOAD_PAUSED", "UPLOADING>UPLOAD_FAILED", "UPLOADING>UPLOADED", "UPLOADING>CHECKSUM_MISMATCH",
            "UPLOADING>DISCARDED_BY_USER", "UPLOAD_PAUSED>UPLOAD_QUEUED", "UPLOAD_PAUSED>DISCARDED_BY_USER",
            "UPLOAD_FAILED>UPLOAD_QUEUED", "UPLOAD_FAILED>DISCARDED_BY_USER", "UPLOADED>CHECKSUM_MISMATCH", "UPLOADED>UPLOAD_FAILED", "CHECKSUM_MISMATCH>UPLOAD_QUEUED", "CHECKSUM_MISMATCH>DISCARDED_BY_USER",
        ]
        for from in RecordingState.allCases {
            for to in RecordingState.allCases {
                XCTAssertEqual(from.canBecome(to), allowed.contains("\(from.rawValue)>\(to.rawValue)"), "\(from) > \(to)")
            }
            XCTAssertFalse(from.needsRecovery && from.isEmpty)
        }
    }

    func testRecordRefusesAnInvalidTransitionAndSurvivesCoding() throws {
        var record = try testRecord()
        XCTAssertThrowsError(try record.become(.recording))
        XCTAssertEqual(record.state, .created)
        try record.become(.preflightPassed)
        XCTAssertEqual(try JSONDecoder().decode(RecordingRecord.self, from: JSONEncoder().encode(record)), record)
    }
}

final class RecordingFileTests: XCTestCase {
    private var folder: URL!
    private var now: Int64 = 5_000_000_000
    private let start: Int64 = 4_900_000_000
    private let wall = referenceDate
    private let format = VideoFormat(codec: .h264, width: 1920, height: 1080, configuration: Data([1, 2, 3]))

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var files: RecordingFiles { RecordingFiles(folder: folder, id: try! testRecord().id, crypto: testRecordingCrypto) }

    private func writer(hasMotion: Bool = false, maxBytes: Int = 1_900_000_000) throws -> RecordingWriter {
        try RecordingWriter(files: files, record: testRecord(maxBytes: maxBytes), hasMotion: hasMotion, reserveBytes: 1000) { [unowned self] in
            (wall.addingTimeInterval(Double(now - 5_000_000_000) / 1e9), now)
        }
    }

    private func add(_ range: Range<Int>, to writer: RecordingWriter, from time: Int64, size: Int = 1000) throws {
        for index in range {
            let frame = EncodedFrame(data: Data(repeating: UInt8(index % 251), count: size), time: time + Int64(index - range.lowerBound) * 33_333_333,
                                     exposureUS: index % 2 == 0 ? 8000 : nil, isKey: index % 30 == 0 || index == range.lowerBound, format: format)
            now = max(now, frame.time + 20_000_000)
            try writer.add(frame)
        }
    }

    /// The limit counts the finished file with its index, across a pause, and nothing is added after it.
    func testVideoEndsBeforeTheSizeLimit() throws {
        let limit = 100_000
        let writer = try writer(maxBytes: limit)
        try add(0..<45, to: writer, from: now)
        try writer.pause(.appBackgrounded)
        now += 2_000_000_000
        try writer.resume()
        XCTAssertThrowsError(try add(45..<300, to: writer, from: now)) { XCTAssertEqual($0 as? RecordingWriter.Failure, .sizeReached) }
        XCTAssertThrowsError(try add(300..<301, to: writer, from: now, size: 1), "Not even a small frame")
        try writer.close()
        let staged = try RecordingFinisher(files: files).finish()
        let size = try video().count
        XCTAssertEqual(staged.video.size, size)
        XCTAssertLessThanOrEqual(size, limit)
        XCTAssertGreaterThan(size, limit - 3000, "It does not end long before the limit")
        XCTAssertEqual(try sidecarLines().filter { $0["type"] as? String == "frame" }.count, staged.frames)
    }

    func testLongestLengthForASize() {
        XCTAssertEqual(VideoSizeLimit.longestMS(bytes: 50_000_000, bitRate: 10_000_000, fps: 30), 39_000)
        XCTAssertEqual(VideoSizeLimit.longestMS(bytes: 1000, bitRate: 10_000_000, fps: 30), 0)
    }

    private func sidecarLines() throws -> [[String: Any]] {
        let text = String(decoding: try files.sidecarContents(), as: UTF8.self)
        XCTAssertTrue(text.hasSuffix("\n"))
        return try text.split(separator: "\n").map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
    }

    private func video() throws -> Data {
        let file = try files.openVideo()
        return try file.read(0, count: file.size)
    }

    private func boxes(_ data: Data) -> [(type: String, contents: Data)] {
        var result: [(String, Data)] = [], rest = data
        while rest.count >= 8 {
            let size = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            result.append((String(decoding: rest.dropFirst(4).prefix(4), as: UTF8.self), Data(rest.prefix(size).dropFirst(8))))
            rest = Data(rest.dropFirst(size))
        }
        XCTAssertTrue(rest.isEmpty)
        return result
    }

    func testNormalRecording() throws {
        let writer = try writer(hasMotion: true)
        writer.lost(.late, at: start - 10)
        writer.add(.acceleration(time: start - 5, x: 0, y: 0, z: -1), from: .accelerometer)
        writer.add(.acceleration(time: start + 1_200_000, x: 0, y: 0, z: -1), from: .accelerometer)
        try add(0..<90, to: writer, from: start)
        writer.lost(.outOfBuffers, at: start + 3_000_000_000)
        try writer.note(.thermalStateChanged(.serious))
        XCTAssertEqual(writer.durationMS, 2999)
        try writer.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.reserve.path))

        let result = try RecordingFinisher(files: files).finish()
        XCTAssertEqual(result.frames, 90)
        XCTAssertEqual(result.durationMS, 2999)
        XCTAssertEqual(result.fpsMilli, 30_000)
        XCTAssertEqual(result.interruptions, 0)
        XCTAssertFalse(result.isRecovered)
        XCTAssertEqual(result.startedAt.timeIntervalSince(wall), -0.1, accuracy: 0.001)
        XCTAssertEqual(result.events.map(\.seq), [1, 2, 3])
        XCTAssertEqual(result.events.map(\.kind), [.started, .thermalStateChanged(.serious), .finalized(durationMS: 2999)])

        let lines = try sidecarLines()
        XCTAssertEqual(lines.first?["type"] as? String, "header")
        XCTAssertEqual(lines.first?["imu"] as? Bool, true)
        let frames = lines.filter { $0["type"] as? String == "frame" }
        XCTAssertEqual(frames.map { $0["n"] as? Int }, Array(0..<90))
        XCTAssertEqual(frames[0]["t_us"] as? Int, 0)
        XCTAssertEqual(frames[1]["t_us"] as? Int, 33_333)
        XCTAssertEqual(frames[1]["pts_us"] as? Int, 33_333)
        XCTAssertTrue(frames[1]["exposure_us"] is NSNull)
        XCTAssertEqual(lines.filter { $0["type"] as? String == "drop" }.map { $0["reason"] as? String }, ["out_of_buffers"])
        let motion = lines.filter { $0["type"] as? String == "imu" }
        XCTAssertEqual(motion.count, 1)
        XCTAssertEqual(motion[0]["samples"] as? [[Int]], [[1200, 0, 0, 9_806_650]])
        XCTAssertEqual(lines.last?["type"] as? String, "end")
        XCTAssertEqual(lines.last?["closed"] as? String, "normal")

        let data = try video()
        XCTAssertEqual(result.video, .init(sha256: String(decoding: checksum(data), as: UTF8.self), size: data.count))
        XCTAssertEqual(boxes(data).map(\.type), ["ftyp", "mdat", "mdat", "mdat", "moov"])
        XCTAssertEqual(boxes(data).filter { $0.type == "mdat" }.map(\.contents.count).reduce(0, +), 90_000)
        XCTAssertEqual(result.sidecar.size, try files.sidecarContents().count)
        XCTAssertNil(try Data(contentsOf: folder.appending(path: "journal")).range(of: Data("h264".utf8)), "The journal is encrypted")
    }

    /// The recording clock runs on during a pause, the video does not.
    func testInterruption() throws {
        let writer = try writer()
        try add(0..<10, to: writer, from: start)
        try writer.pause(.appBackgrounded)
        try writer.pause(.incomingCall)
        now += 2_000_000_000
        try writer.resume()
        try add(10..<20, to: writer, from: now)
        try writer.close()
        let result = try RecordingFinisher(files: files).finish()

        XCTAssertEqual(result.durationMS, 666)
        XCTAssertEqual(result.interruptions, 1)
        XCTAssertEqual(result.events.map(\.kind), [.started, .interruptionBegan(.appBackgrounded), .interruptionEnded(gapMS: 2000), .finalized(durationMS: 666)])
        XCTAssertEqual(result.events.map(\.offsetMS), result.events.map(\.offsetMS).sorted())
        let frames = try sidecarLines().filter { $0["type"] as? String == "frame" }
        XCTAssertEqual(frames.map { $0["n"] as? Int }, Array(0..<20))
        XCTAssertEqual(try XCTUnwrap(frames[10]["pts_us"] as? Int) - (try XCTUnwrap(frames[9]["pts_us"] as? Int)), 33_333)
        XCTAssertGreaterThan(try XCTUnwrap(frames[10]["t_us"] as? Int) - (try XCTUnwrap(frames[9]["t_us"] as? Int)), 2_000_000)
    }

    func testRecoversAfterTheAppWasClosed() throws {
        var writer: RecordingWriter? = try writer()
        try add(0..<100, to: writer!, from: start, size: 5000)
        writer = nil
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.reserve.path))
        let result = try RecordingFinisher(files: files).finish(closedBy: .processKilled)
        XCTAssertTrue((90..<100).contains(result.frames), "At most the last second is lost: \(result.frames)")
        XCTAssertTrue(result.isRecovered)
        XCTAssertEqual(result.events.map(\.kind), [.started, .interruptionBegan(.processKilled), .finalized(durationMS: result.durationMS)])
        XCTAssertEqual(try sidecarLines().last?["closed"] as? String, "recovered")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.reserve.path))

        // A second run, for example after the app was closed while finishing, gives the same files and events.
        XCTAssertEqual(try RecordingFinisher(files: files).finish(closedBy: .processKilled), result)
    }

    /// Cuts the files at many places, as a crash or a dead battery could.
    func testRecoversFromTornFiles() throws {
        for name in ["video", "sidecar", "journal"] {
            for part in 1...9 {
                try FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                now = 5_000_000_000
                var writer: RecordingWriter? = try writer()
                try add(0..<150, to: writer!, from: start, size: 5000)
                writer = nil
                let url = folder.appending(path: name)
                let contents = try Data(contentsOf: url)
                try contents.prefix(contents.count * part / 10).write(to: url)

                guard let result = try? RecordingFinisher(files: files).finish(closedBy: .processKilled) else {
                    XCTAssertLessThan(part, 4, "\(name) \(part)")
                    continue
                }
                let lines = try sidecarLines(), data = try video()
                XCTAssertEqual(lines.filter { $0["type"] as? String == "frame" }.count, result.frames)
                XCTAssertEqual(lines.last?["frames"] as? Int, result.frames)
                XCTAssertEqual(boxes(data).filter { $0.type == "mdat" }.map(\.contents.count).reduce(0, +), result.frames * 5000)
                XCTAssertEqual(boxes(data).last?.type, "moov")
            }
        }
    }

    func testNothingRecorded() throws {
        _ = try writer()
        XCTAssertThrowsError(try RecordingFinisher(files: files).finish(closedBy: .processKilled)) { XCTAssertEqual($0 as? RecordingFinisher.Failure, .nothingRecorded) }
    }

    func testFramesMustAdvance() throws {
        let writer = try writer()
        try add(0..<2, to: writer, from: start)
        XCTAssertThrowsError(try add(2..<3, to: writer, from: start)) { XCTAssertEqual($0 as? RecordingWriter.Failure, .frameOrder) }
    }

    func testSealedFile() throws {
        let url = folder.appending(path: "file")
        let contents = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        var file: SealedFile? = try SealedFile(url: url, label: "a", cipher: testCipher)
        for start in stride(from: 0, to: contents.count, by: 90_001) { try file!.append(contents[start..<min(start + 90_001, contents.count)]) }
        file = nil

        let reopened = try SealedFile(url: url, label: "a", cipher: testCipher)
        XCTAssertEqual(reopened.size, contents.count)
        XCTAssertEqual(try reopened.read(0, count: .max / 2), contents)
        XCTAssertEqual(try reopened.read(65_500, count: 100), contents[65_500..<65_600])
        try reopened.truncate(to: 300_000)
        try reopened.append(Data([9]))
        XCTAssertEqual(try reopened.read(299_999, count: 10), Data([contents[299_999], 9]))

        // Pieces of another file, or changed ones, are refused.
        XCTAssertThrowsError(try SealedFile(url: url, label: "b", cipher: testCipher).read(0, count: 1))
        var stored = try Data(contentsOf: url)
        stored[5] ^= 1
        try stored.write(to: url)
        let damaged = try SealedFile(url: url, label: "a", cipher: testCipher)
        XCTAssertThrowsError(try damaged.read(0, count: 1)) { XCTAssertEqual($0 as? SealedFileError, .damaged) }
    }

    func testEventsMatchTheContractExample() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../../packages/json-schemas/capture/examples/recording-event-log.json")
        let log = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let known: Set<String> = ["recording_started", "interruption_began", "interruption_ended", "recording_finalized"]
        let events = try XCTUnwrap(log["events"] as? [[String: Any]]).filter { known.contains($0["type"] as? String ?? "") }
        XCTAssertEqual(events.count, 4)
        let data = try JSONSerialization.data(withJSONObject: events)
        let decoded = try ContractCoder.decoder.decode([RecordingEvent].self, from: data)
        let encoded = try JSONSerialization.jsonObject(with: ContractCoder.encoder.encode(decoded))
        XCTAssertEqual(encoded as? NSArray, events as NSArray)
    }
}
