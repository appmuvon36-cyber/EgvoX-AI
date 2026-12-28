package ai.egvox.capture

import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.BundleFixture.stamp
import java.time.Instant
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Recordings on the server and their human QA, as the C10 contract describes them. Exists only in tests. */
class FakeQa(private val backend: FakeBackend) {
    val uploads = FakeUploads(backend)

    /** The parts of `qa` of the first recording, as JSON. */
    var canSubmit = true
    var review = "null"
    var decision = "null"
    var dispute = "null"
    var revisionLimit = "2"
    var recordAgainUntil: Instant? = null
    var reservation = BundleFixture.reservation.id
    var reasonCodes = emptyList<String>()
    var milestones = listOf("k1" to "Synthetic milestone")
    var unitBasis = "duration"

    /** The next answers to commands instead of carrying them out. */
    val answers = ArrayDeque<Pair<Int, String>>()

    val first get() = uploads.recordings[0]

    init {
        for (number in 0..1) {
            uploads.recordings += FakeUploads.Recording("00000000-0000-4000-9000-00000000010$number",
                buildJsonObject { put("client_recording_id", "00000000-0000-4000-8000-00000000010$number") })
            uploads.confirm(uploads.recordings[number], "video", "sidecar")
        }
        uploads.taskId = FakeTasks.ID
        uploads.extras = {
            ""","task_title":"${title(it)}","work_order_id":"$WORK","can_submit":${canSubmit || it !== first},
               "media_file_id":"${media(it)}","updated_at":"2026-12-28T0${uploads.recordings.indexOf(it)}:00:00.000Z""""
        }
        uploads.detail = { recording ->
            200 to uploads.json(recording).trim().dropLast(1) + ""","reservation_id":"$reservation",
                "reason_codes":[${reasonCodes.joinToString(",") { "\"$it\"" }}],"technical_outcome":"fail",
                "qa":{"can_submit":$canSubmit,"review":$review,"decision":$decision,"dispute":$dispute,"revisions_used":1,
                "revision_limit":$revisionLimit,"record_again_until":${recordAgainUntil?.let { "\"${stamp(it)}\"" }}}}"""
        }
        backend.replies["GET /api/v1/qa/reason-codes"] = 200 to """{"items":[{"code":"object_missing","label_en":"The test object is not visible",
            "label_id":"Objek uji tidak terlihat"}]}"""
        backend.dynamic["GET /api/v1/work-orders/$WORK/qa"] = {
            val files = uploads.recordings.filter { canSubmit || it !== first }.map(::media) + "marketplace-file"
            200 to """{"terms":{"unit_basis":"$unitBasis"},"milestones":[${milestones.withIndex().joinToString(",") { (i, m) ->
                """{"id":"${m.first}","sequence":${i + 1},"title":"${m.second}","status":"pending"}""" }}],
                "eligible_files":[${files.joinToString(",") { """{"media_file_id":"$it","title":"f","duration_ms":128000}""" }}]}"""
        }
        command(SUBMIT) { submitted() }
        command(WITHDRAW) {
            review = "null"
            canSubmit = true
            first.state = "SERVER_REGISTERED"
        }
        command(DISPUTE) { dispute = disputed("opened") }
    }

    private fun command(route: String, change: () -> Unit) {
        backend.dynamic[route] = {
            answers.removeFirstOrNull() ?: run {
                change()
                201 to """{"id":"v1","status":"ok"}"""
            }
        }
    }

    fun submitted(status: String = "submitted") {
        canSubmit = false
        first.state = "QA_PENDING"
        review = """{"id":"v1","item_id":"i1","status":"$status","submitted_at":"2026-12-28T03:00:00.000Z","due_at":"2026-12-31T03:00:00.000Z"}"""
    }

    fun decide(value: String, reasons: String = "\"object_missing\",\"code_of_tomorrow\"") {
        submitted("finalized")
        first.state = mapOf("accepted" to "ACCEPTED", "rework" to "REVISION_REQUIRED", "rejected" to "REJECTED").getValue(value)
        decision = """{"decision":"$value","reason_codes":[$reasons],"notes":"Synthetic note from a reviewer. https://example.com",
            "evidence":[{"at_ms":65000,"note":"Synthetic evidence"},{"at_ms":null,"note":"Synthetic remark"}],
            "decided_at":"2026-12-29T03:00:00.000Z"}"""
    }

    fun disputed(status: String, mine: Boolean = true) = """{"id":"p1","status":"$status","includes_recording":$mine}"""

    fun title(recording: FakeUploads.Recording) = "Synthetic task ${uploads.recordings.indexOf(recording) + 1}"
    fun media(recording: FakeUploads.Recording) = "media-${uploads.recordings.indexOf(recording)}"

    companion object {
        val WORK = BundleFixture.reservation.workOrderId
        val SUBMIT = "POST /api/v1/work-orders/$WORK/qa/reviews"
        const val WITHDRAW = "POST /api/v1/qa/reviews/v1/withdraw"
        const val DISPUTE = "POST /api/v1/qa/disputes"
        const val CONFLICT = """{"error":{"code":"HTTP_ERROR","message":"m","details":{}},"request_id":"r-9"}"""
    }
}
