import Foundation

/// Synthetic wallet of one contributor. No amount here is a rate or a minimum of EgvoX.
enum EarningsFixture {
    static let summaryRoute = "GET /api/v1/capture/earnings/summary"
    static let historyRoute = "GET /api/v1/capture/earnings"
    static let eligibilityRoute = "GET /api/v1/payments/indonesia/payouts/eligibility"
    static let accountsRoute = "GET /api/v1/payments/indonesia/payout-accounts"
    static let payoutsRoute = "GET /api/v1/payments/indonesia/payouts"
    static let requestRoute = "POST /api/v1/payments/indonesia/payouts"
    static let cancelRoute = "POST /api/v1/payments/indonesia/payouts/\(payout)/cancel"
    private static let payout = "00000000-0000-4000-8000-0000000000f1"

    static var accounts: String { TaskFixture.text(["items": [["status": "active", "display_hint": "TEST ••••0000"]]]) }

    static func summary(available: Int = 7_700_000, inProgress: Int = 0) -> String {
        let pending: [String: Any] = ["recordings": 2, "net_minor": 440_000, "recordings_without_amount": 0]
        let approved: [String: Any] = ["recordings": 3, "net_minor": 550_000, "recordings_without_amount": 1]
        let balance: [String: Any] = ["region": "indonesia", "currency": "IDR", "pending": pending, "approved": approved, "available_minor": available,
                                      "payout_in_progress_minor": inProgress, "paid_minor": 990_000]
        return TaskFixture.text(["balances": [balance]])
    }

    static var history: String {
        let recording: [String: Any] = ["id": QAFixture.id, "task_title": TaskFixture.title, "state": "ACCEPTED"]
        let released = entry("00000000-0000-4000-8000-0000000000f2", [recording])
        var refused = entry("00000000-0000-4000-8000-0000000000f3", [recording, recording.merging(["id": QAFixture.other]) { $1 }])
        refused.merge(["direction": "none", "units_milli": 0, "gross_minor": 0, "deductions_minor": 0, "net_minor": 0, "status": "not_payable", "reason": "batch_incomplete"]) { $1 }
        return TaskFixture.text(["items": [released, refused], "next_cursor": NSNull()])
    }

    static func eligibility(reason: String? = nil) -> String {
        TaskFixture.text(["currency": "IDR", "payable_minor": 7_700_000, "min_amount_minor": 1_100_000, "payout_hold_until": NSNull(), "eligible": reason == nil,
                          "reason_code": reason ?? NSNull() as Any])
    }

    static func payouts(_ status: String?) -> String {
        let made: [[String: Any]] = status.map {
            [["id": payout, "currency": "IDR", "amount_minor": 2_200_000, "status": $0, "decided_reason": NSNull(), "created_at": "2026-12-28T01:02:03.456789+00:00", "paid_at": NSNull()]]
        } ?? []
        return TaskFixture.text(["items": made])
    }

    private static func entry(_ id: String, _ recordings: [[String: Any]]) -> [String: Any] {
        ["id": id, "kind": "acceptance", "created_at": TaskFixture.time(-3600), "price_basis": "clip", "units_milli": 1000, "direction": "release", "currency": "IDR",
         "gross_minor": 120_000, "deductions_minor": 10_000, "net_minor": 110_000, "status": "released", "reason": NSNull(), "batch_files": recordings.count,
         "recordings": recordings]
    }
}
