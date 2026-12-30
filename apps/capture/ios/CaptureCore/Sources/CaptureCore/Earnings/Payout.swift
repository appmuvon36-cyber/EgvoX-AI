import Foundation

/// Whether money can be withdrawn now, and if not, why.
public struct PayoutEligibility: Decodable, Equatable, Sendable {
    public enum Block: String, Sendable {
        case nothingPayable = "nothing_payable", accountMissing = "payout_account_missing", coolingOff = "destination_cooling_off"
        case payoutOpen = "payout_open", belowMinimum = "below_minimum"
    }

    public let currency: String
    public let payableMinor: Int64
    public let minimumMinor: Int64?
    public let holdUntil: Date?
    public let isEligible: Bool
    /// Nil for a reason that this version does not know.
    public let block: Block?

    /// Every currency is kept in hundredths, but rupiah are only paid out whole.
    public var isWhole: Bool { currency == "IDR" }
    /// What may be asked for. Nil when even the smallest amount is too much.
    public var range: ClosedRange<Int64>? {
        let step: Int64 = isWhole ? 100 : 1
        let lowest = max(minimumMinor ?? 0, step), highest = payableMinor - payableMinor % step
        return lowest <= highest ? lowest...highest : nil
    }

    private enum CodingKeys: String, CodingKey {
        case currency, payableMinor = "payable_minor", minimumMinor = "min_amount_minor", holdUntil = "payout_hold_until", isEligible = "eligible", block = "reason_code"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        currency = try values.decode(String.self, forKey: .currency)
        payableMinor = try values.decode(Int64.self, forKey: .payableMinor)
        minimumMinor = try values.decodeIfPresent(Int64.self, forKey: .minimumMinor)
        holdUntil = try values.decodeIfPresent(OffsetTime.self, forKey: .holdUntil)?.date
        isEligible = try values.decode(Bool.self, forKey: .isEligible)
        block = try values.decodeIfPresent(String.self, forKey: .block).flatMap(Block.init)
    }
}

/// Where money goes. Accounts are added and changed on the web only.
struct PayoutAccount: Decodable, Sendable {
    let status: String
    /// Masked by the server.
    let displayHint: String?

    private enum CodingKeys: String, CodingKey { case status, displayHint = "display_hint" }
}

public struct Payout: Decodable, Equatable, Identifiable, Sendable {
    public enum Status: String, Sendable {
        case requested, queued, approved, pendingProvider = "pending_provider", paid, rejected, failed, cancelled, reversed, unknown
    }

    public let id: UUID
    public let currency: String
    public let amountMinor: Int64
    public let status: Status
    /// Written by a person of EgvoX finance.
    public let decidedReason: String?
    public let createdAt: Date
    public let paidAt: Date?

    public var canCancel: Bool { status == .queued }
    /// The ledger gave the amount back.
    public var isReturned: Bool { [.rejected, .failed, .cancelled, .reversed].contains(status) }

    private enum CodingKeys: String, CodingKey {
        case id, currency, amountMinor = "amount_minor", status, decidedReason = "decided_reason", createdAt = "created_at", paidAt = "paid_at"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        currency = try values.decode(String.self, forKey: .currency)
        amountMinor = try values.decode(Int64.self, forKey: .amountMinor)
        status = Status(rawValue: try values.decode(String.self, forKey: .status)) ?? .unknown
        decidedReason = try values.decodeIfPresent(String.self, forKey: .decidedReason)
        createdAt = try values.decode(OffsetTime.self, forKey: .createdAt).date
        paidAt = try values.decodeIfPresent(OffsetTime.self, forKey: .paidAt)?.date
    }
}

/// The payment routes are older than the Capture contract. They write an offset, and microseconds only when there are any.
struct OffsetTime: Decodable {
    let date: Date

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: text.replacing(/\.\d+/, with: "")) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a time with an offset")
        }
        self.date = date
    }
}

/// An amount of money as a person types it, in hundredths.
public enum TypedAmount: Equatable, Sendable {
    case empty, notANumber
    /// The currency is only paid in whole units.
    case notWhole
    /// Numbers that are too large become the largest one, which no balance reaches.
    case minor(Int64)

    /// `decimal` is the decimal separator of the person's language. A separator followed by three digits groups thousands, unless it is
    /// the decimal separator. Keyboards do not always offer the right one, so any other last separator counts as decimal.
    public init(_ text: String, decimal: Character, isWhole: Bool) {
        var typed: [Character] = []
        for character in text where !character.isWhitespace {
            if character == "." || character == "," { typed.append(character) } else if let digit = character.wholeNumberValue, digit < 10 {
                typed.append(Character(String(digit)))
            } else {
                self = .notANumber
                return
            }
        }
        guard let first = typed.first, let end = typed.last else {
            self = .empty
            return
        }
        self = first.isNumber && end.isNumber ? Self.read(typed, decimal, isWhole) : .notANumber
    }

    private static func read(_ typed: [Character], _ decimal: Character, _ isWhole: Bool) -> TypedAmount {
        var whole = typed[...], cents: ArraySlice<Character> = []
        if let last = typed.lastIndex(where: { !$0.isNumber }) {
            let mark = typed[last], after = typed.count - last - 1
            if mark == decimal || after != 3, typed.count(where: { $0 == mark }) == 1 {
                (whole, cents) = (typed[..<last], typed[(last + 1)...])
            }
        }
        let groups = whole.split(omittingEmptySubsequences: false) { !$0.isNumber }
        if groups.count > 1 {
            let isGrouped = Set(whole.filter { !$0.isNumber }).count == 1 && (1...3).contains(groups[0].count) && groups.dropFirst().allSatisfy { $0.count == 3 }
            guard isGrouped else { return .notANumber }
        }
        if !cents.isEmpty, isWhole { return .notWhole }
        guard cents.count <= 2 else { return .notANumber }
        let digits = String(whole.filter(\.isNumber)) + String(cents) + String(repeating: "0", count: 2 - cents.count)
        return .minor(Int64(digits) ?? .max)
    }
}
