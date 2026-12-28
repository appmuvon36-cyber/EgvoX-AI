import Foundation

/// An entry of the recording event log (recording-event-log.schema.json). C4 writes these types; detection and prompts
/// follow in C6 and C7.
public struct RecordingEvent: Codable, Equatable, Sendable {
    public enum Interruption: String, Codable, CaseIterable, Sendable {
        case incomingCall = "incoming_call"
        case appBackgrounded = "app_backgrounded"
        case permissionRevoked = "permission_revoked"
        case storageFull = "storage_full"
        case thermalCritical = "thermal_critical"
        case cameraUnavailable = "camera_unavailable"
        case processKilled = "process_killed"
    }

    public enum Kind: Equatable, Sendable {
        case started
        case finalized(durationMS: Int)
        case interruptionBegan(Interruption)
        case interruptionEnded(gapMS: Int)
        case thermalStateChanged(PhoneConditions.Thermal)
        case storageLow(freeBytes: Int)
    }

    public let seq: Int
    /// Milliseconds on the recording clock, whose zero is the first frame.
    public let offsetMS: Int
    public let at: Date
    public let kind: Kind

    public init(seq: Int, offsetMS: Int, at: Date, kind: Kind) {
        self.seq = seq
        self.offsetMS = offsetMS
        self.at = at
        self.kind = kind
    }

    private enum Keys: String, CodingKey { case seq, type, offset_ms, at, data }
    private enum DataKeys: String, CodingKey { case duration_ms, reason, gap_ms, state, free_bytes }
    private enum TypeName: String, Codable {
        case recording_started, recording_finalized, interruption_began, interruption_ended, thermal_state_changed, storage_low
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let data = try values.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        seq = try values.decode(Int.self, forKey: .seq)
        offsetMS = try values.decode(Int.self, forKey: .offset_ms)
        at = try values.decode(Date.self, forKey: .at)
        switch try values.decode(TypeName.self, forKey: .type) {
        case .recording_started: kind = .started
        case .recording_finalized: kind = .finalized(durationMS: try data.decode(Int.self, forKey: .duration_ms))
        case .interruption_began: kind = .interruptionBegan(try data.decode(Interruption.self, forKey: .reason))
        case .interruption_ended: kind = .interruptionEnded(gapMS: try data.decode(Int.self, forKey: .gap_ms))
        case .thermal_state_changed:
            let name = try data.decode(String.self, forKey: .state)
            guard let state = PhoneConditions.Thermal.allCases.first(where: { $0.contractName == name }) else {
                throw DecodingError.dataCorruptedError(forKey: .state, in: data, debugDescription: name)
            }
            kind = .thermalStateChanged(state)
        case .storage_low: kind = .storageLow(freeBytes: try data.decode(Int.self, forKey: .free_bytes))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(seq, forKey: .seq)
        try values.encode(offsetMS, forKey: .offset_ms)
        try values.encode(at, forKey: .at)
        var data = values.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        let type: TypeName
        switch kind {
        case .started: type = .recording_started
        case .finalized(let duration):
            type = .recording_finalized
            try data.encode(duration, forKey: .duration_ms)
        case .interruptionBegan(let reason):
            type = .interruption_began
            try data.encode(reason, forKey: .reason)
        case .interruptionEnded(let gap):
            type = .interruption_ended
            try data.encode(gap, forKey: .gap_ms)
        case .thermalStateChanged(let state):
            type = .thermal_state_changed
            try data.encode(state.contractName, forKey: .state)
        case .storageLow(let free):
            type = .storage_low
            try data.encode(free, forKey: .free_bytes)
        }
        try values.encode(type, forKey: .type)
    }
}

extension PhoneConditions.Thermal {
    var contractName: String {
        switch self {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        }
    }
}
