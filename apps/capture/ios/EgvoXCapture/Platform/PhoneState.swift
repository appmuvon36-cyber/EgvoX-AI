import AVFoundation
import CaptureCore
import Network
import UIKit

/// Reads what the preparation checklist needs. Camera and microphone are only asked for here, never opened.
@MainActor
enum PhoneState {
    enum Access { case undecided, denied, allowed }

    static func access(_ media: AVMediaType) -> Access {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: .allowed
        case .notDetermined: .undecided
        default: .denied
        }
    }

    static func conditions() -> PhoneConditions {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return PhoneConditions(hasCameraAccess: access(.video) == .allowed, hasMicrophoneAccess: access(.audio) == .allowed,
                               freeStorageBytes: free ?? 0, batteryPercent: level < 0 ? nil : Int((level * 100).rounded()), thermal: thermal)
    }

    private static var thermal: PhoneConditions.Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        default: .critical
        }
    }

    /// Wi-Fi and cable cost nothing extra; anything else counts as mobile data.
    static func uploadNetworks() -> AsyncStream<UploadQueue.Network> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                guard path.status == .satisfied else {
                    continuation.yield(.none)
                    return
                }
                continuation.yield(path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) ? .wifi : .mobile)
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "upload-network"))
        }
    }

    /// The label of the current connection.
    static func networks() -> AsyncStream<CaptureStringKey> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                guard path.status == .satisfied else {
                    continuation.yield(.networkNone)
                    return
                }
                continuation.yield(path.usesInterfaceType(.wifi) ? .networkWifi : path.usesInterfaceType(.cellular) ? .networkMobile : .networkOther)
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "network-path"))
        }
    }
}
