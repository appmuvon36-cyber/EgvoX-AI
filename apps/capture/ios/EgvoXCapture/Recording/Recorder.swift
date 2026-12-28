import Accessibility
import AVFoundation
import CaptureCore
import Observation
import UIKit

/// One visit to the recorder: preparation with a live picture, a test, the countdown, the recording and its interruptions.
/// It ends with a finished recording. The countdown writes nothing (FR-C-27).
@MainActor
@Observable
final class Recorder {
    enum Stage: Equatable {
        case preparing
        case countdown(until: Date)
        case recording
        case paused(RecordingEvent.Interruption)
        case finalizing
        case finished(RecordingRecord)
        /// Nothing usable was saved.
        case failed
    }

    enum Test { case none, running, saving, ready(RecordingFiles, StagedRecording), failed }

    /// At most one is shown, the first that applies (CAPTURE_SCREEN_STATES.md §7).
    enum Alert: Equatable { case temperature, storage(secondsLeft: Int?), battery }

    static let countdownSeconds = 10
    static let testSeconds = 5

    let task: CaptureTask
    let bundle: TaskBundle
    private(set) var stage = Stage.preparing
    private(set) var test = Test.none
    private(set) var durationMS = 0
    private(set) var conditions = PhoneState.conditions()
    private(set) var alert: Alert?
    private(set) var isCameraMissing = false
    /// Nil while there is no guidance. An outage is part of the view.
    private(set) var guidance: Guidance.View?
    private(set) var prompt: Prompting.Shown?
    /// Width by height of the recorded picture.
    private(set) var aspect = 1.0
    /// Confirmed by the contributor for the next recording; a cancelled countdown does not undo it.
    var seesHands = false
    /// The task or its instructions ended before the recording could start.
    private(set) var isExpired = false

    /// How long a video can be on this phone before it is too large for the server. Nil when the encoder names no bit rate.
    private(set) var longestMS: Int?

    var profile: CaptureProfile { bundle.profile }
    var maxDurationMS: Int { min(profile.maxDurationMS, longestMS ?? .max) }
    /// Even the shortest video that the task takes would be too large.
    var isTooLarge: Bool { maxDurationMS < profile.minDurationMS }
    /// Nil when this task does not let the phone speak.
    var isVoiceOn: Bool? { prompts?.voice == true ? VoiceSettings.isOn : nil }
    var previewSession: AVCaptureSession? { source?.session }

    private let reservation: Reservation
    private let library: RecordingLibrary
    private let detection: Detection?
    private let prompter: any Prompter = PhonePrompter()
    private let prompts: PromptTerms?
    private var route: AudioRoute?
    /// What the next recording may use. Nil until the models are ready, and always without them.
    private var terms: GuidanceTerms?
    private var modelPreparation: Task<Void, Never>?
    private var source: (any FrameSource)?
    private let current = CurrentEngine()
    private var record: RecordingRecord?
    private var bytes = 0
    private var countdown: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var loggedThermal: PhoneConditions.Thermal?
    private var loggedStorage = false

    init(task: CaptureTask, bundle: TaskBundle, reservation: Reservation, library: RecordingLibrary, detection: Detection?) {
        self.task = task
        self.bundle = bundle
        self.reservation = reservation
        self.library = library
        self.detection = detection
        prompts = PromptTerms(bundle.profile, bundle.catalog)
    }

    /// The live picture is on screen, or about to return.
    var showsCamera: Bool {
        switch stage {
        case .preparing, .countdown, .recording, .paused, .finalizing: true
        case .finished, .failed: false
        }
    }

    /// From the countdown until the file is complete. Uploads wait.
    var isBusy: Bool {
        switch stage {
        case .countdown, .recording, .paused, .finalizing: true
        case .preparing, .finished, .failed: false
        }
    }

    // MARK: Preparation

    /// Opens the camera once access is given, and follows the state of the phone.
    func open() {
        if watcher == nil {
            watcher = Task { [weak self] in
                while !Task.isCancelled {
                    self?.check()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        }
        openCamera()
        prepareModels()
    }

    private func prepareModels() {
        modelPreparation?.cancel()
        terms = nil
        modelPreparation = Task { [weak self, detection, task, bundle] in
            let terms = await detection?.terms(for: task, bundle)
            if !Task.isCancelled { self?.terms = terms }
        }
    }

    private func openCamera() {
        guard source == nil else { return }
        #if DEBUG
        source = TestSupport.source(fps: profile.fps)
        #endif
        if source == nil {
            guard conditions.hasCameraAccess else { return }
            source = try? CameraSource(profile: profile)
        }
        isCameraMissing = source == nil
        source?.start { [current] event in current.handle(event) }
        if let source { estimateLength(source) }
    }

    private func estimateLength(_ source: any FrameSource) {
        guard let codec = profile.codecs.first else { return }
        Task { [weak self, bundle] in
            let bitRate: Int? = await withCheckedContinuation { answer in
                source.queue.async { answer.resume(returning: (source.compression(for: codec)[AVVideoAverageBitRateKey] as? NSNumber)?.intValue) }
            }
            self?.longestMS = bitRate.map { VideoSizeLimit.longestMS(bytes: bundle.maxVideoBytes, bitRate: $0, fps: bundle.profile.fps) }
        }
    }

    /// Leaves the recorder. A recording in progress is saved first.
    func close() {
        watcher?.cancel()
        watcher = nil
        modelPreparation?.cancel()
        cancelCountdown()
        Task {
            if stage == .recording || isPaused { await stop() }
            source?.stop()
            source = nil
            prompter.close()
            discardTest()
        }
    }

    // MARK: Test

    /// Records a few seconds into a folder of its own. It is never listed, sent or kept.
    func runTest() async {
        guard stage == .preparing, let source, !isTesting else { return }
        discardTest()
        test = .running
        let trial = RecordingRecord(task: task, reservation: reservation, profile: profile, specificationVersionID: bundle.specificationVersionID,
                                    maxVideoBytes: bundle.maxVideoBytes, mediaKey: RecordingCrypto.newKey())
        let folder = FileManager.default.temporaryDirectory.appending(path: RecordingLibrary.testPrefix + trial.id.uuidString, directoryHint: .isDirectory)
        let files = RecordingFiles(folder: folder, record: trial, crypto: RecordingCrypto(key: trial.mediaKey))
        testFolder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let engine = RecordingEngine(source: source, codecs: profile.codecs, needsMotion: profile.needsMotionSensor, record: trial, files: files)
            current.set(engine)
            try await engine.begin()
            try await Task.sleep(for: .seconds(Self.testSeconds))
            test = .saving
            try await engine.finish()
            current.set(nil)
            let result = try await Task.detached { try RecordingFinisher(files: files).finish() }.value
            test = .ready(files, result)
        } catch {
            current.set(nil)
            test = .failed
            removeTestFolder()
        }
    }

    var isTesting: Bool {
        switch test {
        case .running, .saving: true
        default: false
        }
    }

    private var testFolder: URL?

    private func discardTest() {
        test = .none
        removeTestFolder()
    }

    private func removeTestFolder() {
        if let testFolder { try? FileManager.default.removeItem(at: testFolder) }
        testFolder = nil
    }

    // MARK: Countdown

    func startCountdown() async {
        guard stage == .preparing, source != nil, !isTesting else { return }
        discardTest()
        guard checkTask() else { return }
        // Nothing is downloaded while the camera records.
        modelPreparation?.cancel()
        var record = RecordingRecord(task: task, reservation: reservation, profile: profile, specificationVersionID: bundle.specificationVersionID,
                                     maxVideoBytes: bundle.maxVideoBytes, mediaKey: RecordingCrypto.newKey(), guidance: terms, prompts: prompts)
        do {
            try record.become(.preflightPassed)
            try await library.save(record)
        } catch {
            stage = .failed
            return
        }
        self.record = record
        UIApplication.shared.isIdleTimerDisabled = true
        let end = Date(timeIntervalSinceNow: Double(Self.countdownSeconds))
        stage = .countdown(until: end)
        countdown = Task { [weak self] in
            let feedback = UIImpactFeedbackGenerator(style: .medium)
            for left in stride(from: Self.countdownSeconds, to: 0, by: -1) {
                if left <= 3 { feedback.impactOccurred() }
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow - Double(left - 1))))
                if Task.isCancelled { return }
            }
            await self?.begin()
        }
    }

    func skipCountdown() async {
        guard case .countdown = stage else { return }
        countdown?.cancel()
        await begin()
    }

    func cancelCountdown() {
        guard case .countdown = stage else { return }
        countdown?.cancel()
        stage = .preparing
        UIApplication.shared.isIdleTimerDisabled = false
        guard let id = record?.id else { return }
        record = nil
        Task { [library] in try? await library.delete(id) }
        if terms == nil, watcher != nil { prepareModels() }
    }

    private func checkTask() -> Bool {
        let now = Date()
        isExpired = task.summary.windowEnd <= now || reservation.expiresAt <= now || bundle.expiresAt <= now
        return !isExpired
    }

    // MARK: Recording

    private func begin() async {
        guard case .countdown = stage, let source, var record else { return }
        guard checkTask() else { return cancelCountdown() }
        stage = .recording
        durationMS = 0
        bytes = 0
        loggedThermal = conditions.thermal
        do {
            let advice = Advice(detector: Detection.detector(), quality: profile.quality, prompts: prompts, prompter: prompter)
            let engine = RecordingEngine(source: source, codecs: profile.codecs, needsMotion: profile.needsMotionSensor, record: record,
                                         files: try await library.files(for: record), advice: advice)
            current.set(engine)
            try record.become(.recording)
            try await library.save(record)
            self.record = record
            follow(engine)
            try await engine.begin()
            AccessibilityNotification.Announcement(announce(.recordStartedA11y)).post()
        } catch { await stop() }
    }

    private func follow(_ engine: RecordingEngine) {
        Task { [weak self] in
            for await update in engine.updates {
                guard let self else { return }
                switch update {
                case .progress(let duration, let size): (durationMS, bytes) = (duration, size)
                case .guidance(let view, let aspect): (guidance, self.aspect) = (view, aspect)
                case .prompt(let shown):
                    // What was just spoken is not read out again.
                    if let shown, shown != prompt, !shown.isSpoken { AccessibilityNotification.Announcement(shown.prompt.text.text(AppLanguage.saved.rawValue)).post() }
                    prompt = shown
                case .paused(let reason):
                    guard stage == .recording else { continue }
                    stage = .paused(reason)
                    await become(.pausedInterrupted)
                case .reachedMaximum: await stop()
                case .reachedSize:
                    record?.endedBySize = true
                    await stop()
                case .failed:
                    if stage == .recording || isPaused {
                        await become(.recordingFailed)
                        await stop()
                    }
                }
            }
        }
    }

    var isPaused: Bool { if case .paused = stage { true } else { false } }

    /// The phone still has the problem that paused the recording.
    var canResume: Bool {
        guard case .paused(let reason) = stage else { return false }
        return switch reason {
        case .thermalCritical: conditions.thermal != .critical
        case .permissionRevoked: conditions.hasCameraAccess || source?.session == nil
        case .processKilled: false
        default: true
        }
    }

    func resume() async {
        guard isPaused, canResume, let engine = current.get() else { return }
        // Set first, so that a new interruption is not taken for the old one.
        stage = .recording
        do {
            try await engine.resume()
            await become(.recording)
        } catch {
            // Usually the storage is still full, so the recording stays paused.
            stage = .paused(.storageFull)
        }
    }

    func stop() async {
        guard stage == .recording || isPaused, let record else { return }
        stage = .finalizing
        AccessibilityNotification.Announcement(announce(.recordStoppedA11y)).post()
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }
        // Frames that could not be saved here are missing at the end; what the journal lists is complete.
        try? await current.get()?.finish()
        current.set(nil)
        UIApplication.shared.isIdleTimerDisabled = false
        let result = try? await library.finish(record)
        self.record = nil
        stage = result.map(Stage.finished) ?? .failed
    }

    /// iOS takes the camera away in the background, so the current run ends here.
    func appLeft(isInCall: Bool) {
        cancelCountdown()
        guard stage == .recording else { return }
        let background = UIApplication.shared.beginBackgroundTask()
        current.get()?.interrupt(isInCall ? .incomingCall : .appBackgrounded)
        Task {
            // Long enough for the last second to reach the disk and the new state to be saved.
            for _ in 0..<50 where stage == .recording { try? await Task.sleep(for: .milliseconds(100)) }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// Back to the checklist, for another recording.
    func prepareAgain() {
        seesHands = false
        stage = .preparing
        durationMS = 0
        prepareModels()
    }

    private func become(_ state: RecordingState) async {
        guard var record, (try? record.become(state)) != nil else { return }
        self.record = record
        try? await library.save(record)
    }

    // MARK: Phone

    private func check() {
        conditions = PhoneState.conditions()
        if prompts?.voice == true { prompter.refresh() }
        if stage == .preparing { openCamera() }
        guard stage == .recording else {
            alert = nil
            return
        }
        if conditions.thermal != loggedThermal {
            loggedThermal = conditions.thermal
            current.get()?.note(.thermalStateChanged(conditions.thermal))
        }
        if prompts?.voice == true, let now = prompter.route, now != route {
            if route != nil { current.get()?.note(.audioRouteChanged(now)) }
            route = now
        }
        if conditions.thermal == .critical {
            current.get()?.interrupt(.thermalCritical)
            return
        }
        let before = alert
        alert = currentAlert()
        if case .storage = alert, !loggedStorage {
            loggedStorage = true
            current.get()?.note(.storageLow(freeBytes: Int(conditions.freeStorageBytes)))
        }
        current.get()?.warn(alert?.trigger)
        if let alert, alert.kind != before?.kind { AccessibilityNotification.Announcement(announce(alert.title)).post() }
    }

    /// Limits come from the profile. Without one, the signals of iOS and the size of this recording decide.
    private func currentAlert() -> Alert? {
        let preflight = Preflight(profile: profile, conditions: conditions)
        if profile.maxThermalState == nil ? conditions.thermal == .serious : preflight.states[.temperature] == .blocked { return .temperature }
        let secondsLeft = bytes > 0 && durationMS >= 5000 ? Int(conditions.freeStorageBytes) / max(1, bytes / (durationMS / 1000)) : nil
        if preflight.states[.storage] == .blocked || secondsLeft.map({ $0 < (maxDurationMS - durationMS) / 1000 }) == true { return .storage(secondsLeft: secondsLeft) }
        if profile.minBatteryPercent == nil ? ProcessInfo.processInfo.isLowPowerModeEnabled : preflight.states[.battery] == .blocked { return .battery }
        return nil
    }

    private func announce(_ key: CaptureStringKey) -> String { AppLanguage.saved.text(key) }
}

extension Recorder.Alert {
    var title: CaptureStringKey {
        switch self {
        case .temperature: .recordAlertTemperature
        case .storage: .recordAlertStorage
        case .battery: .recordAlertBattery
        }
    }

    /// Battery has no prompt.
    fileprivate var trigger: Prompt.Trigger? {
        switch self {
        case .temperature: .thermalWarning
        case .storage: .storageLow
        case .battery: nil
        }
    }

    fileprivate var kind: Int {
        switch self {
        case .temperature: 0
        case .storage: 1
        case .battery: 2
        }
    }
}

/// The engine that gets the frames, or none while only the preview runs.
private final class CurrentEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: RecordingEngine?

    func set(_ engine: RecordingEngine?) { lock.withLock { self.engine = engine } }
    func get() -> RecordingEngine? { lock.withLock { engine } }
    func handle(_ event: FrameEvent) { get()?.handle(event) }
}
