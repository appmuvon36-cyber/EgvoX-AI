import AVFoundation
import CaptureCore
import CoreMotion

/// Connects camera, encoder, motion sensors and files. All state lives on the queue of the frame source.
final class RecordingEngine: @unchecked Sendable {
    enum Update: Sendable, Equatable {
        case progress(durationMS: Int, bytes: Int)
        /// Nil while no part of the recording runs. Aspect is width by height of the recorded picture.
        case guidance(Guidance.View?, aspect: Double)
        case paused(RecordingEvent.Interruption)
        case reachedMaximum
        case failed
    }

    /// Ends after `finish`.
    let updates: AsyncStream<Update>

    private let source: any FrameSource
    private let codecs: [DeviceRegistration.VideoMode.Codec]
    private let record: RecordingRecord
    private let files: RecordingFiles
    private let motion: CMMotionManager?
    private let detector: (any Detector)?
    private let report: AsyncStream<Update>.Continuation

    private var writer: RecordingWriter?
    private var encoder: VideoEncoder?
    private var guidance: Guidance?
    private var aspect = 1.0
    private var isRunning = false
    private var lastTime = Int64.min
    private var hostOffset: Int64 = 0

    init(source: any FrameSource, codecs: [DeviceRegistration.VideoMode.Codec], needsMotion: Bool, record: RecordingRecord, files: RecordingFiles,
         detector: (any Detector)? = nil) {
        self.source = source
        self.codecs = codecs
        self.record = record
        self.files = files
        self.detector = record.guidance == nil ? nil : detector
        let motion = CMMotionManager()
        self.motion = needsMotion && motion.isAccelerometerAvailable && motion.isGyroAvailable ? motion : nil
        (updates, report) = AsyncStream.makeStream()
    }

    func begin() async throws {
        try await onQueue { [self] in
            writer = try RecordingWriter(files: files, record: record, hasMotion: motion != nil,
                                         reserveBytes: RecordingWriter.reserveBytes(for: record)) { (Date(), PhoneClock.now) }
            run(isFirst: true)
        }
    }

    func resume() async throws {
        try await onQueue { [self] in
            guard !isRunning, let writer else { return }
            try writer.resume()
            run(isFirst: false)
        }
    }

    /// Stops the current run and saves it. `updates` reports when that is done.
    func interrupt(_ reason: RecordingEvent.Interruption) { source.queue.async { self.pause(reason) } }

    func note(_ kind: RecordingEvent.Kind) { source.queue.async { try? self.writer?.note(kind) } }

    /// Saves everything and closes the files. The recording cannot be resumed afterwards.
    func finish() async throws {
        try await onQueue { [self] in halt() }
        // Frames that the encoder gave back while it stopped are waiting in the queue before this.
        defer { report.finish() }
        try await onQueue { [self] in
            defer { writer = nil }
            try writer?.close()
        }
    }

    func handle(_ event: FrameEvent) {
        switch event {
        case .frame(let image, let time, let exposure): encode(image, time, exposure)
        case .lost(let reason, let time): if isRunning { writer?.lost(reason, at: time) }
        case .interrupted(let reason): pause(reason)
        }
    }

    private func onQueue<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            source.queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func run(isFirst: Bool) {
        source.prepare(isFirst: isFirst)
        hostOffset = PhoneClock.hostOffset
        isRunning = true
        guard let motion else { return }
        let target = OperationQueue()
        target.underlyingQueue = source.queue
        motion.accelerometerUpdateInterval = 0.01
        motion.gyroUpdateInterval = 0.01
        motion.startAccelerometerUpdates(to: target) { [weak self] sample, _ in
            guard let self, let sample else { return }
            writer?.add(.acceleration(time: time(sample), x: sample.acceleration.x, y: sample.acceleration.y, z: sample.acceleration.z), from: .accelerometer)
        }
        motion.startGyroUpdates(to: target) { [weak self] sample, _ in
            guard let self, let sample else { return }
            writer?.add(.rotation(time: time(sample), x: sample.rotationRate.x, y: sample.rotationRate.y, z: sample.rotationRate.z), from: .gyroscope)
        }
    }

    private func time(_ item: CMLogItem) -> Int64 { Int64(item.timestamp * 1e9) + hostOffset }

    private func halt() {
        isRunning = false
        motion?.stopAccelerometerUpdates()
        motion?.stopGyroUpdates()
        encoder?.finish()
        encoder = nil
        guard guidance != nil else { return }
        detector?.stop()
        guidance = nil
        report.yield(.guidance(nil, aspect: aspect))
    }

    /// Begins with the first saved frame, which is the zero of the recording clock or the end of a pause.
    private func startGuidance(at time: Int64) {
        guard isRunning, guidance == nil, let detector, let terms = record.guidance, let zero = writer?.zero else { return }
        let guidance = Guidance(terms, startMS: Int((time - zero) / 1_000_000))
        self.guidance = guidance
        report.yield(.guidance(guidance.view, aspect: aspect))
        detector.start { [weak self] result in
            guard let self else { return }
            source.queue.async { self.advise(result) }
        }
    }

    /// Advice never stops a recording, so an event that cannot be saved is only missing from the log.
    private func advise(_ result: DetectorReport) {
        guard isRunning, let writer, let zero = writer.zero, let before = guidance?.view else { return }
        for event in guidance?.next(result, zero: zero) ?? [] { try? writer.note(event) }
        if let view = guidance?.view, view != before { report.yield(.guidance(view, aspect: aspect)) }
    }

    private func pause(_ reason: RecordingEvent.Interruption) {
        guard isRunning else { return }
        halt()
        source.queue.async { [self] in
            guard let writer else { return }
            do {
                try writer.pause(reason)
                report.yield(.progress(durationMS: writer.durationMS, bytes: writer.bytes))
                report.yield(.paused(reason))
            } catch { report.yield(.failed) }
        }
    }

    private func encode(_ image: CVPixelBuffer, _ time: Int64, _ exposure: Int64?) {
        guard isRunning, let writer, time > lastTime else { return }
        if writer.durationMS + 1000 / record.fps > record.maxDurationMS {
            halt()
            report.yield(.reachedMaximum)
            return
        }
        lastTime = time
        do {
            if encoder == nil {
                encoder = try makeEncoder(image)
                aspect = Double(CVPixelBufferGetWidth(image)) / Double(max(1, CVPixelBufferGetHeight(image)))
            }
            try encoder?.encode(image, time: time, exposureUS: exposure)
        } catch { pause(.cameraUnavailable) }
    }

    private func makeEncoder(_ image: CVPixelBuffer) throws -> VideoEncoder {
        var failure: any Error = VideoEncoder.Failure(status: 0)
        for codec in codecs {
            do {
                return try VideoEncoder(codec: codec, image: image, fps: record.fps, settings: source.compression(for: codec)) { [weak self] result, time in
                    guard let self else { return }
                    source.queue.async { self.write(result, time) }
                }
            } catch { failure = error }
        }
        throw failure
    }

    private func write(_ result: Result<EncodedFrame, any Error>, _ time: Int64) {
        guard let writer else { return }
        switch result {
        case .success(let frame):
            do {
                let before = writer.durationMS / 1000
                try writer.add(frame)
                startGuidance(at: time)
                if writer.durationMS / 1000 != before { report.yield(.progress(durationMS: writer.durationMS, bytes: writer.bytes)) }
            } catch RecordingWriter.Failure.storageFull {
                // The writer keeps the frame and saves it with the pause.
                pause(.storageFull)
            } catch {
                halt()
                report.yield(.failed)
            }
        case .failure(let error):
            if (error as? VideoEncoder.Failure)?.status == 0 { writer.lost(.encoderBackpressure, at: time) } else { pause(.cameraUnavailable) }
        }
    }
}
