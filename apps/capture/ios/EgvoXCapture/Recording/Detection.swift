import CaptureCore
import Foundation

/// Looks at the picture while a recording runs and reports what it sees. The app has no evaluated runtime yet (OD-C1), so a
/// release build has no detector; UI tests use a scripted one.
protocol Detector: AnyObject, Sendable {
    /// Called on the queue of the frame source when a recording, or the part after a pause, has its first frame. Reports may
    /// come from any queue.
    func start(_ report: @escaping @Sendable (DetectorReport) -> Void)
    func stop()
}

/// Gets the models of a task ready before its recording, and drops revoked ones. A recording never waits for it: without a
/// usable model it is made without guidance.
@MainActor
final class Detection {
    private let delivery: ModelDelivery
    private let library: RecordingLibrary

    init(delivery: ModelDelivery, library: RecordingLibrary) {
        self.delivery = delivery
        self.library = library
    }

    /// Asks for the list of revoked models: at the start, on return to the app and before a recording is prepared.
    func sync() async {
        // Without the list of recordings it is unknown which models are in use.
        guard let recordings = try? await library.recordings() else { return }
        await delivery.sync(unfinished: recordings)
    }

    func terms(for task: CaptureTask, _ bundle: TaskBundle) async -> GuidanceTerms? {
        await sync()
        guard let rules = bundle.profile.detection, let models = bundle.models else { return nil }
        let isMobileAllowed = bundle.profile.uploadNetwork != .wifiOnly && UserDefaults.standard.bool(forKey: AppModel.mobileDataKey)
        let ready = await delivery.prepare(models, rules, overMobile: isMobileAllowed)
        guard !Task.isCancelled else { return nil }
        return GuidanceTerms(rules, models: ready, labels: Dictionary(task.requiredObjects.map { ($0.key, $0.label) }) { first, _ in first })
    }

    /// What this phone can run. No runtime is part of the app yet, so nothing is downloaded or run.
    nonisolated static var device: ModelDevice {
        let version = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #if DEBUG
        if let device = TestSupport.modelDevice(version) { return device }
        #endif
        return .iOS(version)
    }

    nonisolated static func detector() -> (any Detector)? {
        #if DEBUG
        return TestSupport.detector()
        #else
        return nil
        #endif
    }
}
