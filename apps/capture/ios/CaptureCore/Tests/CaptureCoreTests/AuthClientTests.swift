import XCTest
@testable import CaptureCore

final class AuthClientTests: XCTestCase {
    private let factorID = "0b1f0c5e-6d0f-4a53-9a43-0d2f6f3b2c11"

    private func client(_ handler: @escaping StubTransport.Handler) throws -> (AuthClient, StubTransport) {
        let transport = StubTransport(handler)
        return (AuthClient(configuration: try testConfiguration(), transport: transport, now: { referenceDate }), transport)
    }

    func testPasswordSignIn() async throws {
        let (auth, transport) = try client { _, _ in try tokenResponse("new") }
        let result = try await auth.signIn(email: " A@Example.invalid ", password: " secret ")
        XCTAssertEqual(result, .signedIn(testSession("new")))

        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://auth.example.invalid/auth/v1/token?grant_type=password")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "test-publishable")
        XCTAssertEqual(bodyObject(request), ["email": "a@example.invalid", "password": " secret "])
    }

    func testFailuresAreMapped() async throws {
        let cases: [(Int, String, AuthError)] = [
            (400, "invalid_credentials", .invalidCredentials), (400, "email_not_confirmed", .emailNotConfirmed),
            (429, "over_request_rate_limit", .rateLimited), (503, "", .server),
        ]
        for (status, code, expected) in cases {
            let (auth, _) = try client { _, _ in try json(status, ["error_code": code]) }
            await assertThrows(expected) { _ = try await auth.signIn(email: "a@example.invalid", password: "x") }
        }
        let (offline, _) = try client { _, _ in throw URLError(.notConnectedToInternet) }
        await assertThrows(AuthError.offline) { _ = try await offline.signIn(email: "a@example.invalid", password: "x") }
        let (malformed, _) = try client { _, _ in HTTPResult(status: 200, body: Data("{}".utf8)) }
        await assertThrows(AuthError.server) { _ = try await malformed.signIn(email: "a@example.invalid", password: "x") }
    }

    func testVerifiedFactorRequiresCode() async throws {
        let id = factorID
        let (auth, transport) = try client { request, _ in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/challenge") { return try json(200, ["id": "challenge-1"]) }
            if path.hasSuffix("/verify") {
                return bodyObject(request)["code"] == "123456" ? try tokenResponse("aal2") : try json(422, ["error_code": "mfa_verification_failed"])
            }
            return try tokenResponse("aal1", factors: [["id": id, "factor_type": "totp", "status": "verified"]])
        }
        guard case .mfaRequired(let challenge) = try await auth.signIn(email: "a@example.invalid", password: "x") else {
            return XCTFail("Expected a second factor")
        }
        XCTAssertFalse("\(challenge)".contains("access-aal1"))

        await assertThrows(AuthError.invalidCode) { _ = try await auth.verify(challenge, code: "12345") }
        var requests = await transport.requests
        XCTAssertEqual(requests.count, 1, "A malformed code is not sent")

        await assertThrows(AuthError.invalidCode) { _ = try await auth.verify(challenge, code: "000000") }
        let session = try await auth.verify(challenge, code: "123456")
        XCTAssertEqual(session.accessToken, "access-aal2")
        requests = await transport.requests
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer access-aal1")
        XCTAssertEqual(bodyObject(try XCTUnwrap(requests.last))["challenge_id"], "challenge-1")
    }

    func testUnverifiedFactorIsIgnored() async throws {
        let id = factorID
        let (auth, _) = try client { _, _ in
            try tokenResponse("new", factors: [["id": id, "factor_type": "totp", "status": "unverified"]])
        }
        let result = try await auth.signIn(email: "a@example.invalid", password: "x")
        XCTAssertEqual(result, .signedIn(testSession("new")))
    }

    func testSessionNeverPrintsTokens() {
        let session = testSession()
        var dumped = ""
        dump(session, to: &dumped)
        for text in ["\(session)", String(reflecting: session), dumped] {
            XCTAssertFalse(text.contains("access-old") || text.contains("refresh-old"), text)
        }
    }
}
