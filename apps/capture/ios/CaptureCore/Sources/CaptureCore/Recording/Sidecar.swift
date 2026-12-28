import Foundation

/// Lines of the recording sidecar (packages/json-schemas/capture/RECORDING_SIDECAR.md). Integers only, one object per line.
enum Sidecar {
    static func header(recording: UUID, profile: UUID, startedAt: Date, hasMotion: Bool) -> String {
        """
        {"type":"header","schema_version":"1.0","artifact_type":"recording_sidecar","client_recording_id":"\(recording.wire)",\
        "profile_version_id":"\(profile.wire)","source":"device_advisory","started_at":"\(UTCTimestamp.string(from: startedAt))",\
        "clock_aligned":true,"imu":\(hasMotion)}

        """
    }

    static let framePrefix = "{\"type\":\"frame\""

    static func frame(_ index: Int, time: Int64, presentation: Int64, exposure: Int64?) -> String {
        "\(framePrefix),\"n\":\(index),\"t_us\":\(time),\"pts_us\":\(presentation),\"exposure_us\":\(exposure.map(String.init) ?? "null")}\n"
    }

    static func drop(time: Int64, reason: FrameLoss) -> String {
        "{\"type\":\"drop\",\"t_us\":\(time),\"count\":1,\"reason\":\"\(reason.rawValue)\"}\n"
    }

    static func motion(_ sensor: MotionSensor, _ samples: [MotionSample], zero: Int64) -> String {
        let rows = samples.map { "[\(($0.time - zero) / 1000),\($0.x),\($0.y),\($0.z)]" }.joined(separator: ",")
        return "{\"type\":\"imu\",\"sensor\":\"\(sensor.rawValue)\",\"samples\":[\(rows)]}\n"
    }

    static let endPrefix = "{\"type\":\"end\""

    static func end(frames: Int, durationMS: Int, isRecovered: Bool) -> String {
        "\(endPrefix),\"frames\":\(frames),\"duration_ms\":\(durationMS),\"closed\":\"\(isRecovered ? "recovered" : "normal")\"}\n"
    }
}

/// Why the camera or the encoder lost a frame.
public enum FrameLoss: String, Sendable {
    case late, discontinuity, unknown
    case outOfBuffers = "out_of_buffers"
    case encoderBackpressure = "encoder_backpressure"
}

public enum MotionSensor: String, CaseIterable, Sendable { case accelerometer, gyroscope }

/// Values in the units of the sidecar: micrometres per second squared or microradians per second, axes as on Android.
public struct MotionSample: Equatable, Sendable {
    /// Nanoseconds on the continuous clock.
    public let time: Int64
    public let x: Int64
    public let y: Int64
    public let z: Int64

    /// iOS reports acceleration in g and with the opposite sign.
    public static func acceleration(time: Int64, x: Double, y: Double, z: Double) -> MotionSample {
        MotionSample(time: time, x, y, z, factor: -9_806_650)
    }

    /// Radians per second.
    public static func rotation(time: Int64, x: Double, y: Double, z: Double) -> MotionSample {
        MotionSample(time: time, x, y, z, factor: 1_000_000)
    }

    private init(time: Int64, _ x: Double, _ y: Double, _ z: Double, factor: Double) {
        self.time = time
        self.x = Int64((x * factor).rounded())
        self.y = Int64((y * factor).rounded())
        self.z = Int64((z * factor).rounded())
    }
}
