package ai.egvox.capture

import ai.egvox.capture.core.upload.send
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.device.VideoMode
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import androidx.annotation.StringRes
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** From the task list to the preparation checklist, against answers with the shapes of the C3 contract. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class, qualifiers = "w411dp-h891dp")
class TaskFlowTest {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val tasks = FakeTasks(backend)
    private val platform = FakePlatform()
    private lateinit var container: AppContainer

    @After fun stop() = scope.cancel()

    private fun text(@StringRes id: Int, vararg arguments: Any) =
        ApplicationProvider.getApplicationContext<Application>().getString(id, *arguments)

    private fun waitFor(text: String) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }

    private fun waitFor(@StringRes id: Int) = waitFor(text(id))
    private fun tap(@StringRes id: Int) = compose.onNodeWithText(text(id)).performClick()

    private fun signIn(keys: Map<String, ByteArray> = BundleFixture.keys, settled: Boolean = true) {
        container = testContainer(backend, platform, scope, keys)
        container.start()
        compose.setContent { CaptureTheme { CaptureRoot(container) } }
        waitFor(R.string.signin_subtitle)
        compose.onNodeWithText(text(R.string.signin_email_label)).performTextInput("user-a@example.com")
        compose.onNodeWithText(text(R.string.signin_password_label)).performTextInput("password")
        compose.onAllNodes(hasText(text(R.string.signin_action))).let { it[it.fetchSemanticsNodes().lastIndex] }.performClick()
        if (settled) waitFor(R.string.device_registered)
    }

    private fun openTask() {
        tap(R.string.nav_tasks)
        waitFor(FakeTasks.TITLE)
        compose.onNodeWithText(FakeTasks.TITLE).performClick()
        waitFor(R.string.task_section_goal)
    }

    private fun waitUntilEnabled(@StringRes id: Int) = compose.waitUntil(10_000) {
        runCatching { compose.onNodeWithText(text(id)).assertIsEnabled() }.isSuccess
    }

    private fun agree() {
        waitFor(R.string.consent_action)
        val button = compose.onNodeWithText(text(R.string.consent_action))
        button.assertIsNotEnabled()
        val rules = compose.onNodeWithText(text(R.string.consent_checkbox))
        rules.assertIsOff().performClick()
        button.assertIsNotEnabled()
        compose.onNodeWithText(text(R.string.consent_age_checkbox, "21")).assertIsOff().performClick()
        waitUntilEnabled(R.string.consent_action)
        button.performClick()
    }

    /** The recorder takes up the first frame on its own thread; a real camera goes on reporting, the fake one reports once. */
    private fun waitUntilRecording() = compose.waitUntil(10_000) { !container.account.value!!.recorder.state.value.starting }

    @Test
    fun `a contributor reserves, consents, passes the phone check and records`() {
        signIn()
        openTask()
        waitUntilEnabled(R.string.task_take)
        tap(R.string.task_take)
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
        agree()
        waitFor(R.string.compat_ok)
        tap(R.string.action_continue)
        repeat(3) {
            waitFor(R.string.headstrap_title)
            tap(R.string.action_continue)
        }
        waitFor(R.string.preflight_mounting_confirm)
        compose.onNodeWithText(text(R.string.preflight_start)).assertIsNotEnabled()
        compose.onNodeWithText(text(R.string.preflight_mounting_confirm)).performScrollTo().performClick()
        waitUntilEnabled(R.string.preflight_start)
        assertNotNull(platform.camera.opened)

        tap(R.string.preflight_start)
        waitFor(R.string.countdown_title)
        tap(R.string.action_cancel)
        waitUntilEnabled(R.string.preflight_start)
        tap(R.string.preflight_start)
        waitFor(R.string.countdown_title)
        assertNull(platform.camera.segment)
        tap(R.string.preflight_start)
        compose.waitUntil(10_000) { platform.camera.segment != null }
        platform.camera.segment!!.run {
            listener.started(platform.clock.elapsedUs())
            waitUntilRecording()
            film(1_000)
        }
        val stop = hasContentDescription(text(R.string.record_hold_to_stop))
        compose.waitUntil(10_000) { compose.onAllNodes(stop).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(stop).performTouchInput { down(center); advanceEventTime(700); up() }
        compose.waitForIdle()
        assertNotNull("Letting go early keeps recording", platform.camera.segment)
        compose.onNode(stop).performTouchInput { down(center); advanceEventTime(1_200); up() }
        waitFor(R.string.review_title)

        tap(R.string.review_retake)
        waitFor(R.string.review_discard_title)
        compose.onNode(hasText(text(R.string.review_discard_action)) and hasAnyAncestor(isDialog())).performClick()
        waitFor(R.string.preflight_mounting_confirm)
        assertEquals(
            """{"binding_version":3,"consent_document_id":"doc-consent","prohibited_scenes_document_id":"doc-scenes","minimum_age_confirmed":true}""",
            backend.bodies["POST /api/v1/capture/tasks/${FakeTasks.ID}/consent"],
        )
    }

    @Test
    fun `an interrupted recording is shown first when the app opens, also without the server`() {
        platform.interrupted("user-a", FakeTasks.ID)
        backend.replies["GET /api/v1/capture/tasks/${FakeTasks.ID}"] = 500 to "{}"
        signIn(settled = false)
        waitFor(R.string.record_interrupted_title)
        compose.onNodeWithText(text(R.string.record_interrupted_call)).assertExists()
        tap(R.string.record_finish)
        waitFor(R.string.review_title)
    }

    @Test
    fun `a reviewed recording is sent, waits for Wi-Fi and gives way to a new reservation`() {
        val server = FakeUploads(backend)
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.CELLULAR)
        platform.staged("user-a", FakeTasks.ID)
        signIn()
        tap(R.string.nav_production)
        waitFor(R.string.review_title)
        tap(R.string.review_title)
        waitFor(R.string.review_send_note)
        tap(R.string.review_send)
        waitFor(R.string.upload_reason_wifi)
        compose.onNodeWithText(text(R.string.review_discard_action)).assertExists()
        assertEquals(0, server.recordings.size)

        compose.onAllNodes(hasText(text(R.string.nav_tasks)))[0].performClick()
        waitFor(FakeTasks.TITLE)
        compose.onNodeWithText(FakeTasks.TITLE).performClick()
        waitUntilEnabled(R.string.task_take)
        tap(R.string.task_take)
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
        waitFor(R.string.consent_checkbox)
        repeat(2) { compose.onNodeWithContentDescription(text(R.string.action_back)).performClick() }

        tap(R.string.nav_production)
        tap(R.string.upload_change_network)
        waitFor(R.string.upload_mobile_body)
        tap(R.string.upload_mobile_action)
        waitFor(R.string.production_empty_title)
        tap(R.string.production_segment_status)
        waitFor(R.string.upload_state_uploaded)
        assertEquals(1, server.recordings.size)
    }

    @Test
    fun `signing out with recordings offers the queue first`() {
        FakeUploads(backend)
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.NONE)
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        // The person has just signed in again, so the phone says that nothing was lost.
        waitFor(R.string.pending_restored_title)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        tapFar(R.string.signout_action)
        waitFor(text(R.string.signout_pending_body, "1"))
        tap(R.string.signout_open_uploads)
        waitFor(R.string.upload_reason_offline)
        assertEquals(1, platform.stored("user-a").size)

        tap(R.string.nav_home)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        tapFar(R.string.signout_action)
        tap(R.string.signout_delete)
        waitFor(R.string.signin_subtitle)
        assertEquals(0, platform.stored("user-a").size)
    }

    private fun tapFar(@StringRes id: Int) = compose.onNodeWithText(text(id)).performScrollTo().performClick()

    @Test
    fun `a refusal names every reason and lets the recording be thrown away`() {
        FakeUploads(backend).refusals += 403 to
            """"code":"task_not_eligible","reasons":["identity_not_verified","work_order_not_active"]"""
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        tap(R.string.nav_production)
        waitFor(R.string.upload_retry)
        compose.onNodeWithText(
            text(R.string.ineligible_identity_not_verified) + "\n" + text(R.string.ineligible_work_order_not_active),
        ).assertExists()
        tap(R.string.review_discard_action)
        compose.onNode(hasText(text(R.string.review_discard_action)) and hasAnyAncestor(isDialog())).performClick()
        waitFor(R.string.production_empty_title)
    }

    @Test
    fun `reasons and unpublished country rules keep a task from being taken`() {
        tasks.reasons = listOf("identity_not_verified", "a_new_reason")
        tasks.legalPublished = false
        signIn()
        openTask()
        waitFor(R.string.ineligible_title)
        waitFor(text(R.string.ineligible_identity_not_verified) + "\n" + text(R.string.error_task_not_eligible))
        waitFor(R.string.consent_legal_missing_title)
        compose.onNodeWithText(text(R.string.task_take)).assertIsNotEnabled()
    }

    @Test
    fun `prohibited scenes can be read before taking the task`() {
        signIn()
        openTask()
        compose.onNodeWithText(text(R.string.task_section_prohibited)).performScrollTo().performClick()
        waitFor("Test document capture_prohibited_scenes")
    }

    @Test
    fun `without published documents there is nothing to agree to`() {
        tasks.reserve()
        tasks.legalPublished = false
        signIn()
        openTask()
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
        waitFor(R.string.consent_legal_missing_title)
        compose.onNodeWithText(text(R.string.consent_action)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.consent_checkbox)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.task_release)).assertExists()
    }

    @Test
    fun `instructions that do not verify stop the preparation`() {
        tasks.reserve()
        tasks.accepted = true
        signIn(keys = emptyMap())
        tap(R.string.nav_record)
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
        waitFor(R.string.error_profile_signature_invalid)
        compose.onNodeWithText(text(R.string.action_continue)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.preflight_storage)).assertDoesNotExist()
    }

    @Test
    fun `an unsuitable phone holds back this task only`() {
        tasks.reserve()
        tasks.accepted = true
        platform.modes = listOf(VideoMode(1280, 720, 30, "h264"))
        signIn()
        tap(R.string.nav_record)
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
        waitFor(R.string.compat_blocked)
        compose.onNodeWithText(text(R.string.action_continue)).assertDoesNotExist()
        tap(R.string.record_no_task_action)
        waitFor(FakeTasks.TITLE)
    }

    @Test
    fun `releasing asks first and gives the slot back`() {
        tasks.reserve()
        signIn()
        openTask()
        waitUntilEnabled(R.string.task_release)
        tap(R.string.task_release)
        waitFor(R.string.task_release_title)
        compose.onAllNodes(hasText(text(R.string.task_release)))[1].performClick()
        waitFor(R.string.task_take)
    }

    @Test
    fun `a stopped reservation explains itself without other reasons`() {
        tasks.reserve(state = "REVOKED_BY_OPS")
        tasks.reasons = listOf("window_not_open")
        signIn()
        openTask()
        waitFor(R.string.task_stopped_title)
        compose.onNodeWithText(text(R.string.ineligible_title)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.task_take)).assertDoesNotExist()
    }

    @Test
    fun `offline shows the saved list with its time and refuses to reserve`() {
        signIn()
        openTask()
        waitUntilEnabled(R.string.task_take)
        backend.offline = true
        tap(R.string.task_take)
        waitFor(R.string.error_network_title)
        compose.onNodeWithText(text(R.string.nav_tasks)).assertDoesNotExist()
        assertFalse(backend.requests.isEmpty())
    }

    @Test
    fun `recording needs a reservation`() {
        signIn()
        tap(R.string.nav_record)
        waitFor(R.string.record_no_task_title)
        compose.onNodeWithText(text(R.string.task_prepare)).assertDoesNotExist()
        tap(R.string.record_no_task_action)
        waitFor(FakeTasks.TITLE)
        compose.onNodeWithText(FakeTasks.TITLE).performScrollTo()
    }
}
