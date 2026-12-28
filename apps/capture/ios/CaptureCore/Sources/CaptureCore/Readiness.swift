import Foundation

/// Whether the camera and sensors of this phone can do what the profile asks (FR-C-14). One failure blocks only this task.
public struct Compatibility: Equatable, Sendable {
    public enum Item: CaseIterable, Sendable { case camera, frameRate, codec, motionSensor }

    public struct Result: Equatable, Sendable {
        public let item: Item
        public let passes: Bool
    }

    /// The items that apply to the profile, in display order.
    public let results: [Result]
    public var passes: Bool { results.allSatisfy(\.passes) }

    public init(profile: CaptureProfile, capabilities: DeviceRegistration.Capabilities) {
        // Cameras report landscape sizes; a portrait profile asks for the same pixels, rotated.
        let needed = [profile.minWidth, profile.minHeight].sorted()
        let sized = capabilities.videoModes.filter { [$0.width, $0.height].min()! >= needed[0] && [$0.width, $0.height].max()! >= needed[1] }
        let fast = sized.filter { $0.fps >= profile.fps }
        var results = [
            Result(item: .camera, passes: !sized.isEmpty), Result(item: .frameRate, passes: !fast.isEmpty),
            Result(item: .codec, passes: fast.contains { profile.codecs.contains($0.codec) }),
        ]
        if profile.needsMotionSensor { results.append(Result(item: .motionSensor, passes: capabilities.imu)) }
        self.results = results
    }
}

/// How the largest video that the server accepts bounds the length of a recording.
public enum VideoSizeLimit {
    /// For servers that do not send a limit (contract of `max_video_bytes`).
    public static let standard = 1_900_000_000

    /// An estimate from the bit rate of the encoder, in whole seconds, rounded down.
    public static func longestMS(bytes: Int, bitRate: Int, fps: Int) -> Int {
        // About one group of frames is written each second.
        let perSecond = bitRate / 8 + fps * MP4.frameIndex + MP4.groupIndex + MP4.boxHeader
        return max(0, bytes - MP4.indexLimit(frames: 0, groups: 0, formats: [])) / max(1, perSecond) * 1000
    }
}

/// The state of the phone just before recording.
public struct PhoneConditions: Equatable, Sendable {
    public enum Thermal: Int, CaseIterable, Sendable { case nominal, fair, serious, critical }

    public var hasCameraAccess: Bool
    public var hasMicrophoneAccess: Bool
    public var freeStorageBytes: Int64
    /// Nil when the system does not report it.
    public var batteryPercent: Int?
    public var thermal: Thermal

    public init(hasCameraAccess: Bool, hasMicrophoneAccess: Bool, freeStorageBytes: Int64, batteryPercent: Int?, thermal: Thermal) {
        self.hasCameraAccess = hasCameraAccess
        self.hasMicrophoneAccess = hasMicrophoneAccess
        self.freeStorageBytes = freeStorageBytes
        self.batteryPercent = batteryPercent
        self.thermal = thermal
    }
}

/// The checklist before recording (FR-C-15). A limit the profile leaves out is information and never blocks.
public struct Preflight: Equatable, Sendable {
    public enum Item: Sendable { case cameraAccess, microphoneAccess, storage, battery, temperature }
    public enum State: Equatable, Sendable { case ready, blocked, information }

    public let states: [Item: State]
    /// Storage that has to be freed before recording can start.
    public let missingStorageBytes: Int64
    public var canStart: Bool { !states.values.contains(.blocked) }

    public init(profile: CaptureProfile, conditions: PhoneConditions) {
        func state(_ passes: Bool?) -> State { passes.map { $0 ? .ready : .blocked } ?? .information }
        let limit = profile.maxThermalState.map { limit -> PhoneConditions.Thermal in
            switch limit {
            case .nominal: .nominal
            case .fair: .fair
            case .serious: .serious
            }
        }
        missingStorageBytes = max(0, Int64(profile.minFreeStorageBytes ?? 0) - conditions.freeStorageBytes)
        var states: [Item: State] = [
            .cameraAccess: state(conditions.hasCameraAccess),
            .storage: state(profile.minFreeStorageBytes == nil ? nil : missingStorageBytes == 0),
            .battery: state(profile.minBatteryPercent.flatMap { limit in conditions.batteryPercent.map { $0 >= limit } }),
            .temperature: state(limit.map { conditions.thermal.rawValue <= $0.rawValue }),
        ]
        if profile.recordsAudio { states[.microphoneAccess] = state(conditions.hasMicrophoneAccess) }
        self.states = states
    }
}
