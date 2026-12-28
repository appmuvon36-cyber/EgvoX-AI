import AVFoundation
import CaptureCore
import CoreMotion

/// The advice of the phone during one recording. All of it is optional and none of it decides anything about the recording.
struct Advice {
    var detector: (any Detector)?
    var quality: QualityRules?
    var prompts: PromptTerms?
    var prompter: (any Prompter)?
}

/// Connects camera, encoder, motion sensors and files. All state lives on the queue of the frame source.
final class RecordingEngine: @unchecked Sendable {
    enum Update: Sendable, Equatable {
        case progress(durationMS: Int, bytes: Int)
        /// Nil while no part of the recording runs. Aspect is width by height of the recorded picture.
        case guidance(Guidance.View?, aspect: Double)
        /// Nil when nothing has to be put right.
        case prompt(Prompting.Shown?)
        case paused(RecordingEvent.Interruption)
        case reachedMaximum
        /// The largest video that the server accepts.
        case reachedSize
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
    private let advice: Advice
    private let lightMeter = LightMeter()
    private let report: AsyncStream<Update>.Continuation

    private var writer: RecordingWriter?
    private var encoder: VideoEncoder?
    private var guidance: Guidance?
    private var quality: QualityWatch?
    private var prompting: Prompting?
    private var shownPrompt: Prompting.Shown?
    /// The warning that the recorder shows now.
    private var warning: Prompt.Trigger?
    /// What is still open while the recording does not run.
    private var needsWhenStopped: [Need] = []
    /// Tells the end of the last sentence from that of one that was cut off.
    private var sentence = 0
    private var aspect = 1.0
    private var isRunning = false
    private var lastTime = Int64.min
    private var hostOffset: Int64 = 0

    init(source: any FrameSource, codecs: [DeviceRegistration.VideoMode.Codec], needsMotion: Bool, record: RecordingRecord, files: RecordingFiles,
         advice: Advice = Advice()) {
        self.source = source
        self.codecs = codecs
        self.record = record
        self.files = files
        self.advice = advice
        detector = record.guidance == nil ? nil : advice.detector
        prompting = advice.prompts.map(Prompting.init)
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
            needsWhenStopped = []
            run(isFirst: false)
            advise()
        }
    }

    /// Stops the current run and saves it. `updates` reports when that is done.
    func interrupt(_ reason: RecordingEvent.Interruption) { source.queue.async { self.pause(reason) } }

    func note(_ kind: RecordingEvent.Kind) { source.queue.async { try? self.writer?.note(kind) } }

    /// The warning that the recorder shows, which may also be spoken. Called regularly, so that a prompt can be repeated.
    func warn(_ trigger: Prompt.Trigger?) {
        source.queue.async {
            self.warning = trigger
            self.advise()
        }
    }

    /// Saves everything and closes the files. The recording cannot be resumed afterwards.
    func finish() async throws {
        try await onQueue { [self] in halt() }
        // Frames that the encoder gave back while it stopped are waiting in the queue before this.
        defer { report.finish() }
        try await onQueue { [self] in
            // A prompt that is waiting gets its event before the recording ends.
            needsWhenStopped = []
            advise()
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
            let rotation = MotionSample.rotation(time: time(sample), x: sample.rotationRate.x, y: sample.rotationRate.y, z: sample.rotationRate.z)
            writer?.add(rotation, from: .gyroscope)
            quality?.add(rotation)
        }
    }

    private func time(_ item: CMLogItem) -> Int64 { Int64(item.timestamp * 1e9) + hostOffset }

    private func halt() {
        isRunning = false
        motion?.stopAccelerometerUpdates()
        motion?.stopGyroUpdates()
        encoder?.finish()
        encoder = nil
        quality = nil
        guard guidance != nil else { return }
        detector?.stop()
        guidance = nil
        report.yield(.guidance(nil, aspect: aspect))
    }

    /// Begins with the first saved frame, which is the zero of the recording clock or the end of a pause.
    private func startAdvice(at time: Int64) {
        guard isRunning, let zero = writer?.zero else { return }
        let start = Int((time - zero) / 1_000_000)
        if quality == nil, let rules = advice.quality { quality = QualityWatch(rules, startMS: start) }
        guard guidance == nil, let detector, let terms = record.guidance else { return }
        let guidance = Guidance(terms, startMS: start)
        self.guidance = guidance
        report.yield(.guidance(guidance.view, aspect: aspect))
        detector.start { [weak self] result in
            guard let self else { return }
            source.queue.async { self.follow(result) }
        }
    }

    /// Advice never stops a recording, so an event that cannot be saved is only missing from the log.
    private func follow(_ result: DetectorReport) {
        guard isRunning, let writer, let zero = writer.zero, let before = guidance?.view else { return }
        for event in guidance?.next(result, zero: zero) ?? [] { try? writer.note(event) }
        if let view = guidance?.view, view != before { report.yield(.guidance(view, aspect: aspect)) }
        advise()
    }

    private func checkQuality(_ image: CVPixelBuffer, _ time: Int64) {
        guard let writer, let zero = writer.zero, quality?.takes(time) == true else { return }
        let luma = advice.quality?.needsPicture == true ? lightMeter.measure(image) : nil
        for event in quality?.check(time, luma: luma, zero: zero) ?? [] { try? writer.note(event) }
        advise()
    }

    /// Lets the prompts follow what is known now.
    private func advise(speechFinished: Bool = false) {
        guard prompting != nil, let writer, let zero = writer.zero else { return }
        let now = Int((PhoneClock.now - zero) / 1_000_000)
        let needs = isRunning ? (guidance?.needs ?? []) + (quality?.needs(at: now) ?? []) + (warning.map { [Need($0)] } ?? []) : needsWhenStopped
        let prompter = advice.prompter
        let events = prompting?.update(needs, at: now, speechFinished: speechFinished) { prompt in
            guard let prompter else { return .silent }
            self.sentence += 1
            let sentence = self.sentence
            return prompter.speak(prompt.text) { [weak self] in
                guard let self else { return }
                source.queue.async { if self.sentence == sentence { self.advise(speechFinished: true) } }
            }
        } show: { if $0.hasHaptic { prompter?.vibrate() } }
        for event in events ?? [] { try? writer.note(event) }
        let shown = isRunning ? prompting?.shown : nil
        guard shown != shownPrompt else { return }
        shownPrompt = shown
        report.yield(.prompt(shown))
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
                // Leaving the app or taking a call is no surprise.
                needsWhenStopped = [.appBackgrounded, .incomingCall].contains(reason) ? [] : [Need(.recordingStopped)]
                advise()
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
            checkQuality(image, time)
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
                startAdvice(at: time)
                if writer.durationMS / 1000 != before { report.yield(.progress(durationMS: writer.durationMS, bytes: writer.bytes)) }
            } catch RecordingWriter.Failure.sizeReached {
                // Frames that were still in the encoder also end here.
                guard isRunning else { return }
                halt()
                report.yield(.reachedSize)
            } catch RecordingWriter.Failure.storageFull {
                // The writer keeps the frame and saves it with the pause.
                pause(.storageFull)
            } catch {
                halt()
                needsWhenStopped = [Need(.recordingStopped)]
                advise()
                report.yield(.failed)
            }
        case .failure(let error):
            if (error as? VideoEncoder.Failure)?.status == 0 { writer.lost(.encoderBackpressure, at: time) } else { pause(.cameraUnavailable) }
        }
    }
}
