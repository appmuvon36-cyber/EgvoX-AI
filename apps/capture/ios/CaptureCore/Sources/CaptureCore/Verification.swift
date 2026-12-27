import Foundation

/// Identity verification state of the EgvoX account, owned by the existing Marketplace verification workflow.
public enum VerificationStatus: String, Equatable, Sendable {
    /// No case yet, or one that was started and not sent.
    case notStarted = "draft"
    case submitted
    case underReview = "under_review"
    case changesRequested = "changes_requested"
    case approved, rejected, suspended, expired
}

extension APIClient {
    private struct Cases: Decodable {
        struct Item: Decodable {
            let case_type: String
            let status: String
        }
        let items: [Item]
    }

    public func identityVerification() async throws(APIError) -> VerificationStatus {
        let cases: Cases = try await send(APIRequest(.get, "verification/status"))
        // The server lists the newest case first. Organization cases say nothing about the contributor's identity.
        let latest = cases.items.first { $0.case_type == "identity_and_capability" }
        guard let latest else { return .notStarted }
        guard let status = VerificationStatus(rawValue: latest.status) else { throw .invalidResponse(requestID: nil) }
        return status
    }
}
