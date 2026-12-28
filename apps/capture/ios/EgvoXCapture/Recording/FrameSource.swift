import AVFoundation
import CaptureCore

/// The continuous clock of the phone, which keeps running while it sleeps (RECORDING_SIDECAR.md, "Clock").
enum PhoneClock {
    static var now: Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) }

    /// Camera and motion times stop while the phone sleeps. This is what has to be added to them now.
    static var hostOffset: Int64 { now - Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) }
}

/// Where frames come from: the camera, or drawn frames in simulator tests. Everything happens on `queue`.
protocol FrameSource: AnyObject, Sendable {
    var queue: DispatchQueue { get }
    /// For the preview. Nil in the simulator.
    var session: AVCaptureSession? { get }

    func start(_ handler: @escaping @Sendable (FrameEvent) -> Void)
    /// Called on `queue` at the start of a recording and after every pause.
    func prepare(isFirst: Bool)
    /// Encoder settings that suit this source. Called on `queue`.
    func compression(for codec: DeviceRegistration.VideoMode.Codec) -> [String: Any]
    func stop()
}

/// Delivered on the queue of the source, one after the other.
enum FrameEvent: @unchecked Sendable {
    /// Time in nanoseconds on the continuous clock.
    case frame(CVPixelBuffer, time: Int64, exposureUS: Int64?)
    case lost(FrameLoss, time: Int64)
    case interrupted(RecordingEvent.Interruption)
}
