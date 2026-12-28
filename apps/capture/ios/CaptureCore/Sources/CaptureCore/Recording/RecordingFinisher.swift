import Foundation

/// Completes the files of a recording: after a normal stop, after a failed attempt, or when the app starts again after it was
/// closed. Every run begins from what the journal says was saved, so it can be repeated.
public struct RecordingFinisher {
    public enum Failure: Error, Equatable {
        /// Not one frame was saved.
        case nothingRecorded
        case storageFull
        /// The files do not agree with each other, or cannot be decrypted.
        case damaged
    }

    private let files: RecordingFiles
    private let recording: UUID

    public init(files: RecordingFiles) {
        self.files = files
        recording = files.id
    }

    /// - Parameter cause: why the app ended while recording, or nil when the writer closed the files itself.
    public func finish(closedBy cause: RecordingEvent.Interruption? = nil) throws(Failure) -> StagedRecording {
        do {
            try? FileManager.default.removeItem(at: files.reserve)
            return try complete(cause)
        } catch let failure as Failure { throw failure } catch { throw error.isStorageFull ? .storageFull : .damaged }
    }

    private func complete(_ cause: RecordingEvent.Interruption?) throws -> StagedRecording {
        var startedAt: Date?, frameDuration: Int64 = 0
        var formats: [VideoFormat] = [], groups: [FrameGroup] = [], events: [RecordingEvent] = []
        let journal = try files.openJournal()
        try journal.readAll { entry in
            switch try JSONDecoder.journal.decode(JournalEntry.self, from: entry) {
            case .start(let date, let duration): (startedAt, frameDuration) = (date, duration)
            case .format(let format): formats.append(format)
            case .frames(let group): groups.append(group)
            case .event(let event): events.append(event)
            }
        }
        // Set by an earlier attempt that was cut off after this point.
        let wasFinalized = events.contains { if case .finalized = $0.kind { true } else { false } }

        let video = try files.openVideo()
        let sidecar = try files.openSidecar()
        let saved = try inspect(sidecar)
        var size = MP4.start.count + groups.reduce(0) { $0 + $1.storedSize }
        var frames = groups.reduce(0) { $0 + $1.sizes.count }
        while let last = groups.last, size > video.size || frames > saved.frames {
            size -= last.storedSize
            frames -= last.sizes.count
            groups.removeLast()
        }
        guard let startedAt, let lastTime = groups.last?.times.last else { throw Failure.nothingRecorded }
        guard groups.allSatisfy({ formats.indices.contains($0.format) }) else { throw Failure.damaged }
        let duration = lastTime + frameDuration
        let durationMS = Int(duration / 1000)

        var isInterrupted = false
        var interruptions = 0
        for event in events {
            switch event.kind {
            case .interruptionBegan: (isInterrupted, interruptions) = (true, interruptions + 1)
            case .interruptionEnded: isInterrupted = false
            default: break
            }
        }
        if !wasFinalized {
            // The event clock never runs backwards and ends no earlier than the last frame.
            let offset = max(events.last?.offsetMS ?? 0, saved.lastTime.map { Int($0 / 1000) } ?? 0, durationMS)
            func add(_ kind: RecordingEvent.Kind) throws {
                let event = RecordingEvent(seq: events.count + 1, offsetMS: offset, at: startedAt.addingTimeInterval(Double(offset) / 1000), kind: kind)
                try journal.append(JSONEncoder.journal.encode(JournalEntry.event(event)))
                events.append(event)
            }
            if let cause, !isInterrupted {
                try add(.interruptionBegan(cause))
                interruptions += 1
            }
            try add(.finalized(durationMS: durationMS))
        }

        let end = Sidecar.end(frames: frames, durationMS: durationMS, isRecovered: cause != nil)
        let sidecarFile = try rewrite(sidecar, frames: frames, end: end)

        try video.truncate(to: size)
        try video.append(MP4.index(formats: formats, groups: groups, frameDuration: frameDuration))
        try video.synchronize()
        let videoFile = try hash(size: video.size) { try video.read($0, count: SealedFile.pieceSize) }
        return StagedRecording(startedAt: startedAt, durationMS: durationMS, frames: frames,
                               fpsMilli: Int(Int64(frames) * 1_000_000_000 / duration), format: formats[groups[0].format],
                               interruptions: interruptions, isRecovered: cause != nil, video: videoFile, sidecar: sidecarFile, events: events)
    }

    private func inspect(_ sidecar: SealedLog) throws -> (frames: Int, lastTime: Int64?) {
        var frames = 0, last: Int64?
        try sidecar.readAll { entry in
            for line in entry.split(separator: UInt8(ascii: "\n")) where line.starts(with: Sidecar.framePrefix.utf8) {
                frames += 1
                if let time = String(decoding: line, as: UTF8.self).split(separator: "\"t_us\":").last?.prefix(while: \.isNumber) { last = Int64(time) }
            }
        }
        return (frames, last)
    }

    /// Writes the final sidecar next to the old one: only frames that are in the video, and one end.
    private func rewrite(_ sidecar: SealedLog, frames: Int, end: String) throws -> StagedRecording.File {
        let name = "sidecar.new"
        let url = files.folder.appending(path: name)
        try? FileManager.default.removeItem(at: url)
        let result = try files.openSidecar(name)
        var hash = files.crypto.makeHash(), size = 0, kept = 0
        func write(_ data: Data) throws {
            guard !data.isEmpty else { return }
            hash.update(data)
            size += data.count
            try result.append(data)
        }
        try sidecar.readAll { entry in
            var part = Data()
            for line in entry.split(separator: UInt8(ascii: "\n")) {
                if line.starts(with: Sidecar.endPrefix.utf8) { continue }
                if line.starts(with: Sidecar.framePrefix.utf8) {
                    guard kept < frames else { continue }
                    kept += 1
                }
                part += line + [UInt8(ascii: "\n")]
            }
            try write(part)
        }
        guard kept == frames else { throw Failure.damaged }
        try write(Data(end.utf8))
        try result.synchronize()
        guard rename(url.path, files.folder.appending(path: "sidecar").path) == 0 else { throw Failure.damaged }
        return .init(sha256: hash.hex(), size: size)
    }

    private func hash(size: Int, _ read: (Int) throws -> Data) throws -> StagedRecording.File {
        var hash = files.crypto.makeHash()
        for position in stride(from: 0, to: size, by: SealedFile.pieceSize) { hash.update(try read(position)) }
        return .init(sha256: hash.hex(), size: size)
    }
}

extension RecordingFiles {
    /// The finished sidecar, for the upload.
    func sidecarContents() throws -> Data {
        var contents = Data()
        try openSidecar().readAll { contents += $0 }
        return contents
    }
}
