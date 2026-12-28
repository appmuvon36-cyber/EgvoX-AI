package ai.egvox.capture

import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import androidx.annotation.StringRes
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ApplicationProvider
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Human QA from the contributor's side, against answers with the shapes of the C10 contract. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class, qualifiers = "en-w411dp-h891dp")
class RecordingQaTest {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val tasks = FakeTasks(backend)
    private val qa = FakeQa(backend)
    private val platform = FakePlatform()

    @After fun stop() = scope.cancel()

    private fun text(@StringRes id: Int, vararg arguments: Any) =
        ApplicationProvider.getApplicationContext<Application>().getString(id, *arguments)

    private fun waitFor(text: String) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }

    private fun waitFor(@StringRes id: Int) = waitFor(text(id))
    private fun node(@StringRes id: Int) = compose.onNodeWithText(text(id))
    private fun absent(@StringRes vararg ids: Int) = ids.forEach { node(it).assertDoesNotExist() }

    /** The button of a form shares its text with the heading above it. */
    private fun button(@StringRes id: Int) = compose.onAllNodesWithText(text(id)).onLast()

    private fun tap(@StringRes id: Int) {
        compose.waitUntil(10_000) { runCatching { button(id).assertIsEnabled() }.isSuccess }
        runCatching { button(id).performScrollTo() }
        button(id).performClick()
    }

    private fun open(detail: Boolean = true) {
        val container = testContainer(backend, platform, scope)
        container.start()
        runBlocking {
            container.sessions.state.first { it is AuthState.SignedOut }
            container.sessions.signIn("user-a@example.com", "password")
            container.account.first { it != null }
        }
        compose.setContent { CaptureTheme { CaptureRoot(container) } }
        waitFor(R.string.device_registered)
        tap(R.string.nav_production)
        tap(R.string.production_segment_status)
        waitFor(qa.title(qa.first))
        if (detail) openDetail()
    }

    private fun openDetail() {
        compose.onNodeWithText(qa.title(qa.first)).performClick()
        waitFor(R.string.production_step_validation)
    }

    private fun back() = compose.onNodeWithContentDescription(text(R.string.action_back)).performClick()

    private fun lastBody(route: String) = Json.parseToJsonElement(backend.bodies.getValue(route))

    @Test
    fun `a recording is sent on its own`() {
        open()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_note)
        absent(R.string.production_submit_select, R.string.production_submit_together, R.string.production_submit_milestone)
        compose.onNodeWithText(qa.title(qa.uploads.recordings[1]), substring = true).assertDoesNotExist()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_withdraw_action)
        assertEquals(Json.parseToJsonElement("""{"milestone_id":"k1","media_file_ids":["media-0"]}"""), lastBody(FakeQa.SUBMIT))
    }

    @Test
    fun `recordings of a milestone are sent together, once, and can be withdrawn`() {
        qa.unitBasis = "milestone"
        open()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_select)
        waitFor(R.string.production_submit_together)
        compose.onAllNodes(isToggleable()).assertCountEquals(0)
        absent(R.string.production_submit_milestone)
        waitFor(R.string.production_submit_note)
        qa.answers += 503 to "{}"
        tap(R.string.production_submit_action)
        waitFor(R.string.error_server_title)
        tap(R.string.production_submit_action)
        waitFor(R.string.production_withdraw_action)
        assertEquals(Json.parseToJsonElement("""{"milestone_id":"k1","media_file_ids":["media-0","media-1"]}"""), lastBody(FakeQa.SUBMIT))
        val (lost, repeated) = backend.keys.getValue(FakeQa.SUBMIT)
        assertEquals(lost, repeated)

        val at = Instant.parse("2026-12-28T03:00:00Z")
        waitFor(text(R.string.production_submitted_at, formatDate(at), formatTime(at)))
        tap(R.string.production_withdraw_action)
        waitFor(R.string.production_withdraw_body)
        tap(R.string.production_withdraw_action)
        waitFor(R.string.production_submit_body)
        assertTrue(FakeQa.WITHDRAW in backend.requests)
    }

    @Test
    fun `one of several milestones is chosen by the person`() {
        qa.milestones = listOf("k1" to "First", "k2" to "Second")
        open()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_milestone)
        button(R.string.production_submit_action).assertIsNotEnabled()
        compose.onNodeWithText("2. Second").performClick()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_withdraw_action)
        assertEquals(Json.parseToJsonElement("""{"milestone_id":"k2","media_file_ids":["media-0"]}"""), lastBody(FakeQa.SUBMIT))
    }

    @Test
    fun `a refused submission says whether the status changed`() {
        open()
        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_note)
        qa.answers += 409 to FakeQa.CONFLICT
        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_blocked)

        tap(R.string.production_submit_action)
        waitFor(R.string.production_submit_note)
        qa.answers += 409 to FakeQa.CONFLICT
        qa.submitted("in_review")
        tap(R.string.production_submit_action)
        waitFor(R.string.production_status_changed)
        waitFor(R.string.production_result_review)
        absent(R.string.production_withdraw_action, R.string.production_submit_action, R.string.production_submit_blocked)
        val (first, second) = backend.keys.getValue(FakeQa.SUBMIT)
        assertNotEquals("a refused command is over", first, second)
    }

    @Test
    fun `a revision explains itself and leads to the same reservation`() {
        qa.decide("rework")
        qa.recordAgainUntil = Instant.parse("2027-01-05T03:00:00Z")
        tasks.accepted = true
        tasks.reserve("ACTIVE")
        open()
        waitFor(R.string.production_reason_title)
        waitFor("The test object is not visible")
        waitFor(R.string.production_reason_unknown)
        compose.onNodeWithText("code_of_tomorrow", substring = true).assertDoesNotExist()
        waitFor(text(R.string.production_evidence_at, "01:05"))
        waitFor(R.string.production_evidence_whole)
        waitFor(text(R.string.production_revisions_left, "1"))
        absent(R.string.production_no_replacement, R.string.production_rejected_final)

        qa.reservation = "00000000-0000-4000-8000-00000000dead"
        back()
        openDetail()
        tap(R.string.review_retake)
        waitFor(R.string.production_other_slot_first)
        absent(R.string.error_other_slot_open)

        qa.reservation = BundleFixture.reservation.id
        back()
        openDetail()
        tap(R.string.review_retake)
        waitFor(R.string.compat_ok)
        assertTrue("GET /api/v1/capture/tasks/${FakeTasks.ID}/bundle" in backend.requests)
        assertFalse(backend.requests.any { it.endsWith("/reservations") })
    }

    @Test
    fun `a revision that cannot be recorded again says so`() {
        qa.decide("rework")
        open()
        waitFor(R.string.production_no_replacement)
        absent(R.string.review_retake)
        compose.onNodeWithText(text(R.string.production_revisions_left, "").trim(), substring = true).assertDoesNotExist()
    }

    @Test
    fun `a rejection can be disputed, and what was written survives a conflict`() {
        qa.decide("rejected", reasons = "\"dispute_decision\"")
        open()
        waitFor(R.string.production_reason_dispute)
        waitFor(R.string.production_reason_heading)
        absent(R.string.production_reason_title)
        waitFor(R.string.production_rejected_final)
        tap(R.string.production_dispute)
        val field = compose.onNode(hasSetTextAction())
        field.performTextInput("   too short        ")
        button(R.string.production_dispute_send).assertIsNotEnabled()
        field.performTextInput("Synthetic claim for a test")
        qa.answers += 409 to FakeQa.CONFLICT
        tap(R.string.production_dispute_send)
        waitFor(R.string.production_status_changed)
        tap(R.string.production_dispute)
        compose.onNode(hasSetTextAction() and hasText("Synthetic claim for a test", substring = true)).assertExists()
        tap(R.string.production_dispute_send)
        waitFor(R.string.production_dispute_open)
        absent(R.string.production_dispute, R.string.production_dispute_reply, R.string.production_status_changed)
        val body = lastBody(FakeQa.DISPUTE).toString()
        assertTrue(""""review_id":"v1","category":"rejection"""" in body && """"item_ids":["i1"]""" in body)
    }

    @Test
    fun `an open dispute blocks another one, and an answer is given on the website`() {
        qa.decide("rejected")
        qa.dispute = qa.disputed("decision_proposed")
        open()
        waitFor(R.string.production_dispute_reply)
        absent(R.string.production_dispute)
        qa.dispute = qa.disputed("under_review", mine = false)
        back()
        openDetail()
        waitFor(R.string.production_dispute_other)
        absent(R.string.production_dispute, R.string.production_dispute_reply)
        qa.dispute = qa.disputed("resolved")
        back()
        openDetail()
        waitFor(R.string.production_dispute_closed)
        waitFor(R.string.production_dispute)
    }

    @Test
    fun `without a network the last status stays and nothing can be sent`() {
        open()
        // Enabled once the first visit has its whole answer. Leaving earlier would let the next visit use that answer.
        compose.waitUntil(10_000) { runCatching { button(R.string.production_submit_action).assertIsEnabled() }.isSuccess }
        back()
        backend.offline = true
        openDetail()
        waitFor(R.string.error_network_title)
        button(R.string.production_submit_action).assertIsNotEnabled()
        assertFalse(FakeQa.SUBMIT in backend.requests)
    }

    @Test
    fun `what waits for the person comes first, and Home shows results only when there are any`() {
        qa.submitted()
        open(detail = false)
        val (own, other) = qa.uploads.recordings.map { compose.onNodeWithText(qa.title(it)).fetchSemanticsNode().boundsInRoot.top }
        assertTrue("ready for QA is above", other < own)
        tap(R.string.nav_home)
        waitFor(R.string.device_registered)
        absent(R.string.home_latest_qa)
        qa.decide("accepted")
        tap(R.string.nav_tasks)
        tap(R.string.nav_home)
        waitFor(R.string.home_latest_qa)
        compose.onNodeWithText(qa.title(qa.first)).performScrollTo().performClick()
        waitFor(R.string.production_step_validation)
        waitFor(R.string.production_result_accepted)
        absent(R.string.production_dispute, R.string.production_reason_title, R.string.production_notes_title)
        val documents = platform.databases.last().cachedDocuments()
        val kept = runBlocking { listOf("tasks", "recordings", "recording:${qa.first.id}").filter { documents.get(it) == null } }
        assertEquals("the lists do not delete each other's copies", emptyList<String>(), kept)
        compose.onNode(hasContentDescription(text(R.string.action_back))).assertExists()
    }
}
