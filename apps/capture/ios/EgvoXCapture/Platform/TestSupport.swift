#if DEBUG
import AVFoundation
import CaptureCore
import Foundation

/// Values that UI tests pass through the launch environment, because a simulator has no camera and the production signing key
/// is private. This file is not part of a release build; CI checks that.
enum TestSupport {
    private static func value(_ name: String) -> Data? { ProcessInfo.processInfo.environment["EGVOX_TEST_\(name)"].map { Data($0.utf8) } }

    static var signingKeys: [String: Data] { value("SIGNING_KEYS").flatMap { try? SigningKeys.parse($0) } ?? [:] }

    static var capabilities: DeviceRegistration.Capabilities? {
        guard value("CAMERA") != nil else { return nil }
        return .init(videoModes: [.init(width: 1920, height: 1080, fps: 30, codec: .hevc), .init(width: 1920, height: 1080, fps: 30, codec: .h264)], imu: true, accelerators: [])
    }

    /// Drawn frames in place of the camera.
    static func source(fps: Int) -> (any FrameSource)? { value("CAMERA") == nil ? nil : DrawnFrames(fps: fps) }

    /// Names a runtime that the app does not have, so that the signed models of a test are delivered.
    static func modelDevice(_ version: Int) -> ModelDevice? {
        value("DETECTOR") == nil ? nil : .iOS(version, runtimes: ["scripted": "1.0"], decoders: [BoxesScoresV1.name], accelerators: [.cpu])
    }

    static func detector() -> (any Detector)? { value("DETECTOR") == nil ? nil : ScriptedDetector() }
}

/// Reports a towel and one hand for eight seconds, then neither for eight seconds, and so on.
final class ScriptedDetector: Detector, @unchecked Sendable {
    private let queue = DispatchQueue(label: "capture.detector.scripted")
    private var timer: (any DispatchSourceTimer)?

    func start(_ report: @escaping @Sendable (DetectorReport) -> Void) {
        let started = PhoneClock.now
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.2)
        timer.setEventHandler {
            let now = PhoneClock.now
            let isThere = (now - started) / 8_000_000_000 % 2 == 0
            let box = DetectionBox(left: 0.3, top: 0.3, right: 0.6, bottom: 0.7)
            report(.objects(isThere ? [DetectedObject(key: "towel", score: 0.9, box: box)] : [], frame: now))
            report(.hands(isThere ? [DetectedHand(score: 0.9, box: box)] : [], frame: now))
        }
        report(.loaded(.objects))
        report(.loaded(.hands))
        timer.resume()
        queue.async { self.timer = timer }
    }

    func stop() { queue.async { self.timer?.cancel(); self.timer = nil } }
}

final class DrawnFrames: FrameSource, @unchecked Sendable {
    let queue = DispatchQueue(label: "capture.recording.drawn")
    let session: AVCaptureSession? = nil
    private let fps: Int
    private var timer: (any DispatchSourceTimer)?
    private var count = 0

    init(fps: Int) { self.fps = fps }

    func start(_ handler: @escaping @Sendable (FrameEvent) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1 / Double(fps))
        timer.setEventHandler { [unowned self] in
            count += 1
            if let image = draw() { handler(.frame(image, time: PhoneClock.now, exposureUS: 8000)) }
        }
        timer.resume()
        queue.async { self.timer = timer }
    }

    func stop() { queue.async { self.timer?.cancel(); self.timer = nil } }
    func prepare(isFirst: Bool) {}
    func compression(for codec: DeviceRegistration.VideoMode.Codec) -> [String: Any] { [AVVideoAverageBitRateKey: 1_000_000] }

    /// A bar that moves over a grey picture.
    private func draw() -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &created)
        guard let image = created else { return nil }
        CVPixelBufferLockBaseAddress(image, [])
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        for (plane, value) in [(0, Int32(90)), (1, Int32(128))] {
            memset(CVPixelBufferGetBaseAddressOfPlane(image, plane), value,
                   CVPixelBufferGetBytesPerRowOfPlane(image, plane) * CVPixelBufferGetHeightOfPlane(image, plane))
        }
        if let luma = CVPixelBufferGetBaseAddressOfPlane(image, 0) {
            for row in 0..<360 { memset(luma + row * CVPixelBufferGetBytesPerRowOfPlane(image, 0) + count * 4 % 600, 200, 40) }
        }
        return image
    }
}
#endif
