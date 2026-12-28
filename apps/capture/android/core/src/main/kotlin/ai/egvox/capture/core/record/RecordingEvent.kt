package ai.egvox.capture.core.record

import ai.egvox.capture.core.model.Accelerator
import ai.egvox.capture.core.model.HandRequirement
import ai.egvox.capture.core.model.Outage
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.prompt.PromptChannel
import ai.egvox.capture.core.prompt.PromptResolver
import ai.egvox.capture.core.task.ThermalState
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/** Why a recording stopped by itself. The names are those of the contract. */
enum class Interruption {
    INCOMING_CALL, APP_BACKGROUNDED, PERMISSION_REVOKED, STORAGE_FULL, THERMAL_CRITICAL, CAMERA_UNAVAILABLE, PROCESS_KILLED,
    ;

    val wire: String get() = name.lowercase()
}

/** One line of the device's evidence log (FR-C-26). [offsetMs] counts from the start and includes interruptions. */
@Serializable
data class RecordingEvent(
    val seq: Int,
    val type: String,
    @SerialName("offset_ms") val offsetMs: Long,
    val at: String,
    val data: JsonObject,
)

@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class RecordingEventBatch(
    @SerialName("client_recording_id") val clientRecordingId: String,
    val events: List<RecordingEvent>,
    @EncodeDefault @SerialName("schema_version") val schemaVersion: String = "1.0",
    @EncodeDefault @SerialName("artifact_type") val artifactType: String = "recording_event_log",
    @EncodeDefault val source: String = "device_advisory",
)

/** Where sound comes out. The names are those of the contract. */
enum class AudioRoute { BUILT_IN, WIRED, BLUETOOTH, NONE }

/** What the phone reports. */
sealed class EventContent(val type: String, content: JsonObjectBuilder.() -> Unit = {}) {
    val data: JsonObject = buildJsonObject(content)

    data object Started : EventContent("recording_started")
    data class Finalized(val durationMs: Long) : EventContent("recording_finalized", { put("duration_ms", durationMs) })
    data class InterruptionBegan(val reason: Interruption) : EventContent("interruption_began", { put("reason", reason.wire) })
    data class InterruptionEnded(val gapMs: Long) : EventContent("interruption_ended", { put("gap_ms", gapMs) })
    data class Thermal(val state: ThermalState) :
        EventContent("thermal_state_changed", { put("state", state.name.lowercase()) })
    data class StorageLow(val freeBytes: Long) : EventContent("storage_low", { put("free_bytes", freeBytes) })
    data class ModelActivated(val modelVersionId: String, val bundleVersionId: String, val accelerator: Accelerator) :
        EventContent("model_activated", {
            put("model_version_id", modelVersionId)
            put("bundle_version_id", bundleVersionId)
            put("accelerator", accelerator.name.lowercase())
        })
    data class ObjectMissing(val key: String, val modelVersionId: String, val seenBefore: Boolean) :
        EventContent("object_missing", { put("object_key", key); missing(modelVersionId, seenBefore) })
    data class ObjectRecovered(val key: String, val modelVersionId: String, val missingMs: Long) :
        EventContent("object_recovered", { put("object_key", key); recovered(modelVersionId, missingMs) })
    data class HandsMissing(val requirement: HandRequirement, val modelVersionId: String, val seenBefore: Boolean) :
        EventContent("hands_missing", { put("requirement", requirement.name.lowercase()); missing(modelVersionId, seenBefore) })
    data class HandsRecovered(val requirement: HandRequirement, val modelVersionId: String, val missingMs: Long) :
        EventContent("hands_recovered", { put("requirement", requirement.name.lowercase()); recovered(modelVersionId, missingMs) })
    data class GuidanceDegraded(val cause: Outage) : EventContent("guidance_degraded", { put("cause", cause.wire) })
    data object VoiceUnavailable : EventContent("guidance_degraded", { put("cause", "voice_unavailable") })
    data class GuidanceRestored(val degradedMs: Long) : EventContent("guidance_restored", { put("degraded_ms", degradedMs) })

    data class QualityWarning(val check: QualityCheck) : EventContent("quality_warning", { put("kind", check.wire) })
    data class QualityRecovered(val check: QualityCheck, val warningMs: Long) :
        EventContent("quality_recovered", { put("kind", check.wire); put("warning_ms", warningMs) })

    data class PromptShown(val key: String, val catalogVersionId: String, val channels: List<PromptChannel>) :
        EventContent("prompt_shown", {
            prompt(key, catalogVersionId)
            putJsonArray("channels") { channels.forEach { add(it.wire) } }
        })
    data class PromptSuppressed(val key: String, val catalogVersionId: String, val cause: PromptResolver.Cause) :
        EventContent("prompt_suppressed", {
            prompt(key, catalogVersionId)
            put("cause", cause.wire)
        })
    data class AudioRouteChanged(val route: AudioRoute) : EventContent("audio_route_changed", { put("route", route.name.lowercase()) })

    private companion object {
        fun JsonObjectBuilder.prompt(key: String, catalogVersionId: String) {
            put("prompt_key", key)
            put("catalog_version_id", catalogVersionId)
        }

        fun JsonObjectBuilder.missing(modelVersionId: String, seenBefore: Boolean) {
            put("model_version_id", modelVersionId)
            put("cause", if (seenBefore) "lost" else "never_seen")
        }

        fun JsonObjectBuilder.recovered(modelVersionId: String, missingMs: Long) {
            put("model_version_id", modelVersionId)
            put("missing_ms", missingMs)
        }
    }
}
