import Foundation

/// What one region of the account's wallet holds. Every amount is the server's; the app adds nothing up.
public struct Balance: Codable, Equatable, Identifiable, Sendable {
    /// An expectation about recordings of Capture that are not credited yet.
    public struct Estimate: Codable, Equatable, Sendable {
        public let recordings: Int
        private let net_minor: Int64
        /// Recordings that the server could not price.
        public let withoutAmount: Int
        /// Nil when recordings are missing from it, because it would look like a total.
        public var netMinor: Int64? { withoutAmount == 0 ? net_minor : nil }

        private enum CodingKeys: String, CodingKey { case recordings, net_minor, withoutAmount = "recordings_without_amount" }
    }

    /// Also names the region in the payment routes.
    public let region: String
    public let currency: String
    /// Capture only: no decision yet.
    public let pending: Estimate
    /// Capture only: accepted, but not credited yet.
    public let approved: Estimate
    /// The whole EgvoX account, like the two below. Less than zero after a correction.
    public let availableMinor: Int64
    public let payoutInProgressMinor: Int64
    public let paidMinor: Int64

    public var id: String { region }

    private enum CodingKeys: String, CodingKey {
        case region, currency, pending, approved, availableMinor = "available_minor", payoutInProgressMinor = "payout_in_progress_minor", paidMinor = "paid_minor"
    }
}

/// One closed QA batch or the outcome of a dispute, with at most one entry in the ledger however many recordings it has.
public struct Earning: Codable, Equatable, Identifiable, Sendable {
    public struct Recording: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let taskTitle: String
        public let state: String

        private enum CodingKeys: String, CodingKey { case id, taskTitle = "task_title", state }
    }

    public enum Status: Sendable { case released, reversed, waiting, notPayable, unknown }

    public enum Reason: String, Sendable {
        case releaseWaiting = "release_waiting", adjustmentByFinance = "adjustment_by_finance", batchIncomplete = "batch_incomplete"
        case milestoneReleased = "milestone_released", nothingAccepted = "nothing_accepted", milestoneLimit = "milestone_limit"
        case noAmountChange = "no_amount_change", other
    }

    public let id: UUID
    public let createdAt: Date
    public let unitsMilli: Int64
    public let currency: String
    /// Never negative, like the two below; `isReversal` says that they were taken back.
    public let grossMinor: Int64
    public let deductionsMinor: Int64
    public let netMinor: Int64
    /// All files that were sent together, those of the Marketplace included.
    public let batchFiles: Int
    public let recordings: [Recording]
    private let kind: String, direction: String, price_basis: String, state: String
    private let reasonCode: String?

    public var isAdjustment: Bool { kind == "adjustment" }
    public var isReversal: Bool { direction == "reversal" }
    public var hasAmount: Bool { direction != "none" }
    /// Nil for a basis this version does not know.
    public var basis: Reward.Basis? { Reward.Basis(rawValue: price_basis) }
    public var reason: Reason? { reasonCode.map { Reason(rawValue: $0) ?? .other } }

    public var status: Status {
        switch state {
        case "released": .released
        case "reversed": .reversed
        case "release_waiting": .waiting
        case "not_payable": .notPayable
        default: .unknown
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt = "created_at", unitsMilli = "units_milli", currency, grossMinor = "gross_minor", deductionsMinor = "deductions_minor"
        case netMinor = "net_minor", batchFiles = "batch_files", recordings, kind, direction, price_basis, state = "status", reasonCode = "reason"
    }
}

struct EarningPage: Codable, Equatable, Sendable {
    let items: [Earning]
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey { case items, nextCursor = "next_cursor" }
}

/// The balances and the newest entries, received together.
struct Earnings: Codable, Equatable, Sendable {
    let balances: [Balance]
    let page: EarningPage
}
