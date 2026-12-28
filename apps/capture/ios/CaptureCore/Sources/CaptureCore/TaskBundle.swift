import Foundation

/// The bundle as the server sends it. It is stored in this form and verified again before every use.
public struct TaskBundleResponse: Codable, Equatable, Sendable {
    struct Document: Codable, Equatable, Sendable {
        let version_id: String
        let sha256: String
        let content: String
    }

    let manifest: [String: String]
    let capture_profile: [String: String]
    let prompt_catalog: [String: String]?
    let specification: Document
    let sop: Document?
    /// Signed model bundles, at most one.
    let models: [[String: String]]
    /// Not signed: it says what the server takes, and can only make recordings shorter.
    let max_video_bytes: Int?
}

#if canImport(CryptoKit)
import CryptoKit

/// Verified instructions for one reservation on this phone: CANONICAL_JSON_AND_SIGNING.md §3, all nine steps.
public struct TaskBundle: Equatable, Sendable {
    /// Any failure stops the recording. There is no way to continue (SEC-APP-3).
    public enum Failure: Error, Equatable, Sendable {
        case signature(SignedArtifactVerifier.Failure)
        case invalidDocument
        /// The manifest names another task, reservation or phone, or other rules than the contributor agreed to.
        case otherSubject
        case expired
        /// A document differs from the one the manifest names.
        case contentMismatch
    }

    public let profile: CaptureProfile
    /// Nil when detection is off, or when its bundle cannot be trusted. Recording works without it.
    public let models: ModelBundle?
    /// Nil when the task has none.
    public let catalog: PromptCatalog?
    public let specificationVersionID: UUID
    public let bindingVersion: Int
    public let expiresAt: Date
    /// The largest video that the server accepts, container included.
    public let maxVideoBytes: Int

    public init(_ response: TaskBundleResponse, verifier: SignedArtifactVerifier, task: CaptureTask, reservation: Reservation,
                now: Date) throws(Failure) {
        let manifest: DocumentReader
        let profile: CaptureProfile
        let catalog: PromptCatalog?
        do {
            manifest = try DocumentReader(.object(try verifier.open(response.manifest, as: .taskBundleManifest)), fields: [
                "schema_version", "artifact_type", "task_id", "reservation_id", "work_order_id", "binding_version", "device_id",
                "issued_at", "expires_at", "specification", "sop", "capture_profile", "prompt_catalog", "models",
            ])
            profile = try CaptureProfile(try verifier.open(response.capture_profile, as: .captureProfile))
            catalog = try response.prompt_catalog.map { try PromptCatalog(verifier.open($0, as: .promptCatalog)) }
        } catch let failure as SignedArtifactVerifier.Failure { throw .signature(failure) } catch { throw .invalidDocument }

        let subject: [UUID]
        do {
            guard try manifest.string("schema_version") == DocumentReader.schemaVersion else { throw DocumentReader.Invalid(field: "schema_version") }
            subject = [try manifest.uuid("task_id"), try manifest.uuid("reservation_id"), try manifest.uuid("device_id")]
            _ = try manifest.uuid("work_order_id")
            _ = try manifest.date("issued_at")
            bindingVersion = try manifest.positive("binding_version", max: 100)
            expiresAt = try manifest.date("expires_at")
        } catch { throw .invalidDocument }
        guard subject == [task.id, reservation.id, reservation.deviceID], bindingVersion == task.bindingVersion,
              profile.versionID == task.profileVersionID else { throw .otherSubject }
        guard expiresAt > now else { throw .expired }

        let specification: Reference
        let modelReferences: [Reference]
        do {
            specification = try Reference(manifest.value("specification"))
            let profileReference = try Reference(manifest.value("capture_profile"))
            modelReferences = try manifest.array("models").map(Reference.init)
            guard profileReference.versionID == profile.versionID, profileReference.sha256 == response.capture_profile["sha256"],
                  specification.matches(response.specification),
                  try Self.matches(manifest.value("sop"), response.sop.map { document in { $0.matches(document) } }),
                  try Self.matches(manifest.value("prompt_catalog"), response.prompt_catalog.map { envelope in { $0.sha256 == envelope["sha256"] && $0.versionID == catalog?.versionID } })
            else { throw Failure.contentMismatch }
        } catch let failure as Failure { throw failure } catch { throw .invalidDocument }

        self.profile = profile
        maxVideoBytes = min(max(1, response.max_video_bytes ?? VideoSizeLimit.standard), VideoSizeLimit.standard)
        self.catalog = catalog
        models = profile.detection.flatMap { rules in
            guard let envelope = response.models.first, response.models.count == 1, modelReferences.count == 1,
                  modelReferences[0].versionID == rules.bundleVersionID, modelReferences[0].sha256 == envelope["sha256"],
                  let document = try? verifier.open(envelope, as: .modelBundleManifest), let bundle = try? ModelBundle(document),
                  bundle.versionID == rules.bundleVersionID else { return nil }
            return bundle
        }
        specificationVersionID = specification.versionID
    }

    /// An optional artefact must be present on both sides or absent on both.
    private static func matches(_ reference: JSONValue, _ check: ((Reference) -> Bool)?) throws -> Bool {
        guard let check else { return reference == .null }
        return reference == .null ? false : check(try Reference(reference))
    }

    private struct Reference {
        let versionID: UUID
        let sha256: String

        init(_ value: JSONValue) throws {
            let reader = try DocumentReader(value, fields: ["version_id", "sha256"])
            versionID = try reader.uuid("version_id")
            sha256 = try reader.string("sha256")
        }

        func matches(_ document: TaskBundleResponse.Document) -> Bool {
            guard UUID(uuidString: document.version_id) == versionID, document.sha256 == sha256,
                  let content = Data(base64URL: document.content) else { return false }
            return SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined() == sha256
        }
    }
}
#endif
