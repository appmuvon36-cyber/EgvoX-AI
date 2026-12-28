import Foundation

/// One encoded frame. Times are nanoseconds on the continuous clock, which keeps running while the phone sleeps.
public struct EncodedFrame: Sendable {
    public let data: Data
    public let time: Int64
    public let exposureUS: Int64?
    public let isKey: Bool
    public let format: VideoFormat

    public init(data: Data, time: Int64, exposureUS: Int64?, isKey: Bool, format: VideoFormat) {
        self.data = data
        self.time = time
        self.exposureUS = exposureUS
        self.isKey = isKey
        self.format = format
    }
}

/// Writes a recording while it happens: video, sidecar, events and the journal that makes all of it recoverable. Frames are
/// saved about once a second, always complete with their sidecar lines. Used from one queue.
public final class RecordingWriter {
    public enum Failure: Error, Equatable {
        case storageFull, frameOrder
        /// The finished video would be larger than the server accepts. This frame and all later ones are left out.
        case sizeReached
    }

    private struct Reading {
        let time: Int64
        let line: (_ zero: Int64) -> String
    }

    private let profileID: UUID
    private let recordingID: UUID
    private let hasMotion: Bool
    private let reserveBytes: Int
    private let frameDuration: Int64
    private let maxBytes: Int
    private let files: RecordingFiles
    private let video: SealedFile
    private let sidecar: SealedLog
    private let journal: SealedLog
    /// The wall clock now and the continuous clock now.
    private let clock: () -> (date: Date, time: Int64)

    /// Time of the first frame, the zero of the recording clock.
    public private(set) var zero: Int64?
    private var startedAt = Date()
    private var lastFrame: (time: Int64, presentation: Int64)?
    private var continuesRun = false
    private var formats: [VideoFormat] = []
    private var frames = 0
    private var groups = 0
    private var isFull = false
    private var events = 0
    private var pausedAt: Int64?

    private var group: FrameGroup?
    private var groupData = Data()
    private var lines = ""
    private var motion: [MotionSensor: [MotionSample]] = [:]
    /// Losses reported before the first frame was encoded. They count only if they happened after it.
    private var early: [Reading] = []

    /// Length of the video so far.
    public var durationMS: Int { Int((lastFrame.map { $0.presentation + frameDuration } ?? 0) / 1000) }
    public private(set) var bytes = 0

    /// - Parameter reserveBytes: storage to set aside for finishing the file.
    public init(files: RecordingFiles, record: RecordingRecord, hasMotion: Bool, reserveBytes: Int,
                clock: @escaping () -> (date: Date, time: Int64)) throws {
        self.files = files
        self.clock = clock
        self.hasMotion = hasMotion
        self.reserveBytes = reserveBytes
        profileID = record.profileVersionID
        recordingID = record.id
        maxBytes = record.maxVideoBytes ?? VideoSizeLimit.standard
        frameDuration = Int64(1_000_000 / record.fps)
        do {
            try Data(count: reserveBytes).write(to: files.reserve)
            video = try files.openVideo()
            sidecar = try files.openSidecar()
            journal = try files.openJournal()
            try video.append(MP4.start)
        } catch { throw Self.failure(error) }
    }

    /// Storage that finishing a recording of this length needs: the index of the video and the end of the sidecar.
    public static func reserveBytes(for record: RecordingRecord) -> Int { record.maxDurationMS / 1000 * record.fps * 16 + 1_048_576 }

    public func add(_ frame: EncodedFrame) throws {
        // A later, smaller frame could fit, but it cannot be decoded without the ones before it.
        isFull = isFull || finishedSize(with: frame) > maxBytes
        guard !isFull else { throw Failure.sizeReached }
        if zero == nil { try begin(at: frame.time) }
        guard let zero, lastFrame.map({ frame.time > $0.time }) ?? true else { throw Failure.frameOrder }

        let time = (frame.time - zero) / 1000
        // A pause is closed in the video: the next frame follows after one normal frame time.
        let presentation = lastFrame.map { continuesRun ? $0.presentation + (time - ($0.time - zero) / 1000) : $0.presentation + frameDuration } ?? 0
        if formats.last != frame.format {
            try flush()
            try record(.format(frame.format))
            formats.append(frame.format)
        }
        var current = group ?? FrameGroup(format: formats.count - 1)
        if frame.isKey { current.keys.append(current.sizes.count) }
        current.sizes.append(frame.data.count)
        current.times.append(presentation)
        group = current
        groupData.append(frame.data)
        lines += Sidecar.frame(frames, time: time, presentation: presentation, exposure: frame.exposureUS)
        frames += 1
        lastFrame = (frame.time, presentation)
        continuesRun = true
        if presentation + frameDuration - current.times[0] >= 1_000_000 { try flush() }
    }

    /// The size of the whole file, with its index, if the recording ended after this frame.
    private func finishedSize(with frame: EncodedFrame) -> Int {
        let isNewFormat = formats.last != frame.format
        let open = (group == nil ? 0 : 1) + (group == nil || isNewFormat ? 1 : 0)
        let media = video.size + groupData.count + open * MP4.boxHeader + frame.data.count
        return media + MP4.indexLimit(frames: frames + 1, groups: groups + open, formats: formats + (isNewFormat ? [frame.format] : []))
    }

    public func lost(_ reason: FrameLoss, at time: Int64) {
        let reading = Reading(time: time) { zero in Sidecar.drop(time: (time - zero) / 1000, reason: reason) }
        guard let zero else { return early.append(reading) }
        if time >= zero { lines += reading.line(zero) }
    }

    public func add(_ sample: MotionSample, from sensor: MotionSensor) {
        guard hasMotion, pausedAt == nil, zero.map({ sample.time >= $0 }) ?? true else { return }
        motion[sensor, default: []].append(sample)
        // Before the first frame it is not known which samples count, so only the latest are kept.
        if zero == nil { motion[sensor] = motion[sensor]?.suffix(200) } else if motion[sensor]!.count >= 100 { writeMotion(sensor) }
    }

    /// Ends a run. Everything up to here is saved before this returns.
    public func pause(_ reason: RecordingEvent.Interruption) throws {
        guard zero != nil, pausedAt == nil else { return }
        let time = clock().time
        pausedAt = time
        continuesRun = false
        do { try save(reason, at: time) } catch Failure.storageFull {
            // This is what the reserve is for.
            try? FileManager.default.removeItem(at: files.reserve)
            try save(reason, at: time)
        }
    }

    private func save(_ reason: RecordingEvent.Interruption, at time: Int64) throws {
        try flush()
        try log(.interruptionBegan(reason), at: time)
        try synchronize()
    }

    public func resume() throws {
        guard let paused = pausedAt else { return }
        do { if !FileManager.default.fileExists(atPath: files.reserve.path) { try Data(count: reserveBytes).write(to: files.reserve) } } catch {
            try? FileManager.default.removeItem(at: files.reserve)
            throw Self.failure(error)
        }
        let time = clock().time
        try log(.interruptionEnded(gapMS: Int((time - paused) / 1_000_000)), at: time)
        pausedAt = nil
    }

    public func note(_ kind: RecordingEvent.Kind) throws {
        guard zero != nil else { return }
        try log(kind, at: clock().time)
    }

    /// Saves what is still in memory. `RecordingFinisher` completes the files.
    public func close() throws {
        for sensor in MotionSensor.allCases { writeMotion(sensor) }
        try? FileManager.default.removeItem(at: files.reserve)
        try flush()
        try synchronize()
    }

    private func begin(at time: Int64) throws {
        let now = clock()
        zero = time
        startedAt = now.date.addingTimeInterval(-Double(now.time - time) / 1e9)
        lines = Sidecar.header(recording: recordingID, profile: profileID, startedAt: startedAt, hasMotion: hasMotion)
        lines += early.filter { $0.time >= time }.map { $0.line(time) }.joined()
        early = []
        for sensor in motion.keys { motion[sensor]?.removeAll { $0.time < time } }
        try record(.start(at: startedAt, frameDuration: frameDuration))
        try log(.started, at: time)
    }

    private func log(_ kind: RecordingEvent.Kind, at time: Int64) throws {
        let offset = Int((time - (zero ?? time)) / 1_000_000)
        let event = RecordingEvent(seq: events + 1, offsetMS: offset, at: startedAt.addingTimeInterval(Double(offset) / 1000), kind: kind)
        try record(.event(event))
        events += 1
    }

    private func writeMotion(_ sensor: MotionSensor) {
        guard let zero, let samples = motion[sensor], !samples.isEmpty else { return }
        for start in stride(from: 0, to: samples.count, by: 200) {
            lines += Sidecar.motion(sensor, Array(samples[start..<min(start + 200, samples.count)]), zero: zero)
        }
        motion[sensor] = nil
    }

    /// Saves the pending frames and lines together, or nothing of them.
    private func flush() throws {
        let marks = (video: video.size, sidecar: (sidecar.end, sidecar.count))
        do {
            if !lines.isEmpty { try sidecar.append(Data(lines.utf8)) }
            if let group {
                try video.append(MP4.mediaHeader(group) + groupData)
                try journal.append(JSONEncoder.journal.encode(JournalEntry.frames(group)))
            }
        } catch {
            try? video.truncate(to: marks.video)
            try? sidecar.rollBack(to: marks.sidecar)
            throw Self.failure(error)
        }
        bytes = video.size
        if group != nil { groups += 1 }
        lines = ""
        group = nil
        groupData = Data()
    }

    private func record(_ entry: JournalEntry) throws {
        do { try journal.append(JSONEncoder.journal.encode(entry)) } catch { throw Self.failure(error) }
    }

    private func synchronize() throws {
        do {
            try video.synchronize()
            try sidecar.synchronize()
            try journal.synchronize()
        } catch { throw Self.failure(error) }
    }

    private static func failure(_ error: any Error) -> any Error { error.isStorageFull ? Failure.storageFull : error }
}

extension JSONEncoder {
    static var journal: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }
}

extension JSONDecoder {
    static var journal: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

extension Error {
    var isStorageFull: Bool {
        let error = self as NSError
        if error.domain == NSPOSIXErrorDomain { return error.code == Int(ENOSPC) }
        if (self as? CocoaError)?.code == .fileWriteOutOfSpace { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? any Error)?.isStorageFull ?? false
    }
}
