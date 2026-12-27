import Foundation

/// Owns the session: loads it, rotates it, and ends it. All token access goes through this actor, so concurrent callers
/// share one refresh and a rotated refresh token is never used twice.
public actor SessionManager {
    public enum State: Equatable, Sendable {
        case signedOut
        case signedIn(userID: String, email: String)
    }

    private let auth: AuthClient
    private let store: any SessionStore
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval

    private var session: Session?
    private var refreshing: (id: UUID, task: Task<Result<Session, AuthError>, Never>)?
    private var observers: [UUID: AsyncStream<State>.Continuation] = [:]

    public init(auth: AuthClient, store: any SessionStore, refreshLeeway: TimeInterval = 60,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.auth = auth
        self.store = store
        self.refreshLeeway = refreshLeeway
        self.now = now
    }

    public var state: State {
        session.map { .signedIn(userID: $0.userID, email: $0.email) } ?? .signedOut
    }

    /// Emits the current state, then every change. Nothing is dropped, so a sign-out between two accounts is always seen.
    public func states() -> AsyncStream<State> {
        let (stream, continuation) = AsyncStream<State>.makeStream()
        let id = UUID()
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        continuation.yield(state)
        return stream
    }

    public func restore() throws {
        session = try store.load()
        publish()
    }

    /// Returns a challenge when the account needs a second factor; nothing is stored until it is completed.
    public func signIn(email: String, password: String) async throws -> MFAChallenge? {
        switch try await auth.signIn(email: email, password: password) {
        case .signedIn(let session):
            try adopt(session)
            return nil
        case .mfaRequired(let challenge):
            return challenge
        }
    }

    public func completeSignIn(_ challenge: MFAChallenge, code: String) async throws {
        try adopt(try await auth.verify(challenge, code: code))
    }

    /// Always ends the local session, even offline. The server call is best effort.
    public func signOut() async {
        guard let ending = session else { return }
        end()
        try? await auth.signOut(ending)
    }

    /// A token valid for at least the leeway, refreshing when needed. Pass the rejected token to force one refresh after a
    /// 401; if another caller already rotated it, the newer token is returned without a second refresh.
    public func accessToken(rejecting rejected: String? = nil) async throws(AuthError) -> String {
        guard let current = session else { throw .sessionExpired }
        let isFresh = current.expiresAt.timeIntervalSince(now()) > refreshLeeway
        if isFresh, current.accessToken != rejected { return current.accessToken }
        return try await refresh(current).accessToken
    }

    /// Ends the session if `token` is still the current one: the server refused it after a refresh.
    public func invalidate(token: String) {
        if session?.accessToken == token { end() }
    }

    private func refresh(_ current: Session) async throws(AuthError) -> Session {
        let id: UUID
        let task: Task<Result<Session, AuthError>, Never>
        if let refreshing {
            (id, task) = refreshing
        } else {
            id = UUID()
            task = Task { [auth] in
                do throws(AuthError) { return .success(try await auth.refresh(current)) } catch { return .failure(error) }
            }
            refreshing = (id, task)
        }
        let result = await task.value

        if refreshing?.id == id {
            // First caller back. It stays the owner only if nobody signed out or in while the request was running.
            refreshing = nil
            switch result {
            case .success(let next):
                do { try adopt(next) } catch {
                    // The old refresh token is spent, so a rotation that cannot be stored is a lost session.
                    end()
                    throw .sessionExpired
                }
            case .failure(.sessionExpired): end()
            case .failure: break // Offline or a server fault: keep the session and let the caller retry.
            }
        }
        if case .failure(let error) = result { throw error }
        guard let session, case .success(let next) = result, session.userID == next.userID else { throw .sessionExpired }
        return session
    }

    private func adopt(_ next: Session) throws {
        try store.save(next)
        refreshing = nil
        session = next
        publish()
    }

    private func end() {
        refreshing = nil
        session = nil
        try? store.clear()
        publish()
    }

    private func publish() {
        for observer in observers.values { observer.yield(state) }
    }

    private func removeObserver(_ id: UUID) { observers[id] = nil }
}
