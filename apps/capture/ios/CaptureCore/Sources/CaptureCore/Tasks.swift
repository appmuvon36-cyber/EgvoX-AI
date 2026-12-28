import Foundation

public struct LocalizedText: Codable, Equatable, Hashable, Sendable {
    public let en: String
    public let id: String
    public func text(_ language: String) -> String { language == "id" ? id : en }
}

public enum Mounting: String, Codable, CaseIterable, Sendable {
    case head, chest, glasses, handheld, other

    public init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// Work Order terms before fees, for the whole volume. Shown as an estimate; the app never computes earnings.
public struct Reward: Codable, Equatable, Sendable {
    public enum Basis: String, Sendable {
        case fixed, hourly, session, task, frame, clip, project, milestone
        case acceptedVideoHour = "accepted_video_hour", annotationUnit = "annotation_unit", qaUnit = "qa_unit"
    }

    public let currency: String
    public let grossMinor: Int64
    public let volumeMilli: Int64
    private let price_basis: String
    /// Nil for a basis this version does not know.
    public var basis: Basis? { Basis(rawValue: price_basis) }

    private enum CodingKeys: String, CodingKey { case currency, grossMinor = "gross_minor", volumeMilli = "volume_milli", price_basis }
}

public struct TaskCategory: Codable, Hashable, Sendable {
    public let slug: String
    public let labelEN: String
    public let labelID: String
    public func label(_ language: String) -> String { language == "id" ? labelID : labelEN }

    private enum CodingKeys: String, CodingKey { case slug, labelEN = "label_en", labelID = "label_id" }
}

public struct Reservation: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case held = "HELD", active = "ACTIVE", submitted = "SUBMITTED", closed = "CLOSED", expired = "EXPIRED"
        case released = "RELEASED_BY_USER", revoked = "REVOKED_BY_OPS"

        /// An unknown state never allows work.
        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .closed
        }
    }

    public let id: UUID
    public let deviceID: UUID
    public let state: State
    public let expiresAt: Date
    /// Until when the server takes a recording that started in time. Shown only; the server decides.
    public let acceptUntil: Date?

    private enum CodingKeys: String, CodingKey {
        case id, state, deviceID = "device_id", expiresAt = "expires_at", acceptUntil = "recording_accept_until"
    }

    /// Only a reservation without recordings can be released, from any phone of the contributor.
    public var canRelease: Bool { state == .held }

    public func isOpen(at now: Date) -> Bool { (state == .held || state == .active) && expiresAt > now }
}

public struct TaskSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let category: TaskCategory?
    public let mounting: [Mounting]
    public let minDurationMS: Int
    public let maxDurationMS: Int
    public let allowedCountries: [String]
    public let windowStart: Date
    public let windowEnd: Date
    public let slotsRemaining: Int
    public let reward: Reward
    public let reservation: Reservation?

    private enum CodingKeys: String, CodingKey {
        case id, title, category, mounting, reward, reservation
        case minDurationMS = "min_duration_ms", maxDurationMS = "max_duration_ms", allowedCountries = "allowed_countries"
        case windowStart = "window_start", windowEnd = "window_end", slotsRemaining = "slots_remaining"
    }

    /// The reservation this phone can work under now. A closed task has none, also when the phone is offline (FR-C-17).
    public func usableReservation(on device: UUID, at now: Date) -> Reservation? {
        guard windowEnd > now, let reservation, reservation.deviceID == device, reservation.isOpen(at: now) else { return nil }
        return reservation
    }
}

/// A published legal text for the contributor's country (OD-C5). The app never replaces a missing one.
public struct LegalDocument: Codable, Equatable, Sendable {
    public let id: UUID
    public let kind: String
    public let country: String
    public let locale: String
    public let version: String
    public let title: String

    private enum CodingKeys: String, CodingKey { case id, kind, country = "country_code", locale, version, title }
}

public struct CaptureTask: Codable, Equatable, Identifiable, Sendable {
    public struct RequiredObject: Codable, Equatable, Sendable {
        public let key: String
        public let label: LocalizedText
    }

    /// The bound procedure. Untrusted text: shown as plain text only.
    public struct Procedure: Codable, Equatable, Sendable {
        public let version: Int
        public let title: String
        public let body: String
    }

    public struct Consent: Codable, Equatable, Sendable {
        public let isAccepted: Bool
        public let document: LegalDocument?
        public let prohibitedScenes: LegalDocument?
        public let minimumAge: Int?

        private enum CodingKeys: String, CodingKey {
            case isAccepted = "accepted", document = "consent_document", prohibitedScenes = "prohibited_scenes_document"
            case minimumAge = "minimum_age"
        }
    }

    /// Why this contributor cannot reserve now. An unknown reason still means that they cannot.
    public enum IneligibleReason: String, Codable, Sendable {
        case identityNotVerified = "identity_not_verified", countryNotAllowed = "country_not_allowed", countryNotSet = "country_not_set"
        case workOrderNotActive = "work_order_not_active", specificationChanged = "specification_changed"
        case specificationIncompatible = "specification_incompatible", windowNotOpen = "window_not_open", unknown

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let summary: TaskSummary
    public let purpose: LocalizedText
    public let steps: [LocalizedText]
    public let requiredObjects: [RequiredObject]
    public let procedure: Procedure?
    public let consent: Consent
    public let acceptanceCriteria: [LocalizedText]
    public let bindingVersion: Int
    public let profileVersionID: UUID
    public let ineligibleReasons: [IneligibleReason]
    private let audio: String

    public var id: UUID { summary.id }
    /// Any value other than "off" counts as recorded, so audio is never a surprise.
    public var recordsAudio: Bool { audio != "off" }

    private enum CodingKeys: String, CodingKey {
        case purpose, steps, consent, audio, requiredObjects = "required_objects", procedure = "sop"
        case acceptanceCriteria = "acceptance_criteria", bindingVersion = "binding_version", profileVersionID = "profile_version_id"
        case ineligibleReasons = "ineligible_reasons"
    }

    public init(from decoder: any Decoder) throws {
        summary = try TaskSummary(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        purpose = try values.decode(LocalizedText.self, forKey: .purpose)
        steps = try values.decode([LocalizedText].self, forKey: .steps)
        requiredObjects = try values.decode([RequiredObject].self, forKey: .requiredObjects)
        procedure = try values.decodeIfPresent(Procedure.self, forKey: .procedure)
        consent = try values.decode(Consent.self, forKey: .consent)
        acceptanceCriteria = try values.decode([LocalizedText].self, forKey: .acceptanceCriteria)
        bindingVersion = try values.decode(Int.self, forKey: .bindingVersion)
        profileVersionID = try values.decode(UUID.self, forKey: .profileVersionID)
        ineligibleReasons = try values.decode([IneligibleReason].self, forKey: .ineligibleReasons)
        audio = try values.decode(String.self, forKey: .audio)
    }

    public func encode(to encoder: any Encoder) throws {
        try summary.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(purpose, forKey: .purpose)
        try values.encode(steps, forKey: .steps)
        try values.encode(requiredObjects, forKey: .requiredObjects)
        try values.encodeIfPresent(procedure, forKey: .procedure)
        try values.encode(consent, forKey: .consent)
        try values.encode(acceptanceCriteria, forKey: .acceptanceCriteria)
        try values.encode(bindingVersion, forKey: .bindingVersion)
        try values.encode(profileVersionID, forKey: .profileVersionID)
        try values.encode(ineligibleReasons, forKey: .ineligibleReasons)
        try values.encode(audio, forKey: .audio)
    }
}

extension CaptureAPI {
    private struct Page: Decodable, Sendable {
        let items: [TaskSummary]
        let nextCursor: String?
        private enum CodingKeys: String, CodingKey { case items, nextCursor = "next_cursor" }
    }

    private struct ConsentInput: Encodable {
        let binding_version: Int
        let consent_document_id: String
        let prohibited_scenes_document_id: String
        let minimum_age_confirmed = true
    }

    private struct LegalText: Decodable, Sendable {
        let id: UUID
        let body: String
    }

    func tasks() async throws(APIError) -> [TaskSummary] {
        var tasks: [TaskSummary] = []
        var cursor: String?
        repeat {
            let page: Page = try await send(.get, "capture/tasks", query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
            tasks += page.items
            cursor = page.nextCursor == cursor ? nil : page.nextCursor
        } while cursor != nil
        return tasks
    }

    /// - Parameter language: the language of the legal documents the task refers to.
    func task(_ id: UUID, language: String) async throws(APIError) -> CaptureTask {
        try await send(.get, "capture/tasks/\(id.wire)", query: [URLQueryItem(name: "locale", value: language)])
    }

    func reserve(_ task: UUID, key: String) async throws(APIError) -> Reservation {
        try await send(.post, "capture/tasks/\(task.wire)/reservations", idempotencyKey: key)
    }

    func release(_ reservation: UUID) async throws(APIError) {
        let _: Reservation = try await send(.post, "capture/reservations/\(reservation.wire)/release")
    }

    /// Sends exactly the versions the contributor saw.
    func consent(to task: CaptureTask, document: LegalDocument, prohibitedScenes: LegalDocument) async throws(APIError) -> CaptureTask {
        let input = ConsentInput(binding_version: task.bindingVersion, consent_document_id: document.id.wire,
                                 prohibited_scenes_document_id: prohibitedScenes.id.wire)
        return try await send(.post, "capture/tasks/\(task.id.wire)/consent", body: try? JSONEncoder().encode(input))
    }

    /// Nil when the published text is no longer the one the task refers to. A 404 means that none is published.
    func legalText(_ document: LegalDocument) async throws(APIError) -> String? {
        let text: LegalText = try await send(.get, "global/legal/\(document.kind)", query: [
            URLQueryItem(name: "country", value: document.country), URLQueryItem(name: "locale", value: document.locale),
        ])
        return text.id == document.id ? text.body : nil
    }

    func bundle(_ task: UUID) async throws(APIError) -> TaskBundleResponse { try await send(.get, "capture/tasks/\(task.wire)/bundle") }
}

/// What the contributor can do with a task now, in the order in which the reasons matter.
public enum TaskAvailability: Equatable, Sendable {
    case reservedHere(Reservation)
    case reservedOnOtherPhone(Reservation)
    case closed
    /// EgvoX ended the reservation.
    case stopped
    case notOpen(from: Date)
    case ineligible([CaptureTask.IneligibleReason])
    /// The country rules are not published (OD-C5), so a reservation could not lead to a recording.
    case rulesMissing(onlyAge: Bool)
    case full
    case available(previousExpired: Bool)
}

extension CaptureTask.Consent {
    /// Nil when everything that has to be agreed to is published.
    public var missing: TaskAvailability? {
        if document == nil || prohibitedScenes == nil { return .rulesMissing(onlyAge: false) }
        return minimumAge == nil ? .rulesMissing(onlyAge: true) : nil
    }
}

extension CaptureTask {
    public func availability(on device: UUID, at now: Date) -> TaskAvailability {
        guard summary.windowEnd > now else { return .closed }
        if let reservation = summary.reservation {
            if reservation.isOpen(at: now) { return reservation.deviceID == device ? .reservedHere(reservation) : .reservedOnOtherPhone(reservation) }
            if reservation.state == .revoked { return .stopped }
        }
        if summary.windowStart > now { return .notOpen(from: summary.windowStart) }
        if !ineligibleReasons.isEmpty { return .ineligible(ineligibleReasons) }
        if let missing = consent.missing { return missing }
        if summary.slotsRemaining < 1 { return .full }
        return .available(previousExpired: summary.reservation.map { [.held, .active, .expired].contains($0.state) } ?? false)
    }
}
