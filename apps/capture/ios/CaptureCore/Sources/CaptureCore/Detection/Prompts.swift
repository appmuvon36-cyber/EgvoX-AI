import Foundation

/// A sentence that staff approved in both languages. The app never changes it or adds to it (FR-C-50).
public struct Prompt: Equatable, Sendable {
    public enum Trigger: String, Sendable {
        case objectMissing = "object_missing", handsNotVisible = "hands_not_visible", framingOff = "framing_off"
        case tooDark = "too_dark", tooBright = "too_bright", cameraUnstable = "camera_unstable"
        case storageLow = "storage_low", thermalWarning = "thermal_warning", recordingStopped = "recording_stopped"

        /// The recorder already shows a message of its own for these, so the catalog's sentence is only spoken.
        public var hasOwnMessage: Bool { [.storageLow, .thermalWarning, .recordingStopped].contains(self) }
    }

    /// The most urgent first.
    enum Priority: String, CaseIterable { case critical, high, medium, low }

    let key: String
    public let trigger: Trigger
    let priority: Priority
    let cooldownKey: String
    let hasVoice: Bool
    public let hasHaptic: Bool
    public let text: LocalizedText

    init(_ value: JSONValue) throws {
        let prompt = try DocumentReader(value, fields: ["key", "trigger", "priority", "cooldown_key", "channels", "text"])
        key = try prompt.string("key")
        trigger = try prompt.choice("trigger")
        priority = try prompt.choice("priority")
        cooldownKey = try prompt.string("cooldown_key")
        let channels = try DocumentReader(prompt.value("channels"), fields: ["voice", "visual", "haptic"])
        hasVoice = try channels.bool("voice")
        hasHaptic = try channels.bool("haptic")
        let text = try DocumentReader(prompt.value("text"), fields: ["en", "id"])
        self.text = LocalizedText(en: try text.string("en"), id: try text.string("id"))
        guard try channels.bool("visual"), ![self.text.en, self.text.id].contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw DocumentReader.Invalid(field: "channels")
        }
    }
}

/// The published catalog (prompt-catalog.schema.json). Its signature was checked before it is read.
public struct PromptCatalog: Equatable, Sendable {
    let versionID: UUID
    let prompts: [Prompt]

    init(_ document: [String: JSONValue]) throws {
        let root = try DocumentReader(.object(document), fields: ["schema_version", "artifact_type", "catalog_version_id", "version", "prompts"])
        guard try root.string("schema_version") == DocumentReader.schemaVersion else { throw DocumentReader.Invalid(field: "schema_version") }
        versionID = try root.uuid("catalog_version_id")
        _ = try root.positive("version")
        prompts = try root.array("prompts").map(Prompt.init)
        guard !prompts.isEmpty, Set(prompts.map(\.key)).count == prompts.count else { throw DocumentReader.Invalid(field: "prompts") }
    }
}

/// The part of a profile that says how prompts may be given.
public struct PromptRules: Equatable, Sendable {
    public let voiceEnabled: Bool
    let inAudioTrack: Bool
    /// Nil while undecided.
    let globalCooldownMS: Int?
    /// Only those that are decided.
    let cooldownsMS: [String: Int]

    init(_ value: JSONValue) throws {
        let guidance = try DocumentReader(value, fields: [
            "voice_enabled", "prompt_catalog_version_id", "evaluation_report_id", "prompts_in_audio_track", "global_cooldown_ms", "cooldowns_ms",
        ])
        voiceEnabled = try guidance.bool("voice_enabled")
        inAudioTrack = try guidance.bool("prompts_in_audio_track")
        globalCooldownMS = try? guidance.positive("global_cooldown_ms")
        guard case .object(let cooldowns) = guidance.value("cooldowns_ms") else { throw DocumentReader.Invalid(field: "cooldowns_ms") }
        cooldownsMS = cooldowns.compactMapValues { if case .integer(let time) = $0, time > 0 { Int(time) } else { nil } }
    }
}

/// The prompts and rules a recording runs with. They are fixed when it starts.
public struct PromptTerms: Equatable, Sendable {
    let catalogVersionID: UUID
    let prompts: [Prompt]
    let globalCooldownMS: Int
    let cooldownsMS: [String: Int]
    /// Whether the task lets the phone speak. The contributor can still switch it off.
    public let voice: Bool

    var sentences: [String: LocalizedText] { Dictionary(uniqueKeysWithValues: prompts.map { ($0.key, $0.text) }) }

    /// Nil when the task has no catalog, or one of its cooldowns is undecided.
    public init?(_ profile: CaptureProfile, _ catalog: PromptCatalog?) {
        self.init(profile.prompts, catalog, recordsAudio: profile.recordsAudio)
    }

    init?(_ rules: PromptRules, _ catalog: PromptCatalog?, recordsAudio: Bool) {
        guard let catalog, let global = rules.globalCooldownMS, catalog.prompts.allSatisfy({ rules.cooldownsMS[$0.cooldownKey] != nil }) else { return nil }
        catalogVersionID = catalog.versionID
        prompts = catalog.prompts
        globalCooldownMS = global
        cooldownsMS = rules.cooldownsMS
        // Whatever plays the sound, the microphone may hear it (FR-C-52).
        voice = rules.voiceEnabled && (!recordsAudio || rules.inAudioTrack)
    }
}

/// Something the contributor should put right now. It is open until the condition has cleared for good. While it is not
/// active nothing is asked: the object is just coming back, or the detector cannot tell.
public struct Need: Equatable, Sendable {
    let trigger: Prompt.Trigger
    let subject: String?
    let isActive: Bool

    public init(_ trigger: Prompt.Trigger, subject: String? = nil, isActive: Bool = true) {
        self.trigger = trigger
        self.subject = subject
        self.isActive = isActive
    }

    fileprivate func isSame(as other: Need) -> Bool { trigger == other.trigger && subject == other.subject }
}

/// Turns needs into at most one prompt at a time, by the rules of PROMPTS.md. It has no clock: times are milliseconds on the
/// recording clock.
struct PromptResolver: Sendable {
    /// How a request ended. Each one does so once.
    enum Outcome { case shown(Prompt, spoken: Bool), suppressed(Prompt, PromptSuppression) }

    private struct Request {
        let need: Need
        let prompt: Prompt
        /// Lower is more urgent.
        let rank: Int
    }

    private let terms: PromptTerms
    /// Positions in the catalog, ordered by priority.
    private let ranks: [String: Int]
    private var needs: [Need] = []
    private var shownAt: [String: Int] = [:]
    private var lastShownAt: Int?
    private var last: (request: Request, spoken: Bool)?
    private var speakingFor: Request?
    private var waitingFor: Request?

    init(_ terms: PromptTerms) {
        self.terms = terms
        let ordered = Prompt.Priority.allCases.flatMap { priority in terms.prompts.filter { $0.priority == priority } }
        ranks = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element.key, $0.offset) })
    }

    var speaking: Prompt? { speakingFor?.prompt }
    var waiting: Prompt? { waitingFor?.prompt }

    /// The last prompt, for as long as its reason lasts.
    var current: (prompt: Prompt, spoken: Bool)? {
        guard let last, needs.contains(where: last.request.need.isSame) else { return nil }
        return (last.request.prompt, last.spoken)
    }

    /// - Parameters:
    ///   - now: everything that is open, objects in the order of the task.
    ///   - say: starts to speak and cuts off what is being spoken. Returns false when the prompt stays silent.
    mutating func update(_ now: [Need], at time: Int, speechFinished: Bool, say: (Prompt) -> Bool) -> [Outcome] {
        let opened = now.filter { need in need.isActive && !needs.contains(where: need.isSame) }
        needs = now
        var outcomes: [Outcome] = []

        if let waiting = waitingFor, !now.contains(where: { $0.isActive && $0.isSame(as: waiting.need) }) {
            waitingFor = nil
            outcomes.append(.suppressed(waiting.prompt, .conditionCleared))
        }
        if speechFinished { speakingFor = nil }

        var requests: [Request] = []
        for request in opened.compactMap(request) {
            if isCooling(request.prompt, time) { outcomes.append(.suppressed(request.prompt, .cooldown)) } else { requests.append(request) }
        }
        if speakingFor == nil, let waiting = waitingFor {
            waitingFor = nil
            if isCooling(waiting.prompt, time) { outcomes.append(.suppressed(waiting.prompt, .cooldown)) } else { requests.insert(waiting, at: 0) }
        }

        // Sorting keeps the order of requests with the same prompt.
        var rest = requests.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
        guard !rest.isEmpty else {
            if speakingFor == nil, waitingFor == nil {
                let reminders = now.filter { $0.isActive && $0.trigger != .recordingStopped }.compactMap(request).filter { !isCooling($0.prompt, time) }
                if let first = reminders.min(by: { $0.rank < $1.rank }) { outcomes.append(show(first, time, say)) }
            }
            return outcomes
        }
        let first = rest.removeFirst()
        if speakingFor == nil || first.prompt.priority == .critical && speakingFor?.prompt.priority != .critical {
            outcomes.append(show(first, time, say))
        } else if let waiting = waitingFor {
            // Only a higher priority takes the place of a waiting prompt, not an earlier position in the catalog.
            let isHigher = Self.level(first.prompt) < Self.level(waiting.prompt)
            waitingFor = isHigher ? first : waiting
            rest.insert(isHigher ? waiting : first, at: 0)
        } else { waitingFor = first }
        return outcomes + rest.map { .suppressed($0.prompt, .higherPriorityActive) }
    }

    private static func level(_ prompt: Prompt) -> Int { Prompt.Priority.allCases.firstIndex(of: prompt.priority) ?? 0 }

    private func request(_ need: Need) -> Request? {
        guard let prompt = terms.prompts.first(where: { $0.trigger == need.trigger }) else { return nil }
        return Request(need: need, prompt: prompt, rank: ranks[prompt.key] ?? 0)
    }

    private func isCooling(_ prompt: Prompt, _ time: Int) -> Bool {
        func isWithin(_ since: Int?, _ cooldown: Int) -> Bool { since.map { time - $0 < cooldown } ?? false }
        return isWithin(shownAt[prompt.cooldownKey], terms.cooldownsMS[prompt.cooldownKey] ?? 0)
            || prompt.priority != .critical && isWithin(lastShownAt, terms.globalCooldownMS)
    }

    private mutating func show(_ request: Request, _ time: Int, _ say: (Prompt) -> Bool) -> Outcome {
        shownAt[request.prompt.cooldownKey] = time
        lastShownAt = time
        let spoken = say(request.prompt)
        speakingFor = spoken ? request : nil
        last = (request, spoken)
        return .shown(request.prompt, spoken: spoken)
    }
}

/// The prompts of one recording, across its pauses.
public struct Prompting: Sendable {
    /// What became of a sentence that the phone was asked to speak.
    public enum Speech: Sendable { case started, silent, noVoice }

    public struct Shown: Equatable, Sendable {
        public let prompt: Prompt
        public let isSpoken: Bool
    }

    private let terms: PromptTerms
    private var resolver: PromptResolver
    private var hasReportedVoice = false

    public init(_ terms: PromptTerms) {
        self.terms = terms
        resolver = PromptResolver(terms)
    }

    /// For the screen, as long as the reason lasts. Nil for what has a message of its own.
    public var shown: Shown? { resolver.current.flatMap { $0.prompt.trigger.hasOwnMessage ? nil : Shown(prompt: $0.prompt, isSpoken: $0.spoken) } }

    /// Returns what belongs in the event log.
    /// - Parameters:
    ///   - speak: asked only for prompts that this task may speak.
    ///   - show: called for each prompt that is shown, for example to vibrate.
    public mutating func update(_ needs: [Need], at time: Int, speechFinished: Bool = false, speak: (Prompt) -> Speech, show: (Prompt) -> Void) -> [RecordingEvent.Kind] {
        var isVoiceMissing = false
        // The closure must not read self while the resolver changes.
        let terms = terms
        let outcomes = resolver.update(needs, at: time, speechFinished: speechFinished) { prompt in
            show(prompt)
            guard terms.voice, prompt.hasVoice else { return false }
            let speech = speak(prompt)
            if speech == .noVoice { isVoiceMissing = true }
            return speech == .started
        }
        var events: [RecordingEvent.Kind] = []
        if isVoiceMissing, !hasReportedVoice {
            hasReportedVoice = true
            events.append(.guidanceDegraded(.voiceUnavailable))
        }
        return events + outcomes.map { outcome in
            switch outcome {
            case .shown(let prompt, let spoken): .promptShown(prompt.key, catalog: terms.catalogVersionID, Self.channels(prompt, spoken: spoken))
            case .suppressed(let prompt, let cause): .promptSuppressed(prompt.key, catalog: terms.catalogVersionID, cause)
            }
        }
    }

    static func channels(_ prompt: Prompt, spoken: Bool) -> [PromptChannel] { (spoken ? [.voice] : []) + [.visual] + (prompt.hasHaptic ? [.haptic] : []) }
}

public enum PromptSuppression: String, Codable, Sendable {
    case cooldown, higherPriorityActive = "higher_priority_active", conditionCleared = "condition_cleared"
    /// Reserved in the contract.
    case mutedByUser = "muted_by_user", audioPolicy = "audio_policy"
}

public enum PromptChannel: String, Codable, Sendable { case voice, visual, haptic }

/// Where sound comes out.
public enum AudioRoute: String, Codable, Sendable { case builtIn = "built_in", wired, bluetooth, none }
