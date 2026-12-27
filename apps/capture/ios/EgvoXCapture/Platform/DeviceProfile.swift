import AVFoundation
import CaptureCore
import CoreMotion
import UIKit

/// Describes this phone for registration. Reads capabilities only; it opens no camera and needs no permission.
@MainActor
enum DeviceProfile {
    static func registration(keychain: Keychain) throws -> DeviceRegistration {
        DeviceRegistration(installID: try installID(keychain), model: model, osVersion: UIDevice.current.systemVersion,
                           appVersion: appVersion, capabilities: capabilities)
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func installID(_ keychain: Keychain) throws -> UUID {
        if let stored = try keychain.data(.installID), let id = UUID(uuidString: String(decoding: stored, as: UTF8.self)) { return id }
        let id = UUID()
        try keychain.set(Data(id.uuidString.utf8), for: .installID)
        return id
    }

    private static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static var capabilities: DeviceRegistration.Capabilities {
        #if DEBUG
        if let test = TestSupport.capabilities { return test }
        #endif
        #if targetEnvironment(simulator)
        let accelerators: [DeviceRegistration.Accelerator] = []
        #else
        // Every phone that runs iOS 17 has a Neural Engine and hardware HEVC encoding.
        let accelerators: [DeviceRegistration.Accelerator] = [.gpu, .neuralEngine]
        #endif
        return .init(videoModes: videoModes, imu: CMMotionManager().isDeviceMotionAvailable, accelerators: accelerators)
    }

    /// Distinct modes of the main back camera, largest first.
    private static var videoModes: [DeviceRegistration.VideoMode] {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return [] }
        var modes: Set<DeviceRegistration.VideoMode> = []
        for format in camera.formats {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            for range in format.videoSupportedFrameRateRanges {
                for codec in [DeviceRegistration.VideoMode.Codec.hevc, .h264] {
                    modes.insert(.init(width: Int(size.width), height: Int(size.height), fps: Int(range.maxFrameRate), codec: codec))
                }
            }
        }
        return modes.sorted {
            ($0.width * $0.height, $0.fps, $0.codec.rawValue) > ($1.width * $1.height, $1.fps, $1.codec.rawValue)
        }
    }
}
