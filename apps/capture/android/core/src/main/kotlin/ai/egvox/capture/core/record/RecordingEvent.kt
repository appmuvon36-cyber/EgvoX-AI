package ai.egvox.capture.core.record

import ai.egvox.capture.core.task.ThermalState
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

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

/** What the C4 engine can report. Guidance and model events belong to C6 and C7. */
sealed class EventContent(val type: String, content: JsonObjectBuilder.() -> Unit = {}) {
    val data: JsonObject = buildJsonObject(content)

    data object Started : EventContent("recording_started")
    data class Finalized(val durationMs: Long) : EventContent("recording_finalized", { put("duration_ms", durationMs) })
    data class InterruptionBegan(val reason: Interruption) : EventContent("interruption_began", { put("reason", reason.wire) })
    data class InterruptionEnded(val gapMs: Long) : EventContent("interruption_ended", { put("gap_ms", gapMs) })
    data class Thermal(val state: ThermalState) :
        EventContent("thermal_state_changed", { put("state", state.name.lowercase()) })
    data class StorageLow(val freeBytes: Long) : EventContent("storage_low", { put("free_bytes", freeBytes) })
}
