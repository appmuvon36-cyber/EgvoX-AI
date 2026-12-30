import Foundation
import Observation

/// Balances and history (FR-C-70 to 74), shared by Home and the earnings tab. Belongs to the signed-in account.
@MainActor
@Observable
public final class EarningsList {
    public private(set) var balances: [Balance]?
    public private(set) var history: [Earning] = []
    /// When the server sent what is shown.
    public private(set) var savedAt: Date?
    public private(set) var error: APIError?
    public private(set) var isLoadingMore = false
    public private(set) var moreError: APIError?

    private var nextCursor: String?
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// The server has answered since the app was opened.
    private var isFresh = false
    /// How many entries of `history` came with the last answer to `refresh`.
    @ObservationIgnored private var firstPage = 0
    private let repository: EarningsRepository
    private let now: () -> Date
    private let onError: (APIError) -> Void

    public init(repository: EarningsRepository, now: @escaping () -> Date = { Date() }, onError: @escaping (APIError) -> Void) {
        self.repository = repository
        self.now = now
        self.onError = onError
    }

    public var hasMore: Bool { nextCursor != nil }
    /// Money may only be moved while the server answers.
    public var canWithdraw: Bool { isFresh && error == nil }
    /// A server from before C11 does not know the route.
    public var isMissing: Bool { balances == nil && error?.status == 404 }

    /// Shows the saved copy first, then what the server says now. Two screens share one request, which goes on when one of them closes.
    public func refresh() async {
        let task = loading ?? Task {
            await load()
            loading = nil
        }
        loading = task
        await task.value
    }

    private func load() async {
        if balances == nil, let copy = await repository.saved() { show(copy.earnings, at: copy.savedAt) }
        do {
            show(try await repository.earnings(), at: now())
            (error, isFresh) = (nil, true)
        } catch {
            self.error = error
            onError(error)
        }
    }

    public func more() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        (isLoadingMore, moreError) = (true, nil)
        defer { isLoadingMore = false }
        do {
            let page = try await repository.page(after: cursor)
            // A refresh in the meantime may have started the list again.
            guard nextCursor == cursor else { return }
            let known = Set(history.map(\.id))
            history += page.items.filter { !known.contains($0.id) }
            nextCursor = page.nextCursor
        } catch {
            guard !Task.isCancelled else { return }
            moreError = error
            onError(error)
        }
    }

    public func withdrawal(from region: String) -> Withdrawal {
        Withdrawal(region: region, repository: repository, onError: onError, onChange: { [weak self] in Task { await self?.refresh() } })
    }

    private func show(_ earnings: Earnings, at date: Date) {
        let items = earnings.page.items
        // Older entries still follow the first page only when that page has not moved on. Their contents may have changed.
        if items.map(\.id) == history.prefix(firstPage).map(\.id), history.count > firstPage {
            history.replaceSubrange(..<firstPage, with: items)
        } else {
            (history, nextCursor, moreError) = (items, earnings.page.nextCursor, nil)
        }
        firstPage = items.count
        (balances, savedAt) = (earnings.balances, date)
    }
}
