import Foundation

public struct ObjectRule: Codable, Equatable, Sendable {
    let key: String
    let minConfidencePermille: Int
    let thresholds: CoverageThresholds
}

/// The decided values of a profile that has detection switched on.
public struct DetectionRules: Equatable, Sendable {
    let bundleVersionID: UUID
    let sampleHz: Int
    let maxGapMS: Int
    let objects: [ObjectRule]
    let hands: HandRules?

    /// Nil while detection is off. Throws when it is on with something undecided or impossible.
    init?(_ detection: DocumentReader) throws {
        guard try detection.bool("enabled") else { return nil }
        bundleVersionID = try detection.uuid("model_version_id")
        _ = try detection.uuid("evaluation_report_id")
        sampleHz = try detection.positive("sample_hz")
        maxGapMS = try detection.positive("max_result_gap_ms")
        objects = try detection.array("required_objects").map { value in
            let rule = try DocumentReader(value, fields: ["key", "min_confidence_permille", "grace_ms", "missing_threshold_ms", "recovery_ms"])
            return ObjectRule(key: try rule.string("key"), minConfidencePermille: try rule.nonNegative("min_confidence_permille", max: 1000),
                              thresholds: try Self.thresholds(rule))
        }
        if detection.has("hands"), !detection.isNull("hands") {
            let rule = try DocumentReader(detection.value("hands"), fields: [
                "min_hands", "min_confidence_permille", "edge_margin_permille", "near_edge_margin_permille", "visible", "framed",
            ])
            func machine(_ name: String) throws -> CoverageThresholds {
                try Self.thresholds(DocumentReader(rule.value(name), fields: ["grace_ms", "missing_threshold_ms", "recovery_ms"]))
            }
            hands = HandRules(minHands: try rule.positive("min_hands", max: 2), minConfidencePermille: try rule.nonNegative("min_confidence_permille", max: 1000),
                              edgeMarginPermille: try rule.nonNegative("edge_margin_permille", max: 1000),
                              nearEdgeMarginPermille: try rule.nonNegative("near_edge_margin_permille", max: 1000),
                              visible: try machine("visible"), framed: try machine("framed"))
        } else { hands = nil }
        guard !objects.isEmpty || hands != nil, Set(objects.map(\.key)).count == objects.count,
              objects.allSatisfy(\.thresholds.isUsable), hands?.isUsable != false else { throw DocumentReader.Invalid(field: "detection") }
    }

    private static func thresholds(_ reader: DocumentReader) throws -> CoverageThresholds {
        CoverageThresholds(graceMS: try reader.positive("grace_ms"), missingMS: try reader.positive("missing_threshold_ms"),
                           recoveryMS: try reader.positive("recovery_ms"))
    }

    /// The roles that this task needs a model for.
    public var roles: [DetectionModel.Role] { (objects.isEmpty ? [] : [.objects]) + (hands == nil ? [] : [.hands]) }
}

/// The models and rules a recording runs with. They are fixed when it starts, whatever is published or revoked later. A part
/// without a usable model is nil, and the recording goes on without it.
public struct GuidanceTerms: Codable, Equatable, Sendable {
    public struct ActiveModel: Codable, Equatable, Sendable {
        let versionID: UUID
        let accelerator: Accelerator
    }

    let bundleVersionID: UUID
    public let sampleHz: Int
    let maxGapMS: Int
    let objectModel: ActiveModel?
    let objects: [ObjectRule]
    let handModel: ActiveModel?
    let hands: HandRules?
    /// As the task names the objects, by key.
    public let labels: [String: LocalizedText]

    /// Nil when no part has a model.
    public init?(_ rules: DetectionRules, models: [DetectionModel.Role: UsableModel], labels: [String: LocalizedText]) {
        guard !models.isEmpty else { return nil }
        func active(_ role: DetectionModel.Role) -> ActiveModel? { models[role].map { ActiveModel(versionID: $0.model.versionID, accelerator: $0.accelerator) } }
        bundleVersionID = rules.bundleVersionID
        sampleHz = rules.sampleHz
        maxGapMS = rules.maxGapMS
        objectModel = active(.objects)
        objects = objectModel == nil ? [] : rules.objects
        handModel = active(.hands)
        hands = handModel == nil ? nil : rules.hands
        self.labels = labels
    }

    var modelIDs: [UUID] { [objectModel?.versionID, handModel?.versionID].compactMap(\.self) }
}

public struct DetectedObject: Equatable, Sendable {
    let key: String
    let score: Double
    let box: DetectionBox

    public init(key: String, score: Double, box: DetectionBox) {
        self.key = key
        self.score = score
        self.box = box
    }
}

/// Why there are no results, as the event log names it.
public enum GuidanceOutage: String, Codable, CaseIterable, Sendable {
    case thermal, lowPower = "low_power", modelUnavailable = "model_unavailable", inferenceFailed = "inference_failed", inferenceSlow = "inference_slow"
    /// Only for prompts: there is no voice for the language. Detection goes on.
    case voiceUnavailable = "voice_unavailable"
}

/// What the detector has to say. Times are nanoseconds on the continuous clock. A frame's time is when it was captured, not
/// when it was analysed.
public enum DetectorReport: Equatable, Sendable {
    case loaded(DetectionModel.Role)
    case objects([DetectedObject], frame: Int64)
    case hands([DetectedHand], frame: Int64)
    case unavailable(GuidanceOutage, at: Int64)
}

/// Advice during one part of a recording, from its start or a pause to the next pause. It is shown, and logged as
/// `device_advisory`, and never decides anything about the recording (FR-C-44).
public struct Guidance: Sendable {
    public struct ObjectStatus: Equatable, Sendable {
        /// In the order in which the screen lists them.
        public enum Urgency: Int, Sendable { case missing, unsure, visible }

        public let key: String
        public let label: LocalizedText?
        var state = Coverage.State.unknown
        var isSearching = false
        /// Where it is now. Nil as soon as a result does not have it.
        public internal(set) var box: DetectionBox?

        public var urgency: Urgency {
            switch state {
            case .missing: .missing
            // Not seen yet, gone for a moment, or back but not for long enough: neither sentence would be true.
            case .unknown, .recovering: .unsure
            case .grace: isSearching ? .unsure : .visible
            case .visible: .visible
            }
        }
    }

    /// While there is an outage the states may no longer be true.
    public struct View: Equatable, Sendable {
        public internal(set) var objects: [ObjectStatus]
        /// Nil when the task has no hand requirement.
        public internal(set) var handCount: Int?
        public internal(set) var handsNearEdge = false
        public internal(set) var outage: GuidanceOutage?

        /// The objects that need attention first, and how many do not fit.
        public func listed(_ limit: Int) -> (objects: [ObjectStatus], more: Int) {
            let sorted = objects.enumerated().sorted { ($0.element.urgency.rawValue, $0.offset) < ($1.element.urgency.rawValue, $1.offset) }.map(\.element)
            return (Array(sorted.prefix(limit)), max(0, sorted.count - limit))
        }
    }

    private let terms: GuidanceTerms
    private var objects: [Coverage]
    private var hands: HandCoverage?
    private var lastObjectsMS: Int
    private var outageSinceMS = 0
    public private(set) var view: View

    public init(_ terms: GuidanceTerms, startMS: Int) {
        self.terms = terms
        objects = terms.objects.map { Coverage($0.thresholds, maxGapMS: terms.maxGapMS, startMS: startMS) }
        hands = terms.hands.map { HandCoverage($0, maxGapMS: terms.maxGapMS, startMS: startMS) }
        lastObjectsMS = startMS
        view = View(objects: terms.objects.map { ObjectStatus(key: $0.key, label: terms.labels[$0.key]) }, handCount: terms.hands.map { _ in 0 })
    }

    /// What is wrong now, for the prompts, objects in the order of the task.
    public var needs: [Need] {
        let isCurrent = view.outage == nil
        let missing = zip(terms.objects, objects).filter { $0.1.isOpen }.map { Need(.objectMissing, subject: $0.key, isActive: isCurrent && $1.state == .missing) }
        return missing + (hands?.needs(isCurrent: isCurrent) ?? [])
    }

    /// Returns what belongs in the event log. `zero` is the start of the recording clock.
    public mutating func next(_ report: DetectorReport, zero: Int64) -> [RecordingEvent.Kind] {
        func milliseconds(_ time: Int64) -> Int { Int((Double(time - zero) / 1_000_000).rounded(.down)) }
        switch report {
        case .loaded(let role):
            guard let model = role == .hands ? terms.handModel : terms.objectModel else { return [] }
            return [.modelActivated(model.versionID, bundle: terms.bundleVersionID, model.accelerator)]
        case .unavailable(let cause, let time): return unavailable(cause, milliseconds(time))
        case .objects(let found, let time): return restored(milliseconds(time)) + objects(found, milliseconds(time))
        case .hands(let found, let time): return restored(milliseconds(time)) + hands(found, milliseconds(time))
        }
    }

    private mutating func unavailable(_ cause: GuidanceOutage, _ time: Int) -> [RecordingEvent.Kind] {
        for index in objects.indices { objects[index].unavailable() }
        hands?.unavailable()
        guard view.outage == nil else { return [] }
        outageSinceMS = time
        for index in view.objects.indices { view.objects[index].box = nil }
        view.handsNearEdge = false
        view.outage = cause
        return [.guidanceDegraded(cause)]
    }

    /// A frame from before the outage does not end it.
    private mutating func restored(_ time: Int) -> [RecordingEvent.Kind] {
        guard view.outage != nil, time >= outageSinceMS else { return [] }
        view.outage = nil
        return [.guidanceRestored(degradedMS: time - outageSinceMS)]
    }

    private mutating func objects(_ found: [DetectedObject], _ time: Int) -> [RecordingEvent.Kind] {
        guard let model = terms.objectModel, view.outage == nil, time >= lastObjectsMS else { return [] }
        lastObjectsMS = time
        var events: [RecordingEvent.Kind] = []
        for (index, rule) in terms.objects.enumerated() {
            let best = found.filter { $0.key == rule.key && $0.score.isAtLeast(permille: rule.minConfidencePermille) }.max { $0.score < $1.score }
            switch objects[index].result(best != nil, at: time) {
            case .missing(let seenBefore): events.append(.objectMissing(rule.key, model: model.versionID, seenBefore: seenBefore))
            case .recovered(let missing): events.append(.objectRecovered(rule.key, model: model.versionID, missingMS: missing))
            case nil: break
            }
            view.objects[index].state = objects[index].state
            view.objects[index].isSearching = objects[index].isSearching
            view.objects[index].box = best?.box
        }
        return events
    }

    private mutating func hands(_ found: [DetectedHand], _ time: Int) -> [RecordingEvent.Kind] {
        guard let model = terms.handModel, view.outage == nil, let events = hands?.result(found, at: time) else { return [] }
        view.handCount = hands?.count
        view.handsNearEdge = hands?.isNearEdge ?? false
        return events.map { requirement, event in
            switch event {
            case .missing(let seenBefore): .handsMissing(requirement, model: model.versionID, seenBefore: seenBefore)
            case .recovered(let missing): .handsRecovered(requirement, model: model.versionID, missingMS: missing)
            }
        }
    }
}
