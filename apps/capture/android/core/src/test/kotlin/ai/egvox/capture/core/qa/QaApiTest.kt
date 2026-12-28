package ai.egvox.capture.core.qa

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.json
import ai.egvox.capture.core.net.wireJson
import ai.egvox.capture.core.upload.RecordingApi
import java.time.Instant
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class QaApiTest {
    @get:Rule val fixture = ApiFixture()

    private val device by lazy {
        DeviceSession(DeviceRegistrar(DeviceApi(fixture.api)) {
            DeviceInput("i", "android", "m", "16", "0.1.0", DeviceCapabilities(emptyList(), false, emptyList()))
        })
    }
    private val qa by lazy { QaApi(fixture.api, device) }

    private fun reply(status: Int, body: String) = fixture.server.enqueue(json(status, body))
    private fun next() = fixture.server.takeRequest()
    private fun registered() = reply(200, """{"id":"d1","install_id":"i","model":"m","last_seen_at":"x"}""")

    private fun detail(state: String = "SERVER_REGISTERED", verified: Boolean = true, qa: String = QUIET) = """{"id":"r1",
        "client_recording_id":"c1","task_id":"t1","task_title":"Task","work_order_id":"w1","reservation_id":"s1","capture_session_id":"x",
        "state":"$state","sha256_verified":$verified,"pending_uploads":[],"media_file_id":"m1","media_version_id":null,"last_event_seq":0,
        "reason_codes":[],"created_at":"2026-12-28T00:00:00.000Z","updated_at":"2026-12-28T00:00:00.000Z",
        "technical_outcome":"fail","technical_results":[{"check":"fps"}],"qa":$qa}"""

    private fun read(state: String = "SERVER_REGISTERED", verified: Boolean = true, qa: String = QUIET) =
        wireJson.decodeFromString(RecordingDetail.serializer(), detail(state, verified, qa))

    private fun decided(decision: String, review: String = "finalized", dispute: String = "null", limit: String = "2") =
        """{"can_submit":false,"review":{"id":"v1","item_id":"i1","status":"$review","submitted_at":"2026-12-28T01:00:00.000Z",
        "due_at":"2026-12-31T01:00:00.000Z"},"decision":{"decision":"$decision","reason_codes":["blur"],"notes":"N",
        "evidence":[{"at_ms":null,"note":"all"},{"at_ms":65000,"note":"here"}],"decided_at":"2026-12-29T01:00:00.000Z"},
        "dispute":$dispute,"revisions_used":1,"revision_limit":$limit,"record_again_until":null}"""

    private fun dispute(status: String, mine: Boolean) = """{"id":"p1","status":"$status","includes_recording":$mine}"""

    @Test
    fun `the detail names this phone, and automatic results are dropped`() = runTest {
        fixture.sessions.restore()
        registered()
        reply(200, detail())
        val detail = qa.recording("r1")
        next()
        assertEquals("/api/v1/capture/recordings/r1", next().target)
        assertEquals("s1", detail.reservationId)
        assertFalse("technical" in wireJson.encodeToString(RecordingDetail.serializer(), detail))
    }

    @Test
    fun `reasons include the inactive codes`() = runTest {
        fixture.sessions.restore()
        reply(200, """{"items":[{"code":"blur","layer":"video","label_en":"Blurred","label_id":"Buram","decisions":[],"status":"inactive","sort_order":1}]}""")
        assertEquals("Buram", qa.reasonCodes().single().labelId)
        assertEquals("/api/v1/qa/reason-codes?include_inactive=true", next().target)
    }

    @Test
    fun `commands send exactly what the existing routes take`() = runTest {
        fixture.sessions.restore()
        reply(201, """{"id":"v1","status":"submitted","items":2,"technical":{"pass":0}}""")
        reply(200, """{"id":"v1","status":"withdrawn"}""")
        reply(201, """{"id":"p1","status":"opened","items":1}""")
        qa.submit("w1", "k1", listOf("m1", "m2"), "key-12345")
        qa.withdraw("v1")
        qa.dispute(read(qa = decided("rework")).qa.review!!, "rework_request", "A claim of enough letters", "key-67890")

        val submit = next()
        assertEquals("/api/v1/work-orders/w1/qa/reviews", submit.target)
        assertEquals("key-12345", submit.headers["Idempotency-Key"])
        assertEquals(Json.parseToJsonElement("""{"milestone_id":"k1","media_file_ids":["m1","m2"]}"""), Json.parseToJsonElement(submit.body!!.utf8()))
        assertEquals("/api/v1/qa/reviews/v1/withdraw", next().target)
        val dispute = next()
        assertEquals("/api/v1/qa/disputes", dispute.target)
        assertEquals("key-67890", dispute.headers["Idempotency-Key"])
        assertEquals(
            Json.parseToJsonElement("""{"review_id":"v1","category":"rework_request","claim":"A claim of enough letters","item_ids":["i1"]}"""),
            Json.parseToJsonElement(dispute.body!!.utf8()),
        )
    }

    @Test
    fun `only pending milestones can be chosen, in their order`() = runTest {
        fixture.sessions.restore()
        reply(200, """{"milestones":[{"id":"b","sequence":2,"title":"B","status":"pending","amount_minor":5},
            {"id":"a","sequence":1,"title":"A","status":"pending"},{"id":"o","sequence":0,"title":"O","status":"superseded"}],
            "eligible_files":[{"media_file_id":"m1","title":"f","duration_ms":60000}],"totals":{}}""")
        val work = qa.workOrder("w1")
        assertEquals("/api/v1/work-orders/w1/qa", next().target)
        assertEquals(listOf("a", "b"), work.openMilestones.map { it.id })
        assertEquals(60_000L, work.eligibleFiles.single().durationMs)
    }

    @Test
    fun `the list reads a server with and without the C10 fields`() = runTest {
        fixture.sessions.restore()
        registered()
        val base = """"client_recording_id":"c","task_id":"t","state":"ACCEPTED","sha256_verified":true,"created_at":"2026-12-28T00:00:00.000Z""""
        reply(200, """{"items":[{"id":"r1",$base},{"id":"r2",$base,"updated_at":"2026-12-29T00:00:00.000Z","media_file_id":"m",
            "task_title":"T","work_order_id":"w","can_submit":true}],"next_cursor":null}""")
        val (old, new) = RecordingApi(fixture.api, device).list()
        assertNull(old.taskTitle)
        assertFalse(old.canSubmit)
        assertEquals(old.createdAt, old.updatedAt)
        assertEquals("T", new.taskTitle)
        assertTrue(new.canSubmit)
    }

    @Test
    fun `the timeline follows the server`() {
        fun steps(detail: RecordingDetail) = detail.timeline().values.toList()
        val done = StepState.Done()
        val (active, ready, waiting, failed) = listOf(StepState.Active, StepState.Ready, StepState.Waiting, StepState.Failed)
        assertEquals(listOf(active, waiting, waiting, waiting), steps(read("UPLOADED", verified = false)))
        assertEquals(listOf(done, active, waiting, waiting), steps(read()))
        assertEquals(listOf(done, active, waiting, waiting), steps(read("A_STATE_OF_TOMORROW")))
        assertEquals(listOf(done, done, ready, waiting), steps(read(qa = QUIET.replace("false", "true"))))
        assertEquals(listOf(done, done, active, waiting), steps(read("QA_PENDING")))
        assertEquals(listOf(done, failed, waiting, waiting), steps(read("PROCESSING_FAILED")))
        assertEquals(listOf(QaStep.RESULT), read("DISCARDED_BY_USER", verified = false).timeline().keys.toList())
        assertEquals(listOf(QaStep.VALIDATION, QaStep.RESULT), read("POLICY_BLOCKED").timeline().keys.toList())
        val at = StepState.Done(Instant.parse("2026-12-29T01:00:00Z"))
        assertEquals(listOf(done, done, done, at), steps(read("ACCEPTED", qa = decided("accepted"))))
    }

    @Test
    fun `a dispute is offered only on a final batch without an open dispute`() {
        fun category(decision: String, review: String = "finalized", dispute: String = "null") =
            read(qa = decided(decision, review, dispute)).qa.disputeCategory
        assertEquals("rework_request", category("rework"))
        assertEquals("rejection", category("rejected"))
        assertNull(category("accepted"))
        assertNull(category("rejected", review = "in_review"))
        for (open in listOf("opened", "evidence_requested", "under_review", "decision_proposed", "appealed")) {
            assertNull(category("rejected", dispute = dispute(open, false)))
        }
        for (closed in listOf("resolved", "withdrawn")) assertEquals("rejection", category("rejected", dispute = dispute(closed, true)))
        assertNull(read().qa.disputeCategory)
    }

    @Test
    fun `an answer is asked only of the one who is in the dispute`() {
        fun needs(status: String, mine: Boolean) = read(qa = decided("rejected", dispute = dispute(status, mine))).qa.dispute!!.needsReply
        assertTrue(needs("evidence_requested", true))
        assertTrue(needs("decision_proposed", true))
        assertFalse(needs("decision_proposed", false))
        assertFalse(needs("under_review", true))
    }

    @Test
    fun `revisions are counted only when the Work Order limits them`() {
        assertEquals(1, read(qa = decided("rework")).qa.revisionsLeft)
        assertEquals(0, read(qa = decided("rework", limit = "0")).qa.revisionsLeft)
        assertNull(read(qa = decided("rework", limit = "null")).qa.revisionsLeft)
    }

    private companion object {
        const val QUIET = """{"can_submit":false,"review":null,"decision":null,"dispute":null,"revisions_used":0,"revision_limit":null,"record_again_until":null}"""
    }
}
