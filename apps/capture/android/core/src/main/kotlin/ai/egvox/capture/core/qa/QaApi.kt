package ai.egvox.capture.core.qa

import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

@Serializable
data class ReasonCode(
    val code: String,
    @SerialName("label_en") val labelEn: String,
    @SerialName("label_id") val labelId: String,
)

/** The part of a Work Order's QA that is needed to send recordings. Its amounts are left out on purpose. */
@Serializable
data class WorkOrderQa(
    val milestones: List<Milestone> = emptyList(),
    @SerialName("eligible_files") val eligibleFiles: List<EligibleFile> = emptyList(),
    val terms: Terms = Terms(),
) {
    @Serializable
    data class Terms(@SerialName("unit_basis") val unitBasis: String? = null)

    /** A milestone is paid when all files of one batch are accepted. Otherwise each recording has its own entry in the ledger. */
    val paysMilestones: Boolean get() = terms.unitBasis == "milestone"

    val openMilestones: List<Milestone> get() = milestones.filter { it.status == "pending" }.sortedBy { it.sequence }
}

@Serializable
data class Milestone(val id: String, val sequence: Int, val title: String, val status: String)

/** A file that may be sent now. Files of the Marketplace are in this list too. */
@Serializable
data class EligibleFile(
    @SerialName("media_file_id") val mediaFileId: String,
    @SerialName("duration_ms") val durationMs: Long? = null,
)

/** Human QA of a recording (C10). It uses the same routes as the Marketplace, so there is one QA and one decision. */
class QaApi(private val api: ApiClient, private val device: DeviceSession) {

    suspend fun recording(id: String): RecordingDetail = device.command {
        api.call(HttpMethod.GET, "capture/recordings/$id", RecordingDetail.serializer())
    }

    /** Also the inactive codes: the ones that only the server sets are among them. */
    suspend fun reasonCodes(): List<ReasonCode> =
        api.call(HttpMethod.GET, "qa/reason-codes", ReasonCodes.serializer(), query = mapOf("include_inactive" to "true")).items

    suspend fun workOrder(id: String): WorkOrderQa = api.call(HttpMethod.GET, "work-orders/$id/qa", WorkOrderQa.serializer())

    suspend fun submit(workOrderId: String, milestoneId: String, mediaFileIds: List<String>, key: String) {
        api.call(
            HttpMethod.POST, "work-orders/$workOrderId/qa/reviews", Created.serializer(),
            buildJsonObject {
                put("milestone_id", milestoneId)
                putJsonArray("media_file_ids") { mediaFileIds.forEach { add(it) } }
            },
            idempotencyKey = key,
        )
    }

    /** Takes back everything that was sent together. */
    suspend fun withdraw(reviewId: String) {
        api.call(HttpMethod.POST, "qa/reviews/$reviewId/withdraw", Created.serializer())
    }

    suspend fun dispute(review: RecordingDetail.Review, category: String, claim: String, key: String) {
        api.call(
            HttpMethod.POST, "qa/disputes", Created.serializer(),
            buildJsonObject {
                put("review_id", review.id)
                put("category", category)
                put("claim", claim)
                putJsonArray("item_ids") { add(review.itemId) }
            },
            idempotencyKey = key,
        )
    }

    @Serializable
    private data class ReasonCodes(val items: List<ReasonCode>)

    @Serializable
    private data class Created(val id: String)

    companion object {
        /** The most files one batch takes. */
        const val MAX_FILES = 200
        val CLAIM_LENGTH = 20..4000
    }
}
