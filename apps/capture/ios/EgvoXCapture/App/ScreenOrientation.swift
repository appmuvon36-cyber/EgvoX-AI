import CaptureCore
import SwiftUI

/// Every screen is upright, except those that show the camera for a landscape profile (CAPTURE_SCREEN_STATES.md U8).
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    private static var orientations = UIInterfaceOrientationMask.portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.orientations }

    static func turn(to orientation: CaptureProfile.Orientation) {
        orientations = orientation == .landscape ? .landscape : .portrait
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
        }
    }
}
