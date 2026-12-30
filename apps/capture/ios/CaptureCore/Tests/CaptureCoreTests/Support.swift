import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CaptureCore

/// Scripted transport. Each request is recorded and answered by the handler.
actor StubTransport: HTTPTransport {
    typealias Handler = @Sendable (URLRequest, Int) async throws -> HTTPResult
    private(set) var requests: [URLRequest] = []
    private let handler: Handler

    init(_ handler: @escaping Handler) { self.handler = handler }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests.append(request)
        return try await handler(request, requests.count - 1)
    }

    func count(pathSuffix: String) -> Int { requests.filter { $0.url?.path.hasSuffix(pathSuffix) == true }.count }
}

/// Answers by "METHOD path" below /api/v1. Each list is used up to its last answer, which then stays.
actor StubServer: HTTPTransport {
    struct Call { let route: String, query: String?, key: String?, body: String }

    private var answers: [String: [HTTPResult?]] = [:]
    private(set) var calls: [Call] = []

    /// Nil is a lost connection.
    func answer(_ route: String, _ results: HTTPResult?...) { answers[route] = results }
    func set(_ route: String, _ results: [HTTPResult?]) { answers[route] = results }
    func calls(_ route: String) -> [Call] { calls.filter { $0.route == route } }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let route = (request.httpMethod ?? "") + " " + request.url!.path.replacingOccurrences(of: "/api/v1/", with: "")
        calls.append(Call(route: route, query: request.url!.query(), key: request.value(forHTTPHeaderField: "Idempotency-Key"),
                          body: String(decoding: request.httpBody ?? Data(), as: UTF8.self)))
        guard let left = answers[route], let next = left.first else { return HTTPResult(status: 404) }
        if left.count > 1 { answers[route] = Array(left.dropFirst()) }
        guard let next else { throw URLError(.notConnectedToInternet) }
        return next
    }
}

final class MemoryStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Session?
    private var failsOnSave = false

    init(_ value: Session? = nil) { self.value = value }

    var current: Session? { lock.withLock { value } }
    func failSaves() { lock.withLock { failsOnSave = true } }

    func load() throws -> Session? { current }
    func save(_ session: Session) throws {
        try lock.withLock {
            if failsOnSave { throw CocoaError(.fileWriteUnknown) }
            value = session
        }
    }
    func clear() throws { lock.withLock { value = nil } }
}

let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)

func testConfiguration() throws -> AppConfiguration {
    try AppConfiguration(values: [
        "EGVOX_API_URL": "https://api.example.invalid",
        "EGVOX_SUPABASE_URL": "https://auth.example.invalid",
        "EGVOX_SUPABASE_PUBLISHABLE_KEY": "test-publishable",
        "EGVOX_WEB_URL": "https://web.example.invalid",
    ])
}

func testSession(_ name: String = "old", expiresIn: TimeInterval = 3600, user: String = "user-1") -> Session {
    Session(accessToken: "access-\(name)", refreshToken: "refresh-\(name)",
            expiresAt: referenceDate.addingTimeInterval(expiresIn), userID: user, email: "a@example.invalid")
}

func json(_ status: Int, _ object: Any) throws -> HTTPResult {
    HTTPResult(status: status, body: try JSONSerialization.data(withJSONObject: object))
}

func tokenResponse(_ name: String, factors: [[String: String]] = [], user: String = "user-1") throws -> HTTPResult {
    try json(200, [
        "access_token": "access-\(name)", "refresh_token": "refresh-\(name)", "expires_in": 3600,
        "user": ["id": user, "email": "a@example.invalid", "factors": factors],
    ])
}

func bodyObject(_ request: URLRequest) -> [String: String] {
    (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]) ?? [:]
}

func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                        _ work: () async throws -> Void) async {
    do {
        try await work()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? E, expected, file: file, line: line)
    }
}
