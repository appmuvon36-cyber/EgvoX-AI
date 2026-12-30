import Foundation
import Observation

/// Withdrawals from one region (FR-C-73). The server decides whether they are possible.
@MainActor
@Observable
public final class Withdrawal: Identifiable {
    public struct Answer: Equatable, Sendable {
        public let eligibility: PayoutEligibility
        /// The masked name of the account that receives the money. Nil without an account that may be used.
        public let destination: String?
        public let payouts: [Payout]
        let hasAccount: Bool

        public var canRequest: Bool { eligibility.isEligible && hasAccount && eligibility.range != nil }
    }

    public enum Message: Sendable { case requested, refused, changed }

    public nonisolated let region: String
    public nonisolated var id: String { region }
    public private(set) var answer: Answer?
    /// This account may not use the payout routes.
    public private(set) var isForbidden = false
    public private(set) var error: APIError?
    public private(set) var isWorking = false
    public private(set) var workError: APIError?
    public private(set) var message: Message?
    /// Kept when a request is refused, so that nothing typed is lost.
    public var typed = ""

    private var isLoading = false
    @ObservationIgnored private var attempt: (amount: Int64, key: String)?
    private let repository: EarningsRepository
    private let onError: (APIError) -> Void
    private let onChange: () -> Void

    init(region: String, repository: EarningsRepository, onError: @escaping (APIError) -> Void, onChange: @escaping () -> Void) {
        self.region = region
        self.repository = repository
        self.onError = onError
        self.onChange = onChange
    }

    /// Commands are offered only on data that the server has just confirmed.
    public var isReady: Bool { answer != nil && !isLoading && error == nil && !isWorking }

    public func refresh() async {
        guard !isLoading, !isWorking else { return }
        await load()
    }

    public func request(_ amount: Int64) async {
        await perform(done: .requested, refused: .refused) { () throws(APIError) in try await self.send(amount) }
    }

    /// A request without an answer is repeated with the same key, so the server carries it out once.
    private func send(_ amount: Int64) async throws(APIError) {
        let key = attempt?.amount == amount ? attempt!.key : UUID().wire
        attempt = (amount, key)
        do { try await repository.request(amount, from: region, key: key) } catch {
            if error.isDefinite { attempt = nil }
            throw error
        }
        attempt = nil
        typed = ""
    }

    public func cancel(_ payout: Payout) async {
        await perform(done: nil, refused: .changed) { () throws(APIError) in try await self.repository.cancel(payout.id, in: self.region) }
    }

    private func perform(done: Message?, refused: Message, _ command: () async throws(APIError) -> Void) async {
        guard isReady else { return }
        isWorking = true
        (message, workError) = (nil, nil)
        defer { isWorking = false }
        do {
            try await command()
            message = done
            onChange()
            await load()
        } catch {
            onError(error)
            // Refused because of what the server holds, not because of the request itself.
            let isConflict = error.status == 409 || error.status == 422
            if !isConflict { workError = error }
            guard error != .offline else { return }
            await load()
            guard isConflict, self.error == nil else { return }
            // A new reason in the answer explains the refusal by itself.
            if refused == .changed || answer?.canRequest == true { message = refused }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let eligibility = try await repository.eligibility(region)
            let account = try await repository.accounts(region).first { $0.status == "active" }
            answer = Answer(eligibility: eligibility, destination: account?.displayHint, payouts: try await repository.payouts(region), hasAccount: account != nil)
            (isForbidden, error) = (false, nil)
        } catch {
            guard !Task.isCancelled else { return }
            isForbidden = error.status == 403
            self.error = isForbidden ? nil : error
            onError(error)
        }
    }
}
