import AVFoundation
import CallKit
import CaptureCore

/// The main back camera, set up as the profile asks.
final class CameraSource: NSObject, FrameSource, @unchecked Sendable {
    enum Failure: Error { case unavailable }

    let queue = DispatchQueue(label: "capture.recording", qos: .userInitiated)
    let session: AVCaptureSession?

    private let camera: AVCaptureDevice
    private let output = AVCaptureVideoDataOutput()
    private let rotation: AVCaptureDevice.RotationCoordinator
    private let orientation: CaptureProfile.Orientation
    private let calls = CXCallObserver()
    private var handler: (@Sendable (FrameEvent) -> Void)?
    private var observers: [any NSObjectProtocol] = []
    private var hostOffset = PhoneClock.hostOffset

    @MainActor
    init(profile: CaptureProfile) throws {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let format = Self.format(of: camera, for: profile) else { throw Failure.unavailable }
        let session = AVCaptureSession()
        self.session = session
        self.camera = camera
        orientation = profile.orientation
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        super.init()

        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.unavailable }
        session.addInput(input)
        session.addOutput(output)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.setSampleBufferDelegate(self, queue: queue)

        try camera.lockForConfiguration()
        camera.activeFormat = format
        let duration = CMTime(value: 1, timescale: CMTimeScale(profile.fps))
        camera.activeVideoMinFrameDuration = duration
        camera.activeVideoMaxFrameDuration = duration
        camera.unlockForConfiguration()
        rotate(to: profile.orientation == .landscape ? 0 : 90)
    }

    /// The smallest format that meets the profile, so that files are no larger than asked for.
    private static func format(of camera: AVCaptureDevice, for profile: CaptureProfile) -> AVCaptureDevice.Format? {
        let needed = [profile.minWidth, profile.minHeight].sorted()
        func pixels(_ format: AVCaptureDevice.Format) -> Int {
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return Int(size.width) * Int(size.height)
        }
        return camera.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let sides = [Int(size.width), Int(size.height)].sorted()
            return CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                && sides[0] >= needed[0] && sides[1] >= needed[1]
                && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(profile.fps) && $0.maxFrameRate >= Double(profile.fps) }
        }
        .min { pixels($0) < pixels($1) }
    }

    func start(_ handler: @escaping @Sendable (FrameEvent) -> Void) {
        queue.async { [self] in
            self.handler = handler
            observe()
            session?.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            handler = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            session?.stopRunning()
        }
    }

    func prepare(isFirst: Bool) {
        hostOffset = PhoneClock.hostOffset
        if session?.isRunning == false { session?.startRunning() }
        guard isFirst else { return }
        // The phone may sit upside down in the headstrap. The profile decides between landscape and portrait.
        let angle = rotation.videoRotationAngleForHorizonLevelCapture
        let allowed: [CGFloat] = orientation == .landscape ? [0, 180] : [90, 270]
        if allowed.contains(angle) { rotate(to: angle) }
    }

    func compression(for codec: DeviceRegistration.VideoMode.Codec) -> [String: Any] {
        let settings = output.recommendedVideoSettings(forVideoCodecType: codec == .hevc ? .hevc : .h264, assetWriterOutputFileType: .mp4)
        return settings?[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
    }

    private func rotate(to angle: CGFloat) {
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    private func observe() {
        func on(_ name: Notification.Name, _ reason: @escaping @Sendable (CameraSource, Int?) -> RecordingEvent.Interruption) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] notification in
                let code = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                guard let self else { return }
                queue.async { self.handler?(.interrupted(reason(self, code))) }
            })
        }
        on(AVCaptureSession.wasInterruptedNotification) { source, code in
            if source.isInCall { return .incomingCall }
            return switch code.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:)) {
            case .videoDeviceNotAvailableInBackground: .appBackgrounded
            case .videoDeviceNotAvailableDueToSystemPressure: .thermalCritical
            default: .cameraUnavailable
            }
        }
        on(AVCaptureSession.runtimeErrorNotification) { _, _ in .cameraUnavailable }
    }

    private var isInCall: Bool { calls.calls.contains { !$0.hasEnded } }

    private func time(_ buffer: CMSampleBuffer) -> Int64 {
        var time = CMSampleBufferGetPresentationTimeStamp(buffer)
        if let clock = session?.synchronizationClock { time = clock.convertTime(time, to: CMClockGetHostTimeClock()) }
        return CMTimeConvertScale(time, timescale: 1_000_000_000, method: .roundTowardZero).value + hostOffset
    }
}

extension CameraSource: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(buffer) else { return }
        let details = CMGetAttachment(buffer, key: kCGImagePropertyExifDictionary, attachmentModeOut: nil) as? [String: Any]
        let exposure = (details?[kCGImagePropertyExifExposureTime as String] as? Double).map { Int64($0 * 1_000_000) }
        handler?(.frame(image, time: time(buffer), exposureUS: exposure.flatMap { $0 > 0 ? $0 : nil }))
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let reason = CMGetAttachment(buffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String
        let losses: [String: FrameLoss] = [
            kCMSampleBufferDroppedFrameReason_FrameWasLate as String: .late,
            kCMSampleBufferDroppedFrameReason_OutOfBuffers as String: .outOfBuffers,
            kCMSampleBufferDroppedFrameReason_Discontinuity as String: .discontinuity,
        ]
        let loss = reason.flatMap { losses[$0] } ?? .unknown
        handler?(.lost(loss, time: time(buffer)))
    }
}
