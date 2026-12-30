import Foundation

/// Earnings are only read here. Withdrawals use the payout routes of the Marketplace, so there is one way to move money.
/// The last balances are saved for reading; nothing about a withdrawal is saved or waits here.
public actor EarningsRepository {
    private let capture: CaptureAPI
    private let api: APIClient
    private let cache: any CaptureCache
    private var isClosed = false

    public init(capture: CaptureAPI, api: APIClient, cache: any CaptureCache) {
        self.capture = capture
        self.api = api
        self.cache = cache
    }

    /// Called at the end of the session. Nothing is saved afterwards.
    public func close() { isClosed = true }

    private static let key = "earnings"

    func saved() async -> (earnings: Earnings, savedAt: Date)? {
        guard let copy = try? await cache.cached(Self.key), let earnings = try? ContractCoder.decoder.decode(Earnings.self, from: copy.data) else { return nil }
        return (earnings, copy.savedAt)
    }

    func earnings() async throws(APIError) -> Earnings {
        struct Summary: Decodable { let balances: [Balance] }
        let summary: Summary = try await capture.send(.get, "capture/earnings/summary")
        let earnings = Earnings(balances: summary.balances, page: try await page(after: nil))
        if !isClosed, let data = try? ContractCoder.encoder.encode(earnings) { try? await cache.cache(data, for: Self.key) }
        return earnings
    }

    func page(after cursor: String?) async throws(APIError) -> EarningPage {
        try await capture.send(.get, "capture/earnings", query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
    }

    // MARK: Withdrawals

    private struct List<Item: Decodable>: Decodable { let items: [Item] }

    func eligibility(_ region: String) async throws(APIError) -> PayoutEligibility {
        try await api.send(APIRequest(.get, "payments/\(region)/payouts/eligibility"))
    }

    func accounts(_ region: String) async throws(APIError) -> [PayoutAccount] {
        let list: List<PayoutAccount> = try await api.send(APIRequest(.get, "payments/\(region)/payout-accounts"))
        return list.items
    }

    /// The latest hundred, newest first.
    func payouts(_ region: String) async throws(APIError) -> [Payout] {
        let list: List<Payout> = try await api.send(APIRequest(.get, "payments/\(region)/payouts"))
        return list.items
    }

    func request(_ amountMinor: Int64, from region: String, key: String) async throws(APIError) {
        let body = Data("{\"amount_minor\":\(amountMinor)}".utf8)
        try await api.send(APIRequest(.post, "payments/\(region)/payouts", body: body, idempotencyKey: key))
    }

    func cancel(_ payout: UUID, in region: String) async throws(APIError) {
        try await api.send(APIRequest(.post, "payments/\(region)/payouts/\(payout.wire)/cancel"))
    }
}
