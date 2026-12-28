import BackgroundTasks
import CaptureCore
import SwiftUI

/// Every screen is upright, except those that show the camera for a landscape profile (CAPTURE_SCREEN_STATES.md U8).
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var orientations = UIInterfaceOrientationMask.portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.orientations }

    /// Named in Info.plist too.
    private static let uploadTask = "ai.egvox.capture.uploads"
    private static var transferEvents: (() -> Void)?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.uploadTask, using: .main) { task in
            Self.run(task)
        }
        return true
    }

    /// iOS has sent a part. The queue is opened in case the app had been closed since.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        Self.transferEvents = completionHandler
        Task { await AppModel.shared.start() }
    }

    static func finishTransferEvents() {
        transferEvents?()
        transferEvents = nil
    }

    /// Asks iOS to open the app later, when there is a network, for recordings that could not leave yet.
    static func scheduleUploads() {
        let request = BGProcessingTaskRequest(identifier: uploadTask)
        request.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func run(_ task: BGTask) {
        let model = AppModel.shared
        Task { await model.start() }
        let work = Task {
            await model.finishUploads()
            if model.recordings.contains(where: \.state.isUnderway) { scheduleUploads() }
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in work.cancel() }
    }

    static func turn(to orientation: CaptureProfile.Orientation) {
        orientations = orientation == .landscape ? .landscape : .portrait
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
        }
    }
}
