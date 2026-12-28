import XCTest
@testable import CaptureCore

final class APIClientTests: XCTestCase {
    private struct Item: Decodable, Equatable { let id: String }

    private func client(_ handler: @escaping StubTransport.Handler) async throws -> (APIClient, SessionManager, StubTransport) {
        let transport = StubTransport(handler)
        let configuration = try testConfiguration()
        let auth = AuthClient(configuration: configuration, transport: transport, now: { referenceDate })
        let sessions = SessionManager(auth: auth, store: MemoryStore(testSession()), now: { referenceDate })
        try await sessions.restore()
        return (APIClient(configuration: configuration, sessions: sessions, transport: transport, language: { "id" }), sessions, transport)
    }

    func testRequestShape() async throws {
        let (api, _, transport) = try await client { _, _ in try json(201, ["id": "1"]) }
        let item: Item = try await api.send(APIRequest(.post, "capture/example", query: [URLQueryItem(name: "state", value: "a b")],
                                                       body: Data("{}".utf8), idempotencyKey: "key-1"))
        XCTAssertEqual(item, Item(id: "1"))
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.invalid/api/v1/capture/example?state=a%20b")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer access-old")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "id")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "key-1")
        XCTAssertNil(request.value(forHTTPHeaderField: "apikey"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Request-ID"))
    }

    func testUnauthorizedRefreshesOnceAndKeepsKeys() async throws {
        let (api, _, transport) = try await client { request, _ in
            if request.url?.path.hasSuffix("/token") == true { return try tokenResponse("new") }
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer access-new"
                ? try json(200, ["id": "1"]) : HTTPResult(status: 401)
        }
        let _: Item = try await api.send(APIRequest(.post, "x", idempotencyKey: "key-1"))
        let calls = await transport.requests.filter { $0.url?.host == "api.example.invalid" }
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.map { $0.value(forHTTPHeaderField: "Idempotency-Key") }, ["key-1", "key-1"])
        XCTAssertEqual(Set(calls.map { $0.value(forHTTPHeaderField: "X-Request-ID") }).count, 1)
    }

    func testSecondUnauthorizedEndsSession() async throws {
        let (api, sessions, transport) = try await client { request, _ in
            request.url?.path.hasSuffix("/token") == true ? try tokenResponse("new") : HTTPResult(status: 401)
        }
        await assertThrows(APIError.unauthenticated) { try await api.send(APIRequest(.get, "x")) }
        let state = await sessions.state
        XCTAssertEqual(state, .signedOut)
        let count = await transport.count(pathSuffix: "/x")
        XCTAssertEqual(count, 2)
    }

    func testRevokedDeviceKeepsSession() async throws {
        let (api, sessions, _) = try await client { _, _ in
            try json(403, ["error": ["code": "device_revoked", "message": "m"]])
        }
        await assertThrows(APIError.deviceRevoked) { try await api.send(APIRequest(.get, "x")) }
        let state = await sessions.state
        XCTAssertNotEqual(state, .signedOut)
    }

    func testErrorEnvelope() async throws {
        let (api, _, transport) = try await client { _, _ in
            try json(422, ["error": ["code": "VALIDATION_ERROR", "message": "Bad", "details": ["issues": []]], "request_id": "r"])
        }
        do {
            try await api.send(APIRequest(.get, "x"))
            XCTFail("Expected an error")
        } catch {
            let sent = await transport.requests.first?.value(forHTTPHeaderField: "X-Request-ID")
            XCTAssertEqual(error, .rejected(status: 422, code: "VALIDATION_ERROR", message: "Bad", requestID: sent))
        }
    }

    func testOfflineAndMalformed() async throws {
        let (offline, _, _) = try await client { _, _ in throw URLError(.timedOut) }
        await assertThrows(APIError.offline) { try await offline.send(APIRequest(.get, "x")) }
        let (html, _, _) = try await client { _, _ in HTTPResult(status: 502, body: Data("<html>".utf8)) }
        do { try await html.send(APIRequest(.get, "x")); XCTFail("Expected an error") } catch {
            guard case .rejected(502, nil, nil, _, _) = error else { return XCTFail("\(error)") }
        }
    }
}
