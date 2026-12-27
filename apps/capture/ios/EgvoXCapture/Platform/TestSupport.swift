#if DEBUG
import CaptureCore
import Foundation

/// Values that UI tests pass through the launch environment, because a simulator has no camera and the production signing key
/// is private. This file is not part of a release build; CI checks that.
enum TestSupport {
    private static func value(_ name: String) -> Data? { ProcessInfo.processInfo.environment["EGVOX_TEST_\(name)"].map { Data($0.utf8) } }

    static var signingKeys: [String: Data] { value("SIGNING_KEYS").flatMap { try? SigningKeys.parse($0) } ?? [:] }

    static var capabilities: DeviceRegistration.Capabilities? {
        guard value("CAMERA") != nil else { return nil }
        return .init(videoModes: [.init(width: 1920, height: 1080, fps: 30, codec: .hevc)], imu: true, accelerators: [])
    }
}
#endif
