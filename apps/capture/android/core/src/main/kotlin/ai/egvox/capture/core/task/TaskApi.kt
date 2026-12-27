package ai.egvox.capture.core.task

import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.net.HttpMethod
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Task endpoints of phase C3 and the published legal texts they refer to. */
class TaskApi(private val api: ApiClient, private val device: DeviceSession, private val languageTag: () -> String) {

    suspend fun list(): List<TaskSummary> = device.command {
        val tasks = mutableListOf<TaskSummary>()
        val seen = mutableSetOf<String>()
        var cursor: String? = null
        do {
            val query = cursor?.let { mapOf("cursor" to it) }.orEmpty()
            val page = api.call(HttpMethod.GET, "capture/tasks", TaskPage.serializer(), query = query)
            tasks += page.items
            cursor = page.nextCursor
        } while (cursor != null && seen.add(cursor))
        tasks
    }

    suspend fun detail(taskId: String): Task =
        device.command { api.call(HttpMethod.GET, "capture/tasks/$taskId", Task.serializer(), query = locale()) }

    private fun locale() = mapOf("locale" to languageTag())

    /** Repeat an unanswered attempt with the same [idempotencyKey], so it can never hold two slots. */
    suspend fun reserve(taskId: String, idempotencyKey: String): Reservation = device.command {
        api.call(
            HttpMethod.POST, "capture/tasks/$taskId/reservations", Reservation.serializer(),
            idempotencyKey = idempotencyKey,
        )
    }

    suspend fun release(reservationId: String): Reservation = device.command {
        api.call(HttpMethod.POST, "capture/reservations/$reservationId/release", Reservation.serializer())
    }

    /** The untouched answer, because [TaskBundleVerifier] has to see exactly what was signed. */
    suspend fun bundle(taskId: String): String =
        device.command { api.call(HttpMethod.GET, "capture/tasks/$taskId/bundle", JsonObject.serializer()).toString() }

    /** Records the acknowledgement and both consents at once. The server refuses anything that is no longer current. */
    suspend fun consent(taskId: String, bindingVersion: Int, consentDocumentId: String, scenesDocumentId: String): Task =
        device.command {
            api.call(
                HttpMethod.POST, "capture/tasks/$taskId/consent", Task.serializer(),
                query = locale(),
                body = buildJsonObject {
                    put("binding_version", bindingVersion)
                    put("consent_document_id", consentDocumentId)
                    put("prohibited_scenes_document_id", scenesDocumentId)
                    put("minimum_age_confirmed", true)
                },
            )
        }

    /** Null when nothing is published. The caller compares the id, because a newer version may have replaced [reference]. */
    suspend fun legalDocument(reference: LegalReference): LegalDocument? = try {
        api.call(
            HttpMethod.GET, "global/legal/${reference.kind}", LegalDocument.serializer(),
            query = mapOf("country" to reference.countryCode, "locale" to reference.locale),
        )
    } catch (e: ApiException.Rejected) {
        if (e.status == 404) null else throw e
    }

    @Serializable
    private data class TaskPage(val items: List<TaskSummary>, @SerialName("next_cursor") val nextCursor: String? = null)
}
