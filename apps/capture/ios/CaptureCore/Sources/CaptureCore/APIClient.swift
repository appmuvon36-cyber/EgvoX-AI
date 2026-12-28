import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIError: Error, Equatable, Sendable {
    case unauthenticated
    /// The server refused this device. Nothing but sign-out is possible from here.
    case deviceRevoked
    case offline
    /// `code` is stable and machine readable; `message` is already localized by the server.
    case rejected(status: Int, code: String?, message: String?, requestID: String?, details: ErrorDetails = ErrorDetails())
    case invalidResponse(requestID: String?)
}

/// The parts of `error.details` that the app acts on.
public struct ErrorDetails: Equatable, Sendable, Decodable {
    /// Where the event log of a recording stands on the server.
    public let lastEventSeq: Int?
    /// Codes of why a task is not open to this account.
    public let reasons: [String]

    public init(lastEventSeq: Int? = nil, reasons: [String] = []) {
        self.lastEventSeq = lastEventSeq
        self.reasons = reasons
    }

    private enum Keys: String, CodingKey { case last_seq, reasons }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        lastEventSeq = try? values.decode(Int.self, forKey: .last_seq)
        reasons = (try? values.decode([String].self, forKey: .reasons)) ?? []
    }
}

public struct APIRequest: Sendable {
    public enum Method: String, Sendable { case get = "GET", post = "POST", delete = "DELETE" }

    let method: Method
    let path: String
    let query: [URLQueryItem]
    let body: Data?
    let idempotencyKey: String?
    let deviceID: String?

    /// - Parameters:
    ///   - idempotencyKey: generated once per user command and reused for every retry of it.
    ///   - deviceID: the registered device; required by every capture endpoint except `/capture/devices`.
    public init(_ method: Method, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                idempotencyKey: String? = nil, deviceID: String? = nil) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.idempotencyKey = idempotencyKey
        self.deviceID = deviceID
    }
}

/// FastAPI `/api/v1` transport. Every business operation of the app goes through here.
public struct APIClient: Sendable {
    private let configuration: AppConfiguration
    private let sessions: SessionManager
    private let transport: any HTTPTransport
    private let language: @Sendable () -> String

    public init(configuration: AppConfiguration, sessions: SessionManager, transport: any HTTPTransport,
                language: @escaping @Sendable () -> String) {
        self.configuration = configuration
        self.sessions = sessions
        self.transport = transport
        self.language = language
    }

    public func send<Response: Decodable>(_ request: APIRequest, as type: Response.Type = Response.self) async throws(APIError) -> Response {
        let (result, requestID) = try await perform(request)
        do { return try ContractCoder.decoder.decode(Response.self, from: result.body) } catch { throw .invalidResponse(requestID: requestID) }
    }

    public func send(_ request: APIRequest) async throws(APIError) {
        _ = try await perform(request)
    }

    private func perform(_ request: APIRequest) async throws(APIError) -> (HTTPResult, String) {
        // One correlation ID for the logical request, including its retry after a token refresh.
        let requestID = UUID().uuidString.lowercased()
        var token = try await accessToken(rejecting: nil)
        var result = try await transmit(request, token: token, requestID: requestID)
        if result.status == 401 {
            token = try await accessToken(rejecting: token)
            result = try await transmit(request, token: token, requestID: requestID)
        }
        if result.isSuccess { return (result, requestID) }

        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: result.body)
        let code = envelope?.error.code
        if code == "device_revoked" { throw .deviceRevoked }
        if result.status == 401 {
            await sessions.invalidate(token: token)
            throw .unauthenticated
        }
        throw .rejected(status: result.status, code: code, message: envelope?.error.message, requestID: requestID, details: envelope?.error.details ?? ErrorDetails())
    }

    private func accessToken(rejecting rejected: String?) async throws(APIError) -> String {
        do { return try await sessions.accessToken(rejecting: rejected) } catch {
            switch error {
            case .offline: throw .offline
            case .server, .rateLimited: throw .rejected(status: 503, code: nil, message: nil, requestID: nil)
            default: throw .unauthenticated
            }
        }
    }

    private func transmit(_ request: APIRequest, token: String, requestID: String) async throws(APIError) -> HTTPResult {
        var components = URLComponents(url: configuration.apiURL, resolvingAgainstBaseURL: false)
        components?.path += "/api/v1/" + request.path
        if !request.query.isEmpty { components?.queryItems = request.query }
        guard let url = components?.url else { throw .invalidResponse(requestID: requestID) }

        var message = URLRequest(url: url)
        message.httpMethod = request.method.rawValue
        message.httpBody = request.body
        message.setValue("application/json", forHTTPHeaderField: "Accept")
        message.setValue(language(), forHTTPHeaderField: "Accept-Language")
        message.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        message.setValue(requestID, forHTTPHeaderField: "X-Request-ID")
        if request.body != nil { message.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key = request.idempotencyKey { message.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if let deviceID = request.deviceID { message.setValue(deviceID, forHTTPHeaderField: "X-Egvox-Device-Id") }
        do { return try await transport.send(message) } catch { throw .offline }
    }

    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable {
            let code: String?
            let message: String?
            let details: ErrorDetails?

            private enum Keys: String, CodingKey { case code, message, details }

            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: Keys.self)
                code = try? values.decode(String.self, forKey: .code)
                message = try? values.decode(String.self, forKey: .message)
                details = try? values.decode(ErrorDetails.self, forKey: .details)
            }
        }
        let error: Body
    }
}
