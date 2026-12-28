package ai.egvox.capture.core.qa

import ai.egvox.capture.core.task.UtcTime
import java.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * One recording with its place in human QA (FR-C-65). Everything here is what the server says; the app decides nothing.
 * Results of automatic checks are not part of it, also when an answer carries them.
 */
@Serializable
data class RecordingDetail(
    val id: String,
    @SerialName("task_id") val taskId: String,
    @SerialName("task_title") val taskTitle: String? = null,
    @SerialName("work_order_id") val workOrderId: String,
    @SerialName("reservation_id") val reservationId: String,
    val state: String,
    @SerialName("sha256_verified") val verified: Boolean,
    @SerialName("media_file_id") val mediaFileId: String? = null,
    @SerialName("reason_codes") val reasonCodes: List<String> = emptyList(),
    @SerialName("created_at") val createdAt: UtcTime,
    val qa: Qa,
) {
    @Serializable
    data class Qa(
        @SerialName("can_submit") val canSubmit: Boolean,
        val review: Review? = null,
        val decision: Decision? = null,
        val dispute: Dispute? = null,
        @SerialName("revisions_used") val revisionsUsed: Int = 0,
        @SerialName("revision_limit") val revisionLimit: Int? = null,
        @SerialName("record_again_until") val recordAgainUntil: UtcTime? = null,
    ) {
        val revisionsLeft: Int? get() = revisionLimit?.let { (it - revisionsUsed).coerceAtLeast(0) }

        /** What a dispute about this decision is called, or null while none can be opened. */
        val disputeCategory: String?
            get() = when {
                review?.status != "finalized" || dispute?.open == true -> null
                else -> when (decision?.decision) {
                    Decision.REWORK -> "rework_request"
                    Decision.REJECTED -> "rejection"
                    else -> null
                }
            }
    }

    @Serializable
    data class Review(
        val id: String,
        @SerialName("item_id") val itemId: String,
        val status: String,
        @SerialName("submitted_at") val submittedAt: UtcTime,
        @SerialName("due_at") val dueAt: UtcTime,
    )

    @Serializable
    data class Decision(
        val decision: String,
        @SerialName("reason_codes") val reasonCodes: List<String> = emptyList(),
        val notes: String? = null,
        val evidence: List<Evidence> = emptyList(),
        @SerialName("decided_at") val decidedAt: UtcTime,
    ) {
        companion object {
            const val ACCEPTED = "accepted"
            const val REWORK = "rework"
            const val REJECTED = "rejected"
        }
    }

    /** [atMs] is the place in the video, or null when the whole recording is meant. */
    @Serializable
    data class Evidence(@SerialName("at_ms") val atMs: Long? = null, val note: String)

    @Serializable
    data class Dispute(
        val id: String,
        val status: String,
        @SerialName("includes_recording") val includesRecording: Boolean,
    ) {
        val open: Boolean get() = status != "resolved" && status != "withdrawn"

        /** The other side or EgvoX waits for an answer, which only the website can give. */
        val needsReply: Boolean get() = includesRecording && (status == "evidence_requested" || status == "decision_proposed")
    }
}

/** The four steps a contributor sees, in this order. */
enum class QaStep { VALIDATION, PROCESSING, QA, RESULT }

sealed interface StepState {
    /** [at] only when the server has named the time. */
    data class Done(val at: Instant? = null) : StepState
    data object Active : StepState

    /** Waits for the contributor to send the recording to QA. */
    data object Ready : StepState
    data object Waiting : StepState

    /** Did not finish. Nobody has to do anything; EgvoX tries again. */
    data object Failed : StepState
}

/** The steps to show. A recording that ended early has only the ones that were done, because the others will not come. */
fun RecordingDetail.timeline(): Map<QaStep, StepState> {
    val done = StepState.Done()
    val checked = if (verified) done else StepState.Waiting
    val waiting = StepState.Waiting
    val steps = when {
        qa.decision != null -> listOf(done, done, done, StepState.Done(qa.decision.decidedAt))
        qa.review != null || state == "QA_PENDING" || state == "REVIEW_REQUIRED" -> listOf(done, done, StepState.Active, waiting)
        qa.canSubmit -> listOf(done, done, StepState.Ready, waiting)
        state == "PROCESSING_FAILED" -> listOf(checked, StepState.Failed, waiting, waiting)
        // Ended without a decision of a person; the state says how.
        state in ENDED -> listOf(checked, waiting, waiting, done)
        verified -> listOf(done, StepState.Active, waiting, waiting)
        else -> listOf(StepState.Active, waiting, waiting, waiting)
    }
    val all = QaStep.entries.zip(steps).toMap()
    return if (steps.last() is StepState.Done) all.filterValues { it is StepState.Done } else all
}

private val ENDED = setOf("ACCEPTED", "REVISION_REQUIRED", "REJECTED", "POLICY_BLOCKED", "DISCARDED_BY_USER")
