import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum AuthError: Error, Equatable, Sendable {
    case invalidCredentials
    case emailNotConfirmed
    case invalidCode
    case rateLimited
    /// The refresh token is no longer accepted. The user has to sign in again.
    case sessionExpired
    case offline
    case server
}

public enum SignInResult: Equatable, Sendable {
    case signedIn(Session)
    case mfaRequired(MFAChallenge)
}

/// A password step that succeeded on an account with a verified authenticator. The first-factor session stays inside this
/// value, in memory only, and is never persisted before the second factor succeeds.
public struct MFAChallenge: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    let factorID: String
    let firstFactor: Session

    public var description: String { "MFAChallenge(redacted)" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// Supabase Auth over the same EgvoX project as the Web and Marketplace apps. Identity only; no business data.
public struct AuthClient: Sendable {
    private let configuration: AppConfiguration
    private let transport: any HTTPTransport
    private let now: @Sendable () -> Date

    public init(configuration: AppConfiguration, transport: any HTTPTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.configuration = configuration
        self.transport = transport
        self.now = now
    }

    public func signIn(email: String, password: String) async throws(AuthError) -> SignInResult {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let result = try await post("token", query: "password", body: ["email": email, "password": password])
        guard result.isSuccess else { throw Self.failure(result, rejected: .invalidCredentials) }
        let (session, factorID) = try decode(result)
        if let factorID { return .mfaRequired(MFAChallenge(factorID: factorID, firstFactor: session)) }
        return .signedIn(session)
    }

    public func verify(_ challenge: MFAChallenge, code: String) async throws(AuthError) -> Session {
        guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw .invalidCode }
        let path = "factors/\(challenge.factorID)"
        let token = challenge.firstFactor.accessToken
        let opened = try await post("\(path)/challenge", body: [:], token: token)
        guard opened.isSuccess else { throw Self.failure(opened, rejected: .sessionExpired) }
        guard let id = (try? JSONDecoder().decode(ChallengePayload.self, from: opened.body))?.id else { throw .server }
        let verified = try await post("\(path)/verify", body: ["challenge_id": id, "code": code], token: token)
        guard verified.isSuccess else { throw Self.failure(verified, rejected: .invalidCode) }
        return try decode(verified).0
    }

    public func refresh(_ session: Session) async throws(AuthError) -> Session {
        let result = try await post("token", query: "refresh_token", body: ["refresh_token": session.refreshToken])
        guard result.isSuccess else { throw Self.failure(result, rejected: .sessionExpired) }
        return try decode(result).0
    }

    /// Ends this device's session only; the user's Web session is left alone.
    public func signOut(_ session: Session) async throws(AuthError) {
        let result = try await post("logout?scope=local", body: [:], token: session.accessToken)
        guard result.isSuccess else { throw Self.failure(result, rejected: .sessionExpired) }
    }

    // MARK: - Wire format

    private struct ChallengePayload: Decodable { let id: String }

    private struct TokenPayload: Decodable {
        struct Factor: Decodable { let id: String; let factor_type: String; let status: String }
        struct User: Decodable { let id: String; let email: String?; let factors: [Factor]? }
        let access_token: String
        let refresh_token: String
        let expires_in: Double
        let user: User
    }

    private struct ErrorPayload: Decodable { let error_code: String? }

    private func post(_ path: String, query grant: String? = nil, body: [String: String],
                      token: String? = nil) async throws(AuthError) -> HTTPResult {
        let suffix = grant.map { "?grant_type=\($0)" } ?? ""
        guard let url = URL(string: "\(configuration.supabaseURL.absoluteString)/auth/v1/\(path)\(suffix)"),
              let payload = try? JSONEncoder().encode(body) else { throw .server }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue(configuration.supabasePublishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do { return try await transport.send(request) } catch { throw .offline }
    }

    private func decode(_ result: HTTPResult) throws(AuthError) -> (Session, String?) {
        guard let payload = try? JSONDecoder().decode(TokenPayload.self, from: result.body),
              !payload.access_token.isEmpty, !payload.refresh_token.isEmpty, payload.expires_in > 0 else { throw .server }
        let session = Session(accessToken: payload.access_token, refreshToken: payload.refresh_token,
                              expiresAt: now().addingTimeInterval(payload.expires_in),
                              userID: payload.user.id, email: payload.user.email ?? "")
        let factor = payload.user.factors?.first {
            // The ID becomes a path segment, so it has to be a UUID.
            $0.factor_type == "totp" && $0.status == "verified" && UUID(uuidString: $0.id) != nil
        }
        return (session, factor?.id)
    }

    private static func failure(_ result: HTTPResult, rejected: AuthError) -> AuthError {
        let code = (try? JSONDecoder().decode(ErrorPayload.self, from: result.body))?.error_code
        switch result.status {
        case 429: return .rateLimited
        case 500...: return .server
        case 400..<500: return code == "email_not_confirmed" ? .emailNotConfirmed : rejected
        default: return .server
        }
    }
}
