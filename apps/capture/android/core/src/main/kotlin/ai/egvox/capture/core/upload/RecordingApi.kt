package ai.egvox.capture.core.upload

import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import ai.egvox.capture.core.net.wireJson
import ai.egvox.capture.core.record.RecordingEvent
import ai.egvox.capture.core.record.RecordingEventBatch
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.UploadKind
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** A recording as the server knows it. [state] is shown, never decided here. */
@Serializable
data class ServerRecording(
    val id: String,
    @SerialName("client_recording_id") val clientRecordingId: String,
    @SerialName("task_id") val taskId: String,
    val state: String,
    @SerialName("sha256_verified") val verified: Boolean,
    @SerialName("pending_uploads") val pendingUploads: List<String> = emptyList(),
    @SerialName("last_event_seq") val lastEventSeq: Int = 0,
    @SerialName("created_at") val createdAt: String,
    @SerialName("updated_at") val updatedAt: String = createdAt,
    @SerialName("media_file_id") val mediaFileId: String? = null,
    // The next three arrive with C10. A server before that leaves them out.
    @SerialName("task_title") val taskTitle: String? = null,
    @SerialName("work_order_id") val workOrderId: String? = null,
    @SerialName("can_submit") val canSubmit: Boolean = false,
)

@Serializable
data class UploadSession(val id: String, val status: String, val upload: UploadTarget)

/** Where a file goes. [headers] carry a short-lived token and are neither stored nor logged. */
@Serializable
data class UploadTarget(
    val protocol: String,
    val endpoint: String,
    val headers: Map<String, String>,
    val metadata: Map<String, String>,
    @SerialName("chunk_size") val chunkSize: Int,
)

/** Recording endpoints of phases C4 and C5. Every command can be repeated with its own key. */
class RecordingApi(private val api: ApiClient, private val device: DeviceSession) {

    suspend fun register(log: RecordingLog, reservationId: String, key: String): ServerRecording = device.command {
        api.call(HttpMethod.POST, "capture/recordings", ServerRecording.serializer(), input(log, reservationId), idempotencyKey = key)
    }

    /** Returns the last event the server has. */
    suspend fun appendEvents(recordingId: String, clientRecordingId: String, events: List<RecordingEvent>): Int = device.command {
        val batch = RecordingEventBatch(clientRecordingId, events)
        api.call(
            HttpMethod.POST, "capture/recordings/$recordingId/events", EventAck.serializer(),
            wireJson.encodeToJsonElement(RecordingEventBatch.serializer(), batch),
            idempotencyKey = "events-$clientRecordingId-${events.first().seq}-${events.last().seq}",
        ).lastSeq
    }

    suspend fun openSession(recordingId: String, kind: UploadKind, sha256: String, bytes: Long, key: String): UploadSession =
        device.command {
            api.call(
                HttpMethod.POST, "capture/recordings/$recordingId/upload-session", UploadSession.serializer(),
                buildJsonObject {
                    put("kind", kind.wire)
                    put("mime_type", kind.mimeType)
                    put("size_bytes", bytes)
                    put("sha256", sha256)
                },
                idempotencyKey = key,
            )
        }

    suspend fun complete(recordingId: String, session: String, sha256: String, bytes: Long): ServerRecording = device.command {
        api.call(
            HttpMethod.POST, "capture/recordings/$recordingId/complete", ServerRecording.serializer(),
            buildJsonObject {
                put("upload_session_id", session)
                put("sha256", sha256)
                put("size_bytes", bytes)
            },
            idempotencyKey = "complete-$session",
        )
    }

    /** Gives up a recording whose files have not all arrived. Repeating it is harmless, so it needs no key. */
    suspend fun discard(recordingId: String, damaged: Boolean): ServerRecording = device.command {
        api.call(
            HttpMethod.POST, "capture/recordings/$recordingId/discard", ServerRecording.serializer(),
            buildJsonObject { put("reason", if (damaged) "local_file_damaged" else "not_wanted") },
        )
    }

    /** Newest first, as the server sends them. */
    suspend fun list(): List<ServerRecording> = device.command {
        val recordings = mutableListOf<ServerRecording>()
        val seen = mutableSetOf<String>()
        var cursor: String? = null
        do {
            val query = cursor?.let { mapOf("cursor" to it) }.orEmpty()
            val page = api.call(HttpMethod.GET, "capture/recordings", Page.serializer(), query = query)
            recordings += page.items
            cursor = page.nextCursor
        } while (cursor != null && seen.add(cursor))
        recordings
    }

    private fun input(log: RecordingLog, reservationId: String): JsonObject {
        val result = checkNotNull(log.result)
        return buildJsonObject {
            put("client_recording_id", log.id)
            put("reservation_id", reservationId)
            put("profile_version_id", log.terms.profileVersionId)
            put("specification_version_id", log.terms.specificationVersionId)
            put("started_at", RecordingLog.stamp(checkNotNull(log.startedAt)))
            put("duration_ms", result.durationMs)
            put("width", result.width)
            put("height", result.height)
            put("fps_milli", result.fpsMilli)
            put("video_codec", result.codec)
            put("has_audio", log.settings.audio)
            put("orientation", if (result.width >= result.height) "landscape" else "portrait")
            put("timezone_offset_minutes", log.timezoneOffsetMinutes)
            putJsonObject("sidecar") {
                put("sha256", result.sidecarSha256)
                put("size_bytes", result.sidecarBytes)
            }
        }
    }

    @Serializable
    private data class EventAck(@SerialName("last_seq") val lastSeq: Int)

    @Serializable
    private data class Page(val items: List<ServerRecording>, @SerialName("next_cursor") val nextCursor: String? = null)
}
