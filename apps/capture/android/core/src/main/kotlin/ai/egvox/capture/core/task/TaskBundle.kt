package ai.egvox.capture.core.task

import ai.egvox.capture.core.model.ModelBundle
import ai.egvox.capture.core.prompt.PromptCatalog
import ai.egvox.capture.core.record.VideoSize
import ai.egvox.capture.core.signing.ArtifactType
import ai.egvox.capture.core.signing.SignedArtifactException
import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.signing.sha256Hex
import java.time.Instant
import java.util.Base64
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The recording instructions could not be proven genuine and current. There is no way to continue without them. */
class BundleRefusedException(val reason: String) : Exception(reason)

/** Instructions that the server signed for one reservation on this phone. Only [TaskBundleVerifier] creates it. */
class TaskBundle internal constructor(
    val taskId: String,
    val reservationId: String,
    val expiresAt: Instant,
    val specificationVersionId: String,
    val profile: CaptureProfile,
    /** Null when there is none, or it did not pass its checks. Detection is then off and recording is not affected. */
    val models: ModelBundle?,
    /** Null when the profile names none. */
    val prompts: PromptCatalog? = null,
    /** The largest video that the server takes. */
    val maxVideoBytes: Long = VideoSize.LARGEST_BYTES,
)

/**
 * Checks a downloaded bundle in the order of CANONICAL_JSON_AND_SIGNING.md §3. Stored bundles are checked again on every
 * use, so neither a changed file nor an expired one can start a recording.
 */
class TaskBundleVerifier(private val artifacts: SignedArtifactVerifier) {

    @Throws(BundleRefusedException::class)
    fun open(json: String, reservation: Reservation, deviceId: String, now: Instant): TaskBundle = try {
        val bundle = strict.decodeFromString(Bundle.serializer(), json)
        val manifest = strict.decodeFromJsonElement(
            Manifest.serializer(),
            artifacts.open(bundle.manifest, ArtifactType.TASK_BUNDLE_MANIFEST),
        )
        demand(manifest.schemaVersion == "1.0", "manifest version")
        demand(now < manifest.expiresAt, "manifest expired")
        demand(manifest.deviceId == deviceId && reservation.deviceId == deviceId, "another phone")
        demand(manifest.reservationId == reservation.id, "another reservation")
        demand(manifest.taskId == reservation.taskId && manifest.workOrderId == reservation.workOrderId, "another task")

        demand(bundle.captureProfile.sha256() == manifest.captureProfile.sha256, "profile hash")
        val profile = CaptureProfile.parse(artifacts.open(bundle.captureProfile, ArtifactType.CAPTURE_PROFILE))
        demand(profile.versionId == manifest.captureProfile.versionId, "profile version")

        demand((bundle.promptCatalog == null) == (manifest.promptCatalog == null), "prompt catalog missing")
        demand(profile.guidance.promptCatalogVersionId == manifest.promptCatalog?.versionId, "prompt catalog version")
        val prompts = bundle.promptCatalog?.let { envelope ->
            demand(envelope.sha256() == manifest.promptCatalog?.sha256, "prompt catalog hash")
            PromptCatalog.parse(artifacts.open(envelope, ArtifactType.PROMPT_CATALOG))
        }
        demand(prompts?.versionId == manifest.promptCatalog?.versionId, "prompt catalog version")
        verify(bundle.specification, manifest.specification)
        demand((bundle.sop == null) == (manifest.sop == null), "procedure missing")
        if (bundle.sop != null && manifest.sop != null) verify(bundle.sop, manifest.sop)

        demand(bundle.maxVideoBytes > 0, "video size")
        TaskBundle(
            manifest.taskId, manifest.reservationId, manifest.expiresAt, manifest.specification.versionId, profile,
            models(bundle.models, manifest.models, profile), prompts, bundle.maxVideoBytes.coerceAtMost(VideoSize.LARGEST_BYTES),
        )
    } catch (e: SignedArtifactException) {
        throw BundleRefusedException(e.error.wire)
    } catch (_: IllegalArgumentException) {
        // Includes SerializationException. The message may quote content, so it is not kept.
        throw BundleRefusedException("bundle format")
    }

    private fun models(envelopes: List<JsonObject>, expected: List<ArtifactRef>, profile: CaptureProfile): ModelBundle? {
        demand(envelopes.size <= 1 && expected.size <= 1, "too many model bundles")
        val envelope = envelopes.singleOrNull() ?: return null
        val pinned = expected.singleOrNull()?.takeIf { it.sha256 == envelope.sha256() } ?: return null
        return try {
            ModelBundle.parse(artifacts.open(envelope, ArtifactType.MODEL_BUNDLE_MANIFEST))
                .takeIf { it.versionId == pinned.versionId && it.versionId == profile.detection.modelVersionId }
        } catch (_: SignedArtifactException) {
            null
        } catch (_: SerializationException) {
            null
        }
    }

    private fun verify(document: HashedDocument, expected: ArtifactRef) {
        demand(document.versionId == expected.versionId && document.sha256 == expected.sha256, "document version")
        demand(sha256Hex(Base64.getUrlDecoder().decode(document.content)) == expected.sha256, "document hash")
    }

    /** Equals the hash of the payload, because the signature check compares the two before the payload is used. */
    private fun JsonObject.sha256(): String? = (get("sha256") as? JsonPrimitive)?.content

    private fun demand(condition: Boolean, reason: String) {
        if (!condition) throw BundleRefusedException(reason)
    }

    @Serializable
    private data class Bundle(
        val manifest: JsonObject,
        @SerialName("capture_profile") val captureProfile: JsonObject,
        @SerialName("prompt_catalog") val promptCatalog: JsonObject?,
        val specification: HashedDocument,
        val sop: HashedDocument?,
        /** None or one. */
        val models: List<JsonObject>,
        @SerialName("max_video_bytes") val maxVideoBytes: Long = VideoSize.LARGEST_BYTES,
    )

    @Serializable
    private data class HashedDocument(@SerialName("version_id") val versionId: String, val sha256: String, val content: String)

    @Serializable
    private data class ArtifactRef(@SerialName("version_id") val versionId: String, val sha256: String)

    @Serializable
    private data class Manifest(
        @SerialName("schema_version") val schemaVersion: String,
        @SerialName("artifact_type") val artifactType: String,
        @SerialName("task_id") val taskId: String,
        @SerialName("reservation_id") val reservationId: String,
        @SerialName("work_order_id") val workOrderId: String,
        @SerialName("binding_version") val bindingVersion: Int,
        @SerialName("device_id") val deviceId: String,
        @SerialName("issued_at") val issuedAt: UtcTime,
        @SerialName("expires_at") val expiresAt: UtcTime,
        val specification: ArtifactRef,
        val sop: ArtifactRef?,
        @SerialName("capture_profile") val captureProfile: ArtifactRef,
        @SerialName("prompt_catalog") val promptCatalog: ArtifactRef?,
        val models: List<ArtifactRef>,
    )

    private companion object {
        val strict = Json { ignoreUnknownKeys = false }
    }
}
