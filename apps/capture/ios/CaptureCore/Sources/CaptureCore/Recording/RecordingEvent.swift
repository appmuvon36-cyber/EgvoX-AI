import Foundation

/// An entry of the recording event log (recording-event-log.schema.json). Prompts follow in C7.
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
        case modelActivated(UUID, bundle: UUID, Accelerator)
        case guidanceDegraded(GuidanceOutage)
        case guidanceRestored(degradedMS: Int)
        /// Not seen before means never since the recording, or the part after a pause, began.
        case objectMissing(String, model: UUID, seenBefore: Bool)
        case objectRecovered(String, model: UUID, missingMS: Int)
        case handsMissing(HandRequirement, model: UUID, seenBefore: Bool)
        case handsRecovered(HandRequirement, model: UUID, missingMS: Int)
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
    private enum DataKeys: String, CodingKey {
        case duration_ms, reason, gap_ms, state, free_bytes, model_version_id, bundle_version_id, accelerator, cause, degraded_ms, object_key,
        requirement, missing_ms
    }
    private enum TypeName: String, Codable {
        case recording_started, recording_finalized, interruption_began, interruption_ended, thermal_state_changed, storage_low
        case model_activated, guidance_degraded, guidance_restored, object_missing, object_recovered, hands_missing, hands_recovered
    }

    private enum Cause: String, Codable { case lost, never_seen }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let data = try values.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        seq = try values.decode(Int.self, forKey: .seq)
        offsetMS = try values.decode(Int.self, forKey: .offset_ms)
        at = try values.decode(Date.self, forKey: .at)
        func model() throws -> UUID { try data.decode(UUID.self, forKey: .model_version_id) }
        func seenBefore() throws -> Bool { try data.decode(Cause.self, forKey: .cause) == .lost }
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
        case .model_activated:
            kind = .modelActivated(try model(), bundle: try data.decode(UUID.self, forKey: .bundle_version_id),
                                   try data.decode(Accelerator.self, forKey: .accelerator))
        case .guidance_degraded: kind = .guidanceDegraded(try data.decode(GuidanceOutage.self, forKey: .cause))
        case .guidance_restored: kind = .guidanceRestored(degradedMS: try data.decode(Int.self, forKey: .degraded_ms))
        case .object_missing: kind = .objectMissing(try data.decode(String.self, forKey: .object_key), model: try model(), seenBefore: try seenBefore())
        case .object_recovered:
            kind = .objectRecovered(try data.decode(String.self, forKey: .object_key), model: try model(), missingMS: try data.decode(Int.self, forKey: .missing_ms))
        case .hands_missing: kind = .handsMissing(try data.decode(HandRequirement.self, forKey: .requirement), model: try model(), seenBefore: try seenBefore())
        case .hands_recovered:
            kind = .handsRecovered(try data.decode(HandRequirement.self, forKey: .requirement), model: try model(),
                                   missingMS: try data.decode(Int.self, forKey: .missing_ms))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(seq, forKey: .seq)
        try values.encode(offsetMS, forKey: .offset_ms)
        try values.encode(at, forKey: .at)
        var data = values.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        func encodeMissing(_ model: UUID, _ seenBefore: Bool) throws {
            try data.encode(model.wire, forKey: .model_version_id)
            try data.encode(seenBefore ? Cause.lost : .never_seen, forKey: .cause)
        }
        func encodeRecovered(_ model: UUID, _ missing: Int) throws {
            try data.encode(model.wire, forKey: .model_version_id)
            try data.encode(missing, forKey: .missing_ms)
        }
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
        case .modelActivated(let model, let bundle, let accelerator):
            type = .model_activated
            try data.encode(model.wire, forKey: .model_version_id)
            try data.encode(bundle.wire, forKey: .bundle_version_id)
            try data.encode(accelerator, forKey: .accelerator)
        case .guidanceDegraded(let cause):
            type = .guidance_degraded
            try data.encode(cause, forKey: .cause)
        case .guidanceRestored(let degraded):
            type = .guidance_restored
            try data.encode(degraded, forKey: .degraded_ms)
        case .objectMissing(let key, let model, let seenBefore):
            type = .object_missing
            try data.encode(key, forKey: .object_key)
            try encodeMissing(model, seenBefore)
        case .objectRecovered(let key, let model, let missing):
            type = .object_recovered
            try data.encode(key, forKey: .object_key)
            try encodeRecovered(model, missing)
        case .handsMissing(let requirement, let model, let seenBefore):
            type = .hands_missing
            try data.encode(requirement, forKey: .requirement)
            try encodeMissing(model, seenBefore)
        case .handsRecovered(let requirement, let model, let missing):
            type = .hands_recovered
            try data.encode(requirement, forKey: .requirement)
            try encodeRecovered(model, missing)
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
