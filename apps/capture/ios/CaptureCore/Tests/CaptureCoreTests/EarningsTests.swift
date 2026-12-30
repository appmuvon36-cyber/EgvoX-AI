import Foundation
import XCTest
@testable import CaptureCore

@MainActor
final class EarningsTests: XCTestCase {
    private static func id(_ number: Int) -> String { "00000000-0000-4000-8000-0000000002" + String(format: "%02d", number) }
    private static let summary = "GET capture/earnings/summary", history = "GET capture/earnings"
    private static let eligibility = "GET payments/indonesia/payouts/eligibility", accounts = "GET payments/indonesia/payout-accounts"
    private static let payouts = "GET payments/indonesia/payouts", request = "POST payments/indonesia/payouts"

    private let server = StubServer()
    private let cache = MemoryCache()

    private static func balances(available: Int = 15_000_000, withoutAmount: Int = 0) -> [String: Any] {
        let pending: [String: Any] = ["recordings": 2, "net_minor": 700, "recordings_without_amount": withoutAmount]
        let approved: [String: Any] = ["recordings": 0, "net_minor": 0, "recordings_without_amount": 0]
        return ["balances": [["region": "indonesia", "currency": "IDR", "pending": pending, "approved": approved, "available_minor": available,
                              "payout_in_progress_minor": 0, "paid_minor": 0] as [String: Any]]]
    }

    private static func entry(_ number: Int, _ values: [String: Any] = [:]) -> [String: Any] {
        ["id": id(number), "kind": "acceptance", "created_at": "2026-12-28T00:00:00.000Z", "work_order_id": id(90), "review_id": id(91), "dispute_id": NSNull(),
         "price_basis": "session", "units_milli": 1000, "direction": "release", "currency": "IDR", "gross_minor": 1000, "deductions_minor": 100,
         "net_minor": 900, "status": "released", "reason": NSNull(), "batch_files": 1,
         "recordings": [["id": id(92), "task_title": "Task", "state": "ACCEPTED"]]].merging(values) { $1 }
    }

    private static func page(_ numbers: [Int], next: String? = nil) throws -> HTTPResult {
        try json(200, ["items": numbers.map { entry($0) }, "next_cursor": next ?? NSNull() as Any])
    }

    private func read(_ values: [String: Any]) throws -> Earning {
        try ContractCoder.decoder.decode(Earning.self, from: JSONSerialization.data(withJSONObject: Self.entry(1, values)))
    }

    private func repository() async throws -> EarningsRepository {
        let configuration = try testConfiguration()
        let sessions = SessionManager(auth: AuthClient(configuration: configuration, transport: server), store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        let client = APIClient(configuration: configuration, sessions: sessions, transport: server, language: { "en" })
        return EarningsRepository(capture: CaptureAPI(api: client, deviceID: Fixture.device) { throw APIError.offline }, api: client, cache: cache)
    }

    private func open(_ repository: EarningsRepository? = nil) async throws -> EarningsList {
        let used = if let repository { repository } else { try await self.repository() }
        return EarningsList(repository: used, now: { referenceDate }, onError: { _ in })
    }

    // MARK: Reading

    func testEntriesKeepTheAnswerOfTheServer() throws {
        let known: [(String, Earning.Status)] = [("released", .released), ("reversed", .reversed), ("release_waiting", .waiting), ("not_payable", .notPayable), ("new", .unknown)]
        for (code, status) in known { XCTAssertEqual(try read(["status": code]).status, status) }
        let taken = try read(["direction": "reversal", "kind": "adjustment", "price_basis": "new", "reason": "new"])
        XCTAssertTrue(taken.isReversal && taken.hasAmount && taken.isAdjustment)
        XCTAssertNil(taken.basis)
        XCTAssertEqual(taken.reason, .other)
        let none = try read(["direction": "none", "reason": "batch_incomplete"])
        XCTAssertFalse(none.hasAmount)
        XCTAssertEqual(none.reason, .batchIncomplete)
        XCTAssertNil(try read([:]).reason)
    }

    func testIncompleteEstimateHasNoAmount() async throws {
        await server.answer(Self.summary, try json(200, Self.balances(withoutAmount: 1)), try json(200, Self.balances()))
        await server.answer(Self.history, try Self.page([]))
        let list = try await open()
        await list.refresh()
        XCTAssertNil(list.balances?.first?.pending.netMinor)
        await list.refresh()
        XCTAssertEqual(list.balances?.first?.pending.netMinor, 700)
    }

    func testOlderEntriesFollowUntilTheFirstPageMoves() async throws {
        await server.answer(Self.summary, try json(200, Self.balances()))
        await server.answer(Self.history, try Self.page([5, 4], next: "a"), try Self.page([4, 3]), try Self.page([5, 4], next: "b"), try Self.page([6, 5], next: "c"))
        let list = try await open()
        await list.refresh()
        XCTAssertTrue(list.hasMore)
        await list.more()
        let ids = { list.history.map { Int($0.id.uuidString.suffix(1))! } }
        XCTAssertEqual(ids(), [5, 4, 3])
        XCTAssertFalse(list.hasMore)
        await list.refresh()
        XCTAssertEqual(ids(), [5, 4, 3])
        XCTAssertFalse(list.hasMore)
        await list.refresh()
        XCTAssertEqual(ids(), [6, 5])
        XCTAssertTrue(list.hasMore)
        let queries = await server.calls(Self.history).map(\.query)
        XCTAssertEqual(queries, [nil, "cursor=a", nil, nil])
    }

    func testSavedBalanceIsShownOfflineWithoutWithdrawing() async throws {
        await server.answer(Self.summary, try json(200, Self.balances()), nil)
        await server.answer(Self.history, try Self.page([1]))
        let first = try await open()
        await first.refresh()
        XCTAssertTrue(first.canWithdraw)
        await first.refresh()
        XCTAssertFalse(first.canWithdraw, "Offline since")
        let second = try await open()
        await second.refresh()
        XCTAssertEqual(second.balances, first.balances)
        XCTAssertEqual(second.history.count, 1)
        XCTAssertNotNil(second.savedAt)
        XCTAssertEqual(second.error, .offline)
        XCTAssertFalse(second.canWithdraw)
    }

    func testServerWithoutEarningsAndClosedSession() async throws {
        let missing = try await open()
        await missing.refresh()
        XCTAssertTrue(missing.isMissing)

        await server.answer(Self.summary, try json(200, Self.balances()))
        await server.answer(Self.history, try Self.page([1]))
        let repository = try await repository()
        await repository.close()
        await (try await open(repository)).refresh()
        let copy = await repository.saved()
        XCTAssertNil(copy, "Nothing is saved after the session")
    }

    // MARK: Withdrawing

    private static func allowed(_ values: [String: Any] = [:]) throws -> HTTPResult {
        try json(200, ["currency": "IDR", "payable_minor": 15_000_050, "min_amount_minor": 1_000_000, "payout_hold_until": NSNull(), "eligible": true, "reason_code": NSNull(),
                       "reason": NSNull(), "notice": "English"].merging(values) { $1 })
    }

    private static func payout(_ status: String, _ values: [String: Any] = [:]) -> [String: Any] {
        ["id": id(50), "currency": "IDR", "amount_minor": 2_000_000, "status": status, "decided_reason": NSNull(), "created_at": "2026-12-28T01:02:03.456789+00:00",
         "paid_at": NSNull()].merging(values) { $1 }
    }

    private func withdrawal(_ eligibility: HTTPResult?..., payouts: [[String: Any]] = []) async throws -> Withdrawal {
        let answers = eligibility
        await server.set(Self.eligibility, answers)
        await server.answer(Self.accounts, try json(200, ["items": [["status": "active", "display_hint": "BCA ••••1234"]]]))
        await server.answer(Self.payouts, try json(200, ["items": payouts]))
        let withdrawal = try await open().withdrawal(from: "indonesia")
        await withdrawal.refresh()
        return withdrawal
    }

    func testLimitsAndReasonsComeFromTheServer() async throws {
        let open = try await withdrawal(try Self.allowed())
        XCTAssertEqual(open.answer?.eligibility.range, 1_000_000...15_000_000, "Whole rupiah")
        XCTAssertEqual(open.answer?.destination, "BCA ••••1234")
        XCTAssertEqual(open.answer?.canRequest, true)

        let hold = try await withdrawal(try Self.allowed(["eligible": false, "reason_code": "destination_cooling_off", "payout_hold_until": "2026-12-30T08:00:00+00:00"]))
        XCTAssertEqual(hold.answer?.eligibility.block, .coolingOff)
        XCTAssertEqual(hold.answer?.eligibility.holdUntil, UTCTimestamp.date(from: "2026-12-30T08:00:00.000Z"))
        XCTAssertEqual(hold.answer?.canRequest, false)

        let new = try await withdrawal(try Self.allowed(["eligible": false, "reason_code": "new", "payable_minor": 20]))
        XCTAssertNil(new.answer?.eligibility.block)
        XCTAssertNil(new.answer?.eligibility.range)

        let forbidden = try await withdrawal(try json(403, ["error": ["code": "forbidden"]]))
        XCTAssertTrue(forbidden.isForbidden)
        XCTAssertNil(forbidden.error)
    }

    func testUnansweredRequestIsRepeatedWithTheSameKey() async throws {
        let withdrawal = try await withdrawal(try Self.allowed())
        await server.answer(Self.request, nil, HTTPResult(status: 503), try json(422, ["error": ["code": "invalid"]]), try json(201, ["id": Self.id(50)]))
        withdrawal.typed = "20000"
        await withdrawal.request(2_000_000)
        XCTAssertEqual(withdrawal.workError, .offline)
        await withdrawal.request(2_000_000)
        XCTAssertNotNil(withdrawal.workError)
        await withdrawal.request(2_000_000)
        XCTAssertEqual(withdrawal.message, .refused)
        XCTAssertNil(withdrawal.workError)
        XCTAssertEqual(withdrawal.typed, "20000")
        await withdrawal.request(2_000_000)
        XCTAssertEqual(withdrawal.message, .requested)
        XCTAssertEqual(withdrawal.typed, "")
        let calls = await server.calls(Self.request)
        XCTAssertEqual(calls.map(\.body), Array(repeating: #"{"amount_minor":2000000}"#, count: 4))
        XCTAssertEqual(Set(calls.prefix(3).map(\.key)).count, 1)
        XCTAssertNotEqual(calls[2].key, calls[3].key, "A refusal ends the attempt")
    }

    func testRefusalWithANewReasonNeedsNoMessage() async throws {
        let withdrawal = try await withdrawal(try Self.allowed(), try Self.allowed(["eligible": false, "reason_code": "payout_open"]))
        await server.answer(Self.request, try json(409, ["error": ["code": "conflict"]]))
        await withdrawal.request(2_000_000)
        XCTAssertNil(withdrawal.message)
        XCTAssertNil(withdrawal.workError)
        XCTAssertEqual(withdrawal.answer?.eligibility.block, .payoutOpen)
    }

    func testOnlyAQueuedPayoutCanBeCancelled() async throws {
        let states = ["requested", "queued", "approved", "pending_provider", "paid", "rejected", "failed", "cancelled", "reversed", "new"]
        let withdrawal = try await withdrawal(try Self.allowed(), payouts: states.map { Self.payout($0, ["paid_at": "2026-12-28T01:02:03+00:00"]) })
        let payouts = try XCTUnwrap(withdrawal.answer?.payouts)
        XCTAssertEqual(payouts.filter(\.canCancel).map(\.status), [.queued])
        XCTAssertEqual(payouts.filter(\.isReturned).map(\.status), [.rejected, .failed, .cancelled, .reversed])
        XCTAssertEqual(payouts.last?.status, .unknown)
        XCTAssertEqual(payouts[0].createdAt, payouts[0].paidAt)

        await server.answer("POST payments/indonesia/payouts/\(Self.id(50))/cancel", try json(409, ["error": ["code": "conflict"]]))
        await withdrawal.cancel(payouts[1])
        XCTAssertEqual(withdrawal.message, .changed)
        XCTAssertNil(withdrawal.workError)
    }

    // MARK: Typed amounts

    private func rupiah(_ text: String) -> TypedAmount { TypedAmount(text, decimal: ",", isWhole: true) }
    private func dollars(_ text: String, _ decimal: Character = ".") -> TypedAmount { TypedAmount(text, decimal: decimal, isWhole: false) }

    func testTypedRupiahAreWhole() {
        for text in ["150000", "150.000", " 150 000 ", "150\u{202F}000", "١٥٠٠٠٠"] { XCTAssertEqual(rupiah(text), .minor(15_000_000), text) }
        XCTAssertEqual(rupiah("1.234.567"), .minor(123_456_700))
        for text in ["150000,5", "150.000,50", "1500.5", "150,000"] { XCTAssertEqual(rupiah(text), .notWhole, text) }
    }

    func testTypedDollarsTakeCents() {
        for text in ["12.50", "12,50", "12.5"] { XCTAssertEqual(dollars(text), .minor(1_250), text) }
        XCTAssertEqual(dollars("1,234.50"), .minor(123_450))
        XCTAssertEqual(dollars("1.234,50", ","), .minor(123_450))
        XCTAssertEqual(dollars("1.500", ","), .minor(150_000))
        XCTAssertEqual(dollars("1.500"), .notANumber)
    }

    func testEverythingElseIsNoAmount() {
        XCTAssertEqual(rupiah("  "), .empty)
        for text in ["-5", "abc", "1..5", "12.34.56", "1.5.", ",5", "1,2,3", "1.234.56", "½"] { XCTAssertEqual(dollars(text), .notANumber, text) }
        XCTAssertEqual(rupiah(String(repeating: "9", count: 40)), .minor(.max))
    }
}
