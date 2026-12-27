import XCTest
@testable import CaptureCore

final class SessionManagerTests: XCTestCase {
    private func manager(_ stored: Session?, _ handler: @escaping StubTransport.Handler) async throws
        -> (SessionManager, MemoryStore, StubTransport) {
        let transport = StubTransport(handler)
        let store = MemoryStore(stored)
        let auth = AuthClient(configuration: try testConfiguration(), transport: transport, now: { referenceDate })
        let manager = SessionManager(auth: auth, store: store, now: { referenceDate })
        try await manager.restore()
        return (manager, store, transport)
    }

    func testFreshTokenIsReusedWithoutNetwork() async throws {
        let (manager, _, transport) = try await manager(testSession()) { _, _ in HTTPResult(status: 500) }
        let token = try await manager.accessToken()
        XCTAssertEqual(token, "access-old")
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testConcurrentCallersShareOneRefresh() async throws {
        let (manager, store, transport) = try await manager(testSession(expiresIn: 10)) { _, _ in
            try await Task.sleep(for: .milliseconds(50))
            return try tokenResponse("new")
        }
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<20 { group.addTask { try await manager.accessToken() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        XCTAssertEqual(tokens, ["access-new"])
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(bodyObject(requests[0]), ["refresh_token": "refresh-old"])
        XCTAssertEqual(store.current?.refreshToken, "refresh-new", "The rotated token is persisted")
    }

    func testStaleRejectionDoesNotRefreshAgain() async throws {
        let (manager, _, transport) = try await manager(testSession("newer")) { _, _ in try tokenResponse("x") }
        let token = try await manager.accessToken(rejecting: "access-old")
        XCTAssertEqual(token, "access-newer")
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testRejectedRefreshSignsOut() async throws {
        let (manager, store, _) = try await manager(testSession(expiresIn: 0)) { _, _ in
            try json(400, ["error_code": "refresh_token_already_used"])
        }
        await assertThrows(AuthError.sessionExpired) { _ = try await manager.accessToken() }
        let state = await manager.state
        XCTAssertEqual(state, .signedOut)
        XCTAssertNil(store.current)
    }

    func testOfflineAndServerFaultsKeepSession() async throws {
        let (manager, store, _) = try await manager(testSession(expiresIn: 0)) { _, attempt in
            switch attempt {
            case 0: throw URLError(.notConnectedToInternet)
            case 1: return HTTPResult(status: 503)
            default: return try tokenResponse("new")
            }
        }
        await assertThrows(AuthError.offline) { _ = try await manager.accessToken() }
        await assertThrows(AuthError.server) { _ = try await manager.accessToken() }
        XCTAssertEqual(store.current, testSession(expiresIn: 0))
        let token = try await manager.accessToken()
        XCTAssertEqual(token, "access-new")
    }

    func testSignOutDuringRefreshIsNotUndone() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let (manager, store, _) = try await manager(testSession(expiresIn: 0)) { request, _ in
            guard request.url?.path.hasSuffix("/token") == true else { return HTTPResult(status: 204) }
            started.continuation.finish()
            for await _ in gate.stream {}
            return try tokenResponse("new")
        }
        let refresh = Task { try await manager.accessToken() }
        for await _ in started.stream {}
        await manager.signOut()
        gate.continuation.finish()

        await assertThrows(AuthError.sessionExpired) { _ = try await refresh.value }
        let state = await manager.state
        XCTAssertEqual(state, .signedOut)
        XCTAssertNil(store.current)
    }

    func testSignOutIsLocalScopedAndWorksOffline() async throws {
        let (manager, store, transport) = try await manager(testSession()) { _, _ in throw URLError(.notConnectedToInternet) }
        await manager.signOut()
        XCTAssertNil(store.current)
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.url?.absoluteString, "https://auth.example.invalid/auth/v1/logout?scope=local")
    }

    func testUnstorableRotationEndsSession() async throws {
        let (manager, store, _) = try await manager(testSession(expiresIn: 0)) { _, _ in try tokenResponse("new") }
        store.failSaves()
        await assertThrows(AuthError.sessionExpired) { _ = try await manager.accessToken() }
        let state = await manager.state
        XCTAssertEqual(state, .signedOut)
    }

    func testFirstFactorIsNeverPersisted() async throws {
        let factor = ["id": "0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11", "factor_type": "totp", "status": "verified"]
        let (manager, store, _) = try await manager(nil) { _, _ in try tokenResponse("aal1", factors: [factor]) }
        let challenge = try await manager.signIn(email: "a@example.invalid", password: "x")
        XCTAssertNotNil(challenge)
        XCTAssertNil(store.current)
        let state = await manager.state
        XCTAssertEqual(state, .signedOut)
    }

    func testStatesStartWithCurrentAndFollowChanges() async throws {
        let (manager, _, _) = try await manager(testSession()) { _, _ in HTTPResult(status: 204) }
        var states = await manager.states().makeAsyncIterator()
        let first = await states.next()
        XCTAssertEqual(first, .signedIn(userID: "user-1", email: "a@example.invalid"))
        await manager.signOut()
        let second = await states.next()
        XCTAssertEqual(second, .signedOut)
    }
}
