import Foundation

/// Requests that act as the registered device. The server binds a device to the login session, and answers 403 without a
/// Capture code when that binding is missing, for example after the app started offline. The device then registers once more.
public actor CaptureAPI {
    public typealias Registration = @Sendable () async throws -> DeviceRegistration

    private let api: APIClient
    private let registration: Registration
    private let deviceID: UUID
    private var registering: Task<Result<Void, APIError>, Never>?

    public init(api: APIClient, deviceID: UUID, registration: @escaping Registration) {
        self.api = api
        self.deviceID = deviceID
        self.registration = registration
    }

    func send<Response: Decodable & Sendable>(_ method: APIRequest.Method, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
                                              idempotencyKey: String? = nil) async throws(APIError) -> Response {
        let request = APIRequest(method, path, query: query, body: body, idempotencyKey: idempotencyKey, deviceID: deviceID.wire)
        do { return try await api.send(request) } catch {
            guard case .rejected(status: 403, let code, _, _, _) = error, CaptureRefusal(rawValue: code ?? "") == nil else { throw error }
            try await registerAgain()
            return try await api.send(request)
        }
    }

    /// Single flight, so parallel requests cause one registration.
    private func registerAgain() async throws(APIError) {
        let task = registering ?? Task { [api, registration] in
            do {
                _ = try await api.register(try await registration())
                return .success(())
            } catch { return .failure(error as? APIError ?? .invalidResponse(requestID: nil)) }
        }
        registering = task
        let result = await task.value
        registering = nil
        try result.get()
    }
}

/// Capture reasons for refusing a command, from the C1 contract. Everything else is a general server error.
public enum CaptureRefusal: String, Sendable {
    case taskNotEligible = "task_not_eligible"
    case reservationExpired = "reservation_expired"
    case slotsExhausted = "slots_exhausted"
    case taskExpired = "task_expired"
    case rightsGateIncomplete = "rights_gate_incomplete"
    case acknowledgementRequired = "capture_acknowledgement_required"
    case consentOutdated = "consent_outdated"
    case slotAlreadyRecorded = "slot_already_recorded"
    /// Another recording of the same Work Order is not finished.
    case otherSlotOpen = "other_slot_open"
    case checksumMismatch = "checksum_mismatch"
    case uploadIncomplete = "upload_incomplete"
    case notDiscardable = "recording_not_discardable"
}

extension APIError {
    public var captureRefusal: CaptureRefusal? {
        guard case .rejected(_, let code?, _, _, _) = self else { return nil }
        return CaptureRefusal(rawValue: code)
    }

    var status: Int? { if case .rejected(let status, _, _, _, _) = self { status } else { nil } }
    /// The server has decided and did not carry it out.
    var isDefinite: Bool { (400..<500).contains(status ?? 0) }
}

extension UUID {
    /// The contract writes UUIDs in lower case.
    var wire: String { uuidString.lowercased() }
}

/// Shared coding of contract types: timestamps in the contract's format, keys as each type declares them.
public enum ContractCoder {
    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = UTCTimestamp.date(from: try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a UTC timestamp")
            }
            return date
        }
        return decoder
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(UTCTimestamp.string(from: date))
        }
        return encoder
    }
}
