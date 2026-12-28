import Foundation

/// Always from the signed profile.
public struct CoverageThresholds: Codable, Equatable, Sendable {
    let graceMS: Int
    let missingMS: Int
    let recoveryMS: Int

    var isUsable: Bool { (1...max(1, missingMS)).contains(graceMS) && recoveryMS > 0 }
}

/// Whether one required thing is in view (FR-C-42, MODEL_BUNDLE.md §6). Pure: it knows no camera, model or clock. The shared
/// vectors hold it equal to the Android app.
public struct Coverage: Sendable {
    public enum State: String, Sendable { case unknown = "UNKNOWN", visible = "VISIBLE", grace = "GRACE", missing = "MISSING", recovering = "RECOVERING" }

    enum Event: Equatable {
        /// Not seen before means never since the segment began.
        case missing(seenBefore: Bool)
        case recovered(missingMS: Int)
    }

    private let thresholds: CoverageThresholds
    /// The longest interval between two results that still counts.
    private let maxGapMS: Int
    private(set) var state = State.unknown
    /// Time in results of the same kind that follow each other. An outage adds nothing and takes nothing away.
    private var counted = 0
    private var wasThere: Bool?
    private var lastMS: Int
    private var hadOutage = false
    private var missingSinceMS = 0

    /// Begins with a recording, or with the part that follows a pause.
    init(_ thresholds: CoverageThresholds, maxGapMS: Int, startMS: Int) {
        self.thresholds = thresholds
        self.maxGapMS = maxGapMS
        lastMS = startMS
    }

    /// Missing, or back but not for long enough yet.
    var isOpen: Bool { state == .missing || state == .recovering }

    /// Absent for longer than the grace time. Changes only what the screen shows.
    var isSearching: Bool { state == .grace && counted >= thresholds.graceMS }

    /// The detector has stopped or is late. The interval that contains this moment does not count.
    mutating func unavailable() { hadOutage = true }

    /// The time is that of the frame on the recording clock. A result out of order is dropped.
    mutating func result(_ isThere: Bool, at time: Int) -> Event? {
        guard time >= lastMS else { return nil }
        let interval = time - lastMS
        if isThere != wasThere { counted = 0 } else if !hadOutage, interval <= maxGapMS { counted += interval }
        wasThere = isThere
        lastMS = time
        hadOutage = false
        return isThere ? seen() : absent()
    }

    private mutating func seen() -> Event? {
        switch state {
        case .unknown, .grace: state = .visible
        case .missing: state = .recovering
        case .visible, .recovering: break
        }
        guard state == .recovering, counted >= thresholds.recoveryMS else { return nil }
        state = .visible
        return .recovered(missingMS: lastMS - missingSinceMS)
    }

    private mutating func absent() -> Event? {
        switch state {
        case .visible: state = .grace
        case .recovering: state = .missing
        case .unknown, .grace, .missing: break
        }
        guard state != .missing, counted >= thresholds.missingMS else { return nil }
        let seenBefore = state == .grace
        state = .missing
        missingSinceMS = lastMS
        return .missing(seenBefore: seenBefore)
    }
}

/// Edges from 0 to 1 of the upright recorded video.
public struct DetectionBox: Equatable, Sendable {
    public let left, top, right, bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }
}

public struct DetectedHand: Equatable, Sendable {
    let score: Double
    let box: DetectionBox

    public init(score: Double, box: DetectionBox) {
        self.score = score
        self.box = box
    }
}

/// The hand requirement of a profile.
public struct HandRules: Codable, Equatable, Sendable {
    let minHands: Int
    let minConfidencePermille: Int
    let edgeMarginPermille: Int
    let nearEdgeMarginPermille: Int
    let visible: CoverageThresholds
    let framed: CoverageThresholds

    var isUsable: Bool { (1...2).contains(minHands) && nearEdgeMarginPermille > edgeMarginPermille && visible.isUsable && framed.isUsable }
}

public enum HandRequirement: String, Codable, Sendable { case visible, framed }

/// The hand requirement as two machines side by side (MODEL_BUNDLE.md §7).
struct HandCoverage: Sendable {
    private let rules: HandRules
    private var visibleMachine: Coverage
    private var framedMachine: Coverage
    private var lastMS: Int
    /// A hand comes close to the edge. A cue on the screen, never logged.
    private(set) var isNearEdge = false
    /// The framing became what the contributor should put right, and has not been right since.
    private var isFramingOpen = false
    /// How many hands the last result had.
    private(set) var count = 0

    init(_ rules: HandRules, maxGapMS: Int, startMS: Int) {
        self.rules = rules
        visibleMachine = Coverage(rules.visible, maxGapMS: maxGapMS, startMS: startMS)
        framedMachine = Coverage(rules.framed, maxGapMS: maxGapMS, startMS: startMS)
        lastMS = startMS
    }

    var visible: Coverage.State { visibleMachine.state }
    var framed: Coverage.State { framedMachine.state }

    /// What the contributor should put right first.
    var trigger: Prompt.Trigger? { visible == .missing ? .handsNotVisible : framed == .missing ? .framingOff : nil }

    func needs(isCurrent: Bool) -> [Need] {
        (visibleMachine.isOpen ? [Need(.handsNotVisible, isActive: isCurrent && trigger == .handsNotVisible)] : [])
            + (isFramingOpen ? [Need(.framingOff, isActive: isCurrent && trigger == .framingOff)] : [])
    }

    mutating func unavailable() {
        visibleMachine.unavailable()
        framedMachine.unavailable()
        isNearEdge = false
    }

    mutating func result(_ hands: [DetectedHand], at time: Int) -> [(HandRequirement, Coverage.Event)] {
        guard time >= lastMS else { return [] }
        lastMS = time
        let margins = hands.filter { $0.score.isAtLeast(permille: rules.minConfidencePermille) }.map(\.box.margin)
        let clear = margins.filter { $0.isAtLeast(permille: rules.edgeMarginPermille) }
        count = margins.count
        isNearEdge = clear.contains { !$0.isAtLeast(permille: rules.nearEdgeMarginPermille) }
        let events: [(HandRequirement, Coverage.Event?)] = [(.visible, visibleMachine.result(margins.count >= rules.minHands, at: time)),
                                                            (.framed, framedMachine.result(clear.count >= rules.minHands, at: time))]
        isFramingOpen = trigger == .framingOff || isFramingOpen && framedMachine.isOpen
        return events.compactMap { requirement, event in event.map { (requirement, $0) } }
    }
}

extension DetectionBox {
    /// Distance of the closest side to the edge of the picture.
    fileprivate var margin: Double { min(left, top, 1 - right, 1 - bottom) }
}

extension Double {
    /// Contract limits are thousandths. The tolerance only hides the rounding of `1 - 0.98`.
    func isAtLeast(permille: Int) -> Bool { self * 1000 >= Double(permille) - 1e-6 }
}
