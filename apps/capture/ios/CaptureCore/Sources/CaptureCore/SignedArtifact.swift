#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// Opens signed envelopes from the server. Order and rules: CANONICAL_JSON_AND_SIGNING.md §3, steps 1–7. Fails closed.
/// Schema rules and bundle checks (steps 8 and 9) are in `CaptureProfile` and `TaskBundle`.
public struct SignedArtifactVerifier: Sendable {
    public enum Kind: String, Sendable {
        case captureProfile = "capture_profile", promptCatalog = "prompt_catalog", taskBundleManifest = "task_bundle_manifest"
        case modelBundleManifest = "model_bundle_manifest"
    }

    /// Raw values are the error names of the shared contract.
    public enum Failure: String, Error, Sendable {
        case invalidEnvelope = "envelope_invalid"
        case typeMismatch = "artifact_type_mismatch"
        case untrustedKey = "key_not_trusted"
        case invalidSignature = "signature_invalid"
        case hashMismatch = "hash_mismatch"
        case notCanonical = "not_canonical"
    }

    private static let fields: Set<String> = ["schema_version", "artifact_type", "alg", "key_id", "payload", "sha256", "signature"]
    private let trustedKeys: [String: Data]

    /// - Parameter trustedKeys: raw 32-byte public keys pinned in the app, by key ID. Never fetched at run time.
    public init(trustedKeys: [String: Data]) { self.trustedKeys = trustedKeys }

    public func open(_ envelope: Data, as kind: Kind) throws(Failure) -> [String: JSONValue] {
        guard let values = try? JSONDecoder().decode([String: String].self, from: envelope) else { throw .invalidEnvelope }
        return try open(values, as: kind)
    }

    public func open(_ values: [String: String], as kind: Kind) throws(Failure) -> [String: JSONValue] {
        guard Set(values.keys) == Self.fields,
              values["schema_version"] == "1.0", values["alg"] == "Ed25519" else { throw .invalidEnvelope }
        guard values["artifact_type"] == kind.rawValue else { throw .typeMismatch }
        guard let payload = Self.decode(values["payload"]), let signature = Self.decode(values["signature"]),
              signature.count == 64 else { throw .invalidEnvelope }
        guard let keyID = values["key_id"], let raw = trustedKeys[keyID],
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { throw .untrustedKey }

        let message = Data("egvox-capture-signature-v1\n\(kind.rawValue)\n\(keyID)\n".utf8) + payload
        guard key.isValidSignature(signature, for: message) else { throw .invalidSignature }
        let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        guard hash == values["sha256"] else { throw .hashMismatch }

        guard case .object(let document)? = try? CanonicalJSON.parse(payload) else { throw .notCanonical }
        guard document["artifact_type"] == .string(kind.rawValue) else { throw .typeMismatch }
        return document
    }

    /// Unpadded base64url with exactly one accepted spelling.
    private static func decode(_ text: String?) -> Data? {
        guard let text, !text.isEmpty, let data = Data(base64URL: text) else { return nil }
        let spelled = data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return spelled == text ? data : nil
    }
}
#endif
