import Foundation

/// One recording with its place in human QA (FR-C-65). Everything here is what the server says; the app decides nothing.
/// Results of automatic checks are not read, also when an answer carries them.
public struct RecordingDetail: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let taskID: UUID
    public let taskTitle: String?
    public let workOrderID: UUID
    public let reservationID: UUID
    public let state: String
    public let isVerified: Bool
    public let mediaFileID: UUID?
    public let reasonCodes: [String]
    public let createdAt: Date
    public let qa: QA

    private enum CodingKeys: String, CodingKey {
        case id, state, qa, taskID = "task_id", taskTitle = "task_title", workOrderID = "work_order_id", reservationID = "reservation_id"
        case isVerified = "sha256_verified", mediaFileID = "media_file_id", reasonCodes = "reason_codes", createdAt = "created_at"
    }

    public struct QA: Codable, Equatable, Sendable {
        public let canSubmit: Bool
        public let review: Review?
        public let decision: Decision?
        public let dispute: Dispute?
        let revisionsUsed: Int
        let revisionLimit: Int?
        /// Until when the slot takes another recording. Nil when it does not.
        public let recordAgainUntil: Date?

        private enum CodingKeys: String, CodingKey {
            case review, decision, dispute, canSubmit = "can_submit", revisionsUsed = "revisions_used", revisionLimit = "revision_limit"
            case recordAgainUntil = "record_again_until"
        }

        /// Only while another recording is possible and the Work Order sets a limit.
        public var revisionsLeft: Int? {
            guard recordAgainUntil != nil, let revisionLimit else { return nil }
            return max(0, revisionLimit - revisionsUsed)
        }

        /// What a dispute about this decision is called. Nil while none can be opened.
        public var disputeCategory: String? {
            guard review?.status == "finalized", dispute?.isOpen != true else { return nil }
            return switch decision?.outcome {
            case .rework: "rework_request"
            case .rejected: "rejection"
            default: nil
            }
        }
    }

    public struct Review: Codable, Equatable, Sendable {
        public let id: UUID
        let itemID: UUID
        let status: String
        public let submittedAt: Date
        public let dueAt: Date

        public var isInReview: Bool { status == "in_review" }

        private enum CodingKeys: String, CodingKey { case id, status, itemID = "item_id", submittedAt = "submitted_at", dueAt = "due_at" }
    }

    public struct Decision: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            case accepted, rework, rejected, unknown

            public init(from decoder: any Decoder) throws {
                self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
            }
        }

        public let outcome: Outcome
        public let reasonCodes: [String]
        public let notes: String?
        public let evidence: [Evidence]
        public let decidedAt: Date

        private enum CodingKeys: String, CodingKey { case notes, evidence, outcome = "decision", reasonCodes = "reason_codes", decidedAt = "decided_at" }
    }

    public struct Evidence: Codable, Equatable, Sendable {
        /// The place in the video in milliseconds. Nil when the whole recording is meant.
        public let position: Int?
        public let note: String

        private enum CodingKeys: String, CodingKey { case note, position = "at_ms" }
    }

    public struct Dispute: Codable, Equatable, Sendable {
        let status: String
        public let includesRecording: Bool

        public var isOpen: Bool { status != "resolved" && status != "withdrawn" }
        /// Someone waits for an answer, which only the website can give.
        public var needsReply: Bool { includesRecording && (status == "evidence_requested" || status == "decision_proposed") }

        private enum CodingKeys: String, CodingKey { case status, includesRecording = "includes_recording" }
    }

    /// It can still be taken back.
    public var canWithdraw: Bool { qa.review?.status == "submitted" && qa.decision == nil }

    /// The codes to explain. An accepted recording has none.
    public var reasons: [String] { qa.decision.map { $0.outcome == .accepted ? [] : $0.reasonCodes } ?? reasonCodes }
}

/// The steps that a contributor sees (CAPTURE_SCREEN_STATES.md §5.1).
public struct ReviewStep: Equatable, Sendable {
    public enum Kind: CaseIterable, Sendable { case validation, processing, qa, result }
    public enum State: Equatable, Sendable {
        /// The time only when the server has named it.
        case done(Date?)
        case active
        /// Waits for the contributor to send the recording to QA.
        case ready
        case waiting
        /// Did not finish. EgvoX tries again.
        case failed
    }

    public let kind: Kind
    public let state: State
}

extension RecordingDetail {
    private static let ended: Set<String> = ["ACCEPTED", "REVISION_REQUIRED", "REJECTED", "POLICY_BLOCKED", "DISCARDED_BY_USER"]

    /// A recording that ended has only the steps that were done, because the others will not come.
    public var timeline: [ReviewStep] {
        let checked: ReviewStep.State = isVerified ? .done(nil) : .waiting
        let states: [ReviewStep.State]
        if let decision = qa.decision {
            states = [.done(nil), .done(nil), .done(nil), .done(decision.decidedAt)]
        } else if qa.review != nil || state == "QA_PENDING" || state == "REVIEW_REQUIRED" {
            states = [.done(nil), .done(nil), .active, .waiting]
        } else if qa.canSubmit {
            states = [.done(nil), .done(nil), .ready, .waiting]
        } else if state == "PROCESSING_FAILED" {
            states = [checked, .failed, .waiting, .waiting]
        } else if Self.ended.contains(state) {
            states = [checked, .waiting, .waiting, .done(nil)]
        } else {
            states = isVerified ? [.done(nil), .active, .waiting, .waiting] : [.active, .waiting, .waiting, .waiting]
        }
        let steps = zip(ReviewStep.Kind.allCases, states).map { ReviewStep(kind: $0, state: $1) }
        guard case .done = states[3] else { return steps }
        return steps.filter { $0.state != .waiting }
    }
}

/// The server's words for a code.
public struct ReasonCode: Codable, Equatable, Sendable {
    /// Set by a dispute instead of a reviewer. It is not in the server's list.
    public static let dispute = "dispute_decision"

    let code: String
    private let labelEN: String
    private let labelID: String

    public var label: LocalizedText { LocalizedText(en: labelEN, id: labelID) }

    private enum CodingKeys: String, CodingKey { case code, labelEN = "label_en", labelID = "label_id" }
}

/// What can be sent to QA together: recordings of this app from one Work Order, and where they may go.
public struct ReviewBatch: Equatable, Sendable {
    public struct Milestone: Decodable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let sequence: Int
        public let title: String
        let status: String
    }

    public struct Item: Equatable, Identifiable, Sendable {
        /// Of the media file.
        public let id: UUID
        public let taskTitle: String?
        public let recordedAt: Date
        public let durationMS: Int?
    }

    /// The most files that one batch takes.
    static let limit = 200

    public let milestones: [Milestone]
    public let items: [Item]
    /// The price is for a milestone, which is released when every file of its batch is accepted. Otherwise each recording is a
    /// batch of its own, so that each has its own ledger entry (FR-C-71).
    let isSentTogether: Bool
}
