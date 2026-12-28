import Foundation

/// The checks of IMAGE_QUALITY.md, by the kind that the event log names.
public enum QualityCheck: String, Codable, CaseIterable, Sendable {
    case tooDark = "too_dark", tooBright = "too_bright", unstable

    fileprivate var trigger: Prompt.Trigger {
        switch self {
        case .tooDark: .tooDark
        case .tooBright: .tooBright
        case .unstable: .cameraUnstable
        }
    }
}

/// Always from the signed profile. A check that is nil is off.
public struct QualityRules: Equatable, Sendable {
    /// The highest value that counts as dark, or the lowest that counts as bright.
    struct Luma: Equatable {
        let limit: Int
        let permille: Int
    }
    struct Turning: Equatable {
        let speed: Int
        let windowMS: Int
    }

    let sampleHz: Int
    let maxGapMS: Int
    let tooDark: Luma?
    let tooBright: Luma?
    let unstable: Turning?
    fileprivate let thresholds: [QualityCheck: CoverageThresholds]

    public var needsPicture: Bool { tooDark != nil || tooBright != nil }

    /// Nil while the checks are off. Throws when they are on with something undecided or impossible.
    init?(_ value: JSONValue) throws {
        guard case .object(let fields) = value, fields["enabled"] == .bool(true) else { return nil }
        let quality = try DocumentReader(value, fields: [
            "enabled", "evaluation_report_id", "sample_hz", "max_result_gap_ms", "too_dark", "too_bright", "camera_unstable",
        ])
        _ = try quality.uuid("evaluation_report_id")
        sampleHz = try quality.positive("sample_hz")
        maxGapMS = try quality.positive("max_result_gap_ms")
        var thresholds: [QualityCheck: CoverageThresholds] = [:]
        func check(_ name: String, _ kind: QualityCheck, _ limits: Set<String>) throws -> DocumentReader? {
            if quality.isNull(name) { return nil }
            let check = try DocumentReader(quality.value(name), fields: limits.union(["onset_ms", "clear_ms"]))
            let onset = try check.positive("onset_ms")
            // There is no "searching" display, so the grace time has no effect.
            thresholds[kind] = CoverageThresholds(graceMS: onset, missingMS: onset, recoveryMS: try check.positive("clear_ms"))
            return check
        }
        func luma(_ name: String, _ kind: QualityCheck, _ limit: String) throws -> Luma? {
            try check(name, kind, [limit, "pixels_permille"]).map {
                Luma(limit: try $0.nonNegative(limit, max: 255), permille: try $0.nonNegative("pixels_permille", max: 1000))
            }
        }
        tooDark = try luma("too_dark", .tooDark, "luma_max")
        tooBright = try luma("too_bright", .tooBright, "luma_min")
        unstable = try check("camera_unstable", .unstable, ["speed_mrad_s", "window_ms"]).map {
            let window = try $0.positive("window_ms", max: 2000)
            guard window >= 2 else { throw DocumentReader.Invalid(field: "window_ms") }
            return Turning(speed: try $0.positive("speed_mrad_s", max: 35_000), windowMS: window)
        }
        self.thresholds = thresholds
    }
}

/// Picks the first frame of each interval of the sampling rate.
struct FrameSampler: Sendable {
    let hz: Int
    private var last = Int64.min

    init(hz: Int) { self.hz = min(hz, 1000) }

    mutating func take(_ time: Int64) -> Bool {
        let slot = time / (1_000_000_000 / Int64(hz))
        defer { last = slot }
        return slot != last
    }
}

/// Brightness of one frame, in full range, from every fourth pixel of every fourth row.
public struct LumaCount: Sendable {
    private var pixels = [Int](repeating: 0, count: 256)
    private let counted: Int

    /// - Parameter plane: an 8-bit luma plane whose rows begin `stride` bytes apart.
    public init(_ plane: UnsafeRawBufferPointer, width: Int, height: Int, stride rowBytes: Int, isVideoRange: Bool) {
        var pixels = pixels
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) { pixels[Int(plane[y * rowBytes + x])] += 1 }
        }
        if isVideoRange {
            var full = [Int](repeating: 0, count: 256)
            for (luma, count) in pixels.enumerated() { full[Self.fullRange(luma)] += count }
            pixels = full
        }
        self.pixels = pixels
        counted = pixels.reduce(0, +)
    }

    static func fullRange(_ luma: Int) -> Int { (min(max(luma - 16, 0), 219) * 255 + 109) / 219 }

    func isTooDark(_ rule: QualityRules.Luma) -> Bool? { share(0...rule.limit, rule) }
    func isTooBright(_ rule: QualityRules.Luma) -> Bool? { share(rule.limit...255, rule) }

    private func share(_ range: ClosedRange<Int>, _ rule: QualityRules.Luma) -> Bool? {
        counted == 0 ? nil : 1000 * pixels[range].reduce(0, +) >= rule.permille * counted
    }
}

/// How fast the phone has been turning just before a frame.
struct TurningWindow: Sendable {
    private let rule: QualityRules.Turning
    private var samples: [(time: Int64, squared: Int64)] = []

    init(_ rule: QualityRules.Turning) { self.rule = rule }

    /// The axes are in rad/s × 1,000,000, as in the sidecar.
    mutating func add(_ time: Int64, _ axes: [Int64]) {
        // So that the sum fits in 64 bits.
        let squared = axes.map { min(max($0, -35_000_000), 35_000_000) }.reduce(0) { $0 + $1 * $1 }
        samples.append((time, squared))
        if samples.count > 2000 { samples.removeFirst(1000) }
    }

    /// Nil without a sample in both halves of the window. Frames come in order. Times are nanoseconds.
    mutating func isUnstable(at frame: Int64) -> Bool? {
        let window = Int64(rule.windowMS) * 1_000_000
        samples.removeAll { frame - $0.time >= window }
        let within = samples.filter { $0.time <= frame }
        let newer = within.count { 2 * (frame - $0.time) < window }
        guard newer > 0, newer < within.count else { return nil }
        let speed = Int64(rule.speed) * 1000
        return within.reduce(0) { $0 + $1.squared } >= speed * speed * Int64(within.count)
    }
}

/// The picture checks during one part of a recording. Like all advice of the phone they decide nothing about it (FR-C-44).
public struct QualityWatch: Sendable {
    private struct Watch {
        var machine: Coverage
        var lastMS: Int?
    }

    private let rules: QualityRules
    private var sampler: FrameSampler
    private var turning: TurningWindow?
    private var watches: [QualityCheck: Watch]

    public init(_ rules: QualityRules, startMS: Int) {
        self.rules = rules
        sampler = FrameSampler(hz: rules.sampleHz)
        turning = rules.unstable.map(TurningWindow.init)
        watches = rules.thresholds.mapValues { Watch(machine: Coverage($0, maxGapMS: rules.maxGapMS, startMS: startMS)) }
    }

    public mutating func add(_ rotation: MotionSample) { turning?.add(rotation.time, [rotation.x, rotation.y, rotation.z]) }

    /// Whether the frame captured at this time is one to check.
    public mutating func takes(_ time: Int64) -> Bool { sampler.take(time) }

    /// - Parameters:
    ///   - luma: nil when the picture cannot be read.
    ///   - zero: start of the recording clock.
    /// - Returns: what belongs in the event log.
    public mutating func check(_ time: Int64, luma: LumaCount?, zero: Int64) -> [RecordingEvent.Kind] {
        let milliseconds = Int((time - zero) / 1_000_000)
        var results: [(QualityCheck, Bool?)] = []
        if let rule = rules.tooDark { results.append((.tooDark, luma?.isTooDark(rule))) }
        if let rule = rules.tooBright { results.append((.tooBright, luma?.isTooBright(rule))) }
        if turning != nil { results.append((.unstable, turning?.isUnstable(at: time))) }
        return results.compactMap { check, isBad in next(check, isBad, at: milliseconds) }
    }

    /// Nil means that nobody can tell.
    mutating func next(_ check: QualityCheck, _ isBad: Bool?, at time: Int) -> RecordingEvent.Kind? {
        guard let isBad else {
            watches[check]?.machine.unavailable()
            watches[check]?.lastMS = nil
            return nil
        }
        let event = watches[check]?.machine.result(!isBad, at: time)
        watches[check]?.lastMS = time
        return switch event {
        case .missing?: .qualityWarning(check)
        case .recovered(let missing)?: .qualityRecovered(check, warningMS: missing)
        case nil: nil
        }
    }

    func state(_ check: QualityCheck) -> Coverage.State? { watches[check]?.machine.state }

    /// What is wrong with the picture now, for the prompts. A check whose results stopped cannot tell.
    public func needs(at now: Int) -> [Need] {
        QualityCheck.allCases.compactMap { check in
            guard let watch = watches[check], watch.machine.isOpen else { return nil }
            let isCurrent = watch.lastMS.map { now - $0 <= rules.maxGapMS } ?? false
            return Need(check.trigger, isActive: isCurrent && watch.machine.state == .missing)
        }
    }
}
