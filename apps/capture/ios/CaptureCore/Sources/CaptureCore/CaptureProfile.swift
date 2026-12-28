import Foundation

/// Reads an object of a signed document. Unknown and missing fields are refused, like in the JSON Schemas.
struct DocumentReader {
    struct Invalid: Error, Equatable { let field: String }
    static let schemaVersion = "1.0"

    private let fields: [String: JSONValue]

    init(_ value: JSONValue, fields names: Set<String>, optional: Set<String> = []) throws {
        guard case .object(let fields) = value, names.isSubset(of: fields.keys), Set(fields.keys).isSubset(of: names.union(optional)) else {
            throw Invalid(field: "object")
        }
        self.fields = fields
    }

    func has(_ key: String) -> Bool { fields[key] != nil }
    func isNull(_ key: String) -> Bool { fields[key] == .null }
    func value(_ key: String) -> JSONValue { fields[key] ?? .null }

    func string(_ key: String) throws -> String {
        guard case .string(let text)? = fields[key] else { throw Invalid(field: key) }
        return text
    }

    func bool(_ key: String) throws -> Bool {
        guard case .bool(let flag)? = fields[key] else { throw Invalid(field: key) }
        return flag
    }

    func positive(_ key: String, max: Int64 = .max) throws -> Int {
        guard case .integer(let number)? = fields[key], (1...max).contains(number) else { throw Invalid(field: key) }
        return Int(number)
    }

    func nonNegative(_ key: String, max: Int64) throws -> Int {
        guard case .integer(let number)? = fields[key], (0...max).contains(number) else { throw Invalid(field: key) }
        return Int(number)
    }

    func uuid(_ key: String) throws -> UUID {
        guard let id = UUID(uuidString: try string(key)) else { throw Invalid(field: key) }
        return id
    }

    func date(_ key: String) throws -> Date {
        guard let date = UTCTimestamp.date(from: try string(key)) else { throw Invalid(field: key) }
        return date
    }

    func array(_ key: String) throws -> [JSONValue] {
        guard case .array(let items)? = fields[key] else { throw Invalid(field: key) }
        return items
    }

    func choice<Choice: RawRepresentable<String>>(_ key: String) throws -> Choice {
        guard let choice = Choice(rawValue: try string(key)) else { throw Invalid(field: key) }
        return choice
    }

    func choices<Choice: RawRepresentable<String> & Hashable>(_ key: String) throws -> [Choice] {
        let choices = try array(key).map { item -> Choice in
            guard case .string(let text) = item, let choice = Choice(rawValue: text) else { throw Invalid(field: key) }
            return choice
        }
        guard !choices.isEmpty, Set(choices).count == choices.count else { throw Invalid(field: key) }
        return choices
    }
}

/// The published Capture Profile: how this task must be recorded. Every limit comes from here; the app adds none.
public struct CaptureProfile: Equatable, Sendable {
    public enum Orientation: String, Codable, Sendable { case landscape, portrait }
    public enum Container: String, Sendable { case mp4, mov }
    public enum UploadNetwork: String, Sendable { case wifiOnly = "wifi_only", anyWithConsent = "any_with_consent" }
    public enum ThermalLimit: String, Sendable { case nominal, fair, serious }
    private enum Audio: String { case off, on }

    public let versionID: UUID
    public let minWidth: Int
    public let minHeight: Int
    public let orientation: Orientation
    public let fps: Int
    /// In the order the profile prefers them.
    public let codecs: [DeviceRegistration.VideoMode.Codec]
    public let containers: [Container]
    public let minDurationMS: Int
    public let maxDurationMS: Int
    public let recordsAudio: Bool
    public let needsMotionSensor: Bool
    public let mounting: [Mounting]
    public let minFreeStorageBytes: Int?
    public let minBatteryPercent: Int?
    public let maxThermalState: ThermalLimit?
    /// Nil while detection is off. It is advice and needs a usable model.
    public let detection: DetectionRules?
    /// Voice and image quality checks belong to C7. This version records without them, whatever the profile says.
    public let requestsVoice: Bool
    public let uploadNetwork: UploadNetwork
    public let uploadChunkBytes: Int

    init(_ document: [String: JSONValue]) throws {
        let root = try DocumentReader(.object(document), fields: [
            "schema_version", "artifact_type", "profile_version_id", "profile_key", "version", "video", "sensors", "mounting",
            "preflight", "detection", "guidance", "upload",
        ], optional: ["quality"])
        guard try root.string("schema_version") == DocumentReader.schemaVersion else { throw DocumentReader.Invalid(field: "schema_version") }
        versionID = try root.uuid("profile_version_id")
        _ = try root.string("profile_key")
        _ = try root.positive("version")
        mounting = try root.choices("mounting")

        let video = try DocumentReader(root.value("video"), fields: [
            "min_width", "min_height", "orientation", "fps", "codec", "container", "min_duration_ms", "max_duration_ms", "audio",
        ])
        minWidth = try video.positive("min_width")
        minHeight = try video.positive("min_height")
        orientation = try video.choice("orientation")
        fps = try video.positive("fps", max: 240)
        codecs = try video.choices("codec")
        containers = try video.choices("container")
        minDurationMS = try video.positive("min_duration_ms")
        maxDurationMS = try video.positive("max_duration_ms")
        guard minDurationMS <= maxDurationMS else { throw DocumentReader.Invalid(field: "max_duration_ms") }
        // An undecided audio policy is an object, which `choice` refuses: such a profile cannot be used (OD-C6).
        let audio: Audio = try video.choice("audio")
        recordsAudio = audio == .on

        needsMotionSensor = try DocumentReader(root.value("sensors"), fields: ["imu"]).bool("imu")

        let preflight = try DocumentReader(root.value("preflight"), fields: [],
                                           optional: ["min_free_storage_bytes", "min_battery_percent", "max_thermal_state"])
        minFreeStorageBytes = preflight.has("min_free_storage_bytes") ? try preflight.positive("min_free_storage_bytes") : nil
        minBatteryPercent = preflight.has("min_battery_percent") ? try preflight.positive("min_battery_percent", max: 100) : nil
        maxThermalState = preflight.has("max_thermal_state") ? try preflight.choice("max_thermal_state") : nil

        detection = try DetectionRules(DocumentReader(root.value("detection"), fields: [
            "enabled", "model_version_id", "evaluation_report_id", "sample_hz", "required_objects",
        ], optional: ["max_result_gap_ms", "hands"]))
        requestsVoice = try DocumentReader(root.value("guidance"), fields: [
            "voice_enabled", "prompt_catalog_version_id", "evaluation_report_id", "prompts_in_audio_track", "global_cooldown_ms", "cooldowns_ms",
        ]).bool("voice_enabled")

        let upload = try DocumentReader(root.value("upload"), fields: ["network", "chunk_bytes"])
        uploadNetwork = try upload.choice("network")
        uploadChunkBytes = try upload.positive("chunk_bytes")
    }
}
