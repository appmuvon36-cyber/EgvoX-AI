package ai.egvox.capture

import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.performScrollToNode
import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.GuidanceTerms
import ai.egvox.capture.core.prompt.PromptTerms
import ai.egvox.capture.core.model.Outage
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.upload.send
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.UploadProblem
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.ThermalState
import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.Assert.assertFalse
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Draws every screen in both languages, light and dark, at 200% text and lying on its side. Images go to build/screens. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenLayoutTest(private val name: String, private val qualifiers: String, private val fontScale: Float) {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val tasks = FakeTasks(backend)
    private val platform = FakePlatform()
    private val container by lazy { testContainer(backend, platform, scope) }

    @Before
    fun configure() {
        RuntimeEnvironment.setQualifiers(qualifiers)
        RuntimeEnvironment.setFontScale(fontScale)
    }

    @After fun stop() = scope.cancel()

    private fun text(id: Int, vararg arguments: Any) =
        ApplicationProvider.getApplicationContext<Application>().getString(id, *arguments)

    private fun waitFor(id: Int) = waitFor(text(id))

    private fun waitFor(text: String) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }

    private fun draw(screen: String, node: SemanticsNodeInteraction = compose.onRoot()) {
        val file = File("build/screens/$name-$screen.png").apply { parentFile!!.mkdirs() }
        file.outputStream().use {
            node.captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun signIn(drawing: Boolean = false) {
        container.start()
        compose.setContent { CaptureTheme { CaptureRoot(container) } }
        waitFor(R.string.signin_subtitle)
        if (drawing) draw("1-signin")
        compose.onNodeWithText(text(R.string.signin_email_label)).performScrollTo().performTextInput("user-a@example.com")
        compose.onNodeWithText(text(R.string.signin_password_label)).performScrollTo().performTextInput("password")
        val button = hasText(text(R.string.signin_action)) and
            SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button) and
            SemanticsMatcher.keyIsDefined(SemanticsActions.OnClick)
        compose.onNode(button).performScrollTo().assertIsDisplayed().performClick()
    }

    /** Tabs carry a text label or, when it does not fit, the same name for screen readers. */
    private fun openTab(id: Int) {
        val name = text(id)
        val labelled = compose.onAllNodes(hasText(name)).fetchSemanticsNodes().isNotEmpty()
        (if (labelled) compose.onNodeWithText(name) else compose.onNodeWithContentDescription(name)).performClick()
    }

    /** Bottom buttons stay in place at normal text size and scroll with the content at large text. */
    private fun reach(id: Int) = compose.onNodeWithText(text(id)).also {
        if (runCatching { it.assertIsDisplayed() }.isFailure) it.performScrollTo()
        it.assertIsDisplayed()
    }

    private fun tap(id: Int) = reach(id).performClick()

    /** The recorder takes up the first frame on its own thread; a real camera goes on reporting, the fake one reports once. */
    private fun waitUntilRecording() = compose.waitUntil(10_000) { !container.account.value!!.recorder.state.value.starting }

    private fun openTask() {
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_tasks)
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(FakeTasks.TITLE)).fetchSemanticsNodes().isNotEmpty() }
        draw("10-tasks")
        compose.onNodeWithText(FakeTasks.TITLE).performScrollTo().performClick()
        waitFor(R.string.task_section_goal)
    }

    private fun openPreparation() {
        openTask()
        waitFor(R.string.task_prepare)
        tap(R.string.task_prepare)
    }

    @Test
    fun `task that cannot be taken`() {
        tasks.reasons = listOf("identity_not_verified", "country_not_allowed")
        openTask()
        waitFor(R.string.ineligible_title)
        draw("11-ineligible")
    }

    @Test
    fun `task, consent and home with a reservation`() {
        tasks.reserve()
        openTask()
        waitFor(R.string.task_prepare)
        draw("12-reserved")
        tap(R.string.task_prepare)
        waitFor(R.string.consent_checkbox)
        draw("13-consent")
        reach(R.string.consent_action)
        draw("14-consent-end")
        repeat(2) { compose.onNodeWithContentDescription(text(R.string.action_back)).performScrollTo().performClick() }
        openTab(R.string.nav_home)
        waitFor(R.string.home_active_task)
        draw("15-home-active")
    }

    @Test
    fun `consent without published documents`() {
        tasks.reserve()
        tasks.legalPublished = false
        openPreparation()
        waitFor(R.string.consent_legal_missing_title)
        draw("16-consent-missing")
        reach(R.string.task_release)
    }

    @Test
    fun `phone that does not fit the task`() {
        tasks.reserve()
        tasks.accepted = true
        platform.modes = emptyList()
        openPreparation()
        waitFor(R.string.compat_blocked)
        draw("17-phone-blocked")
        reach(R.string.task_release)
    }

    @Test
    fun `phone check, permission, mounting and checklist`() {
        tasks.reserve()
        tasks.accepted = true
        platform.phone = platform.phone.copy(cameraAllowed = false)
        openPreparation()
        waitFor(R.string.compat_ok)
        draw("18-phone-ready")
        tap(R.string.action_continue)
        waitFor(R.string.permission_camera_title)
        draw("19-camera-permission")
        platform.phone = platform.phone.copy(cameraAllowed = true)
        waitFor(R.string.headstrap_title)
        draw("20-mounting")
        tap(R.string.headstrap_skip)
        waitFor(R.string.preflight_storage)
        draw("21-checklist")
        reach(R.string.preflight_mounting_confirm).performClick()
        waitUntilEnabled(R.string.preflight_start)
        reach(R.string.preflight_storage)
        draw("23-checklist-ready")
        tap(R.string.preflight_start)
        waitFor(R.string.countdown_title)
        draw("24-countdown")
    }

    @Test
    fun `a video size limit that shortens the task, or leaves no room for it`() {
        // At 1 MB per second: 40 seconds less the reserve, between the shortest and the longest of the profile.
        tasks.maxVideoBytes = 40_000_000
        openChecklist()
        waitFor(text(R.string.preflight_max_length, formatLength(37_000)))
        compose.onNodeWithText(text(R.string.preflight_blocked_length)).assertDoesNotExist()
        reach(R.string.preflight_storage)
        compose.onNodeWithText(text(R.string.preflight_max_length, formatLength(37_000))).performScrollTo()
        draw("22-size-limit")
        platform.camera.bytesPerSecond = 20_000_000
        compose.onNodeWithContentDescription(text(R.string.action_back)).performScrollTo().performClick()
        tap(R.string.task_prepare)
        waitFor(R.string.compat_ok)
        tap(R.string.action_continue)
        waitFor(R.string.preflight_blocked_length)
        reach(R.string.preflight_mounting_confirm).performClick()
        reach(R.string.preflight_start).assertIsNotEnabled()
        draw("22-size-blocked")
        tap(R.string.record_no_task_action)
        waitFor(FakeTasks.TITLE)
    }

    private fun openChecklist() {
        tasks.reserve()
        tasks.accepted = true
        platform.mountingTutorialSeen = true
        openPreparation()
        waitFor(R.string.compat_ok)
        tap(R.string.action_continue)
        waitFor(R.string.preflight_storage)
    }

    private fun waitUntilEnabled(id: Int) = compose.waitUntil(10_000) {
        runCatching { compose.onNodeWithText(text(id)).assertIsEnabled() }.isSuccess
    }

    /** Starts from a stored recording, as after the app was closed: the recording screens do not need the task. */
    private fun openRecording(savedMs: Long = 42_000, guidance: GuidanceTerms? = null, prompts: PromptTerms? = null, quality: QualityRules? = null, maxVideoBytes: Long = 1_900_000_000) {
        tasks.reserve()
        tasks.accepted = true
        platform.interrupted("user-a", FakeTasks.ID, savedMs, guidance, prompts, quality, maxVideoBytes)
        signIn()
        waitFor(R.string.record_interrupted_title)
    }

    @Test
    fun `object guidance while recording, its outage and its marks in the review`() {
        openRecording(guidance = GuidanceFixture.crowded)
        tap(R.string.record_resume)
        compose.waitUntil(10_000) { platform.camera.segment != null }
        val listener = platform.camera.segment!!.listener
        val from = platform.clock.elapsedUs()
        listener.started(from)
        waitUntilRecording()
        platform.camera.segment!!.film(20_000)
        val others = arrayOf("wrench", "bolt", "gasket", "cover")
        listener.detected(GuidanceFixture.objects(from, "panel", *others))
        listener.detected(GuidanceFixture.hands(from, 2, nearEdge = true))
        listener.detected(GuidanceFixture.objects(from + 1_000_000, *others))
        listener.detected(GuidanceFixture.objects(from + 1_600_000, *others))
        val names = GuidanceFixture.crowded.labels
        fun name(key: String) = names.getValue(key).let { if (qualifiers.startsWith("in")) it.id else it.en }
        val missing = text(R.string.record_object_missing, name("panel"))
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(missing)).fetchSemanticsNodes().isNotEmpty() }
        // The gauge was never seen, and is missing after the same time; two or four objects fit, the rest is counted.
        val more = text(R.string.record_objects_more, if (fontScale > 1 || "land" in qualifiers) "4" else "2")
        for (shown in listOf(missing, text(R.string.record_hands_near_edge), text(R.string.advisory_label), more)) {
            compose.onNodeWithText(shown).assertIsDisplayed()
        }
        draw("44-guidance")
        listener.detected(DetectorReport.Unavailable(from + 2_000_000, Outage.THERMAL))
        waitFor(R.string.record_guidance_off)
        compose.onNodeWithText(missing).assertDoesNotExist()
        draw("45-guidance-off")
        platform.clock.ms += 20_000
        compose.onNodeWithContentDescription(text(R.string.record_hold_to_stop)).performClick()
        waitFor(R.string.record_stop_title)
        compose.onNodeWithText(text(R.string.record_stop_now)).performClick()
        waitFor(R.string.review_title)
        compose.onNodeWithText(text(R.string.advisory_note)).assertExists()
        compose.onNodeWithText(name("gauge")).performScrollTo().assertIsDisplayed()
        draw("46-review-marks")
    }

    @Test
    fun `a prompt while recording and its mark in the review`() {
        openRecording(guidance = GuidanceFixture.terms, prompts = GuidanceFixture.prompts, quality = GuidanceFixture.quality)
        tap(R.string.record_resume)
        compose.waitUntil(10_000) { platform.camera.segment != null }
        val listener = platform.camera.segment!!.listener
        val from = platform.clock.elapsedUs()
        listener.started(from)
        waitUntilRecording()
        platform.camera.segment!!.film(20_000)
        listener.detected(GuidanceFixture.objects(from, "wrench", "panel"))
        listener.detected(GuidanceFixture.hands(from, 2))
        listener.detected(GuidanceFixture.objects(from + 1_000_000, "wrench"))
        listener.detected(GuidanceFixture.objects(from + 1_600_000, "wrench"))
        val sentence = GuidanceFixture.prompts.prompts.first().text.let { if (qualifiers.startsWith("in")) it.id else it.en }
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(sentence)).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(sentence).assertIsDisplayed()
        compose.onNodeWithContentDescription(text(R.string.record_hold_to_stop)).assertIsDisplayed()
        draw("51-prompt")
        // One banner: the warning stays, and the prompt takes the place of its explanation.
        platform.phone = platform.phone.copy(thermalState = ThermalState.SERIOUS)
        waitFor(R.string.record_alert_temperature)
        compose.onNodeWithText(sentence, substring = true).assertIsDisplayed()
        compose.onNodeWithText(text(R.string.record_alert_temperature_body)).assertDoesNotExist()
        draw("54-prompt-with-alert")
        listener.checked(QualityResult(QualityCheck.TOO_DARK, true, from + 2_000_000))
        listener.checked(QualityResult(QualityCheck.TOO_DARK, true, from + 3_000_000))
        platform.clock.ms += 20_000
        compose.onNodeWithContentDescription(text(R.string.record_hold_to_stop)).performClick()
        waitFor(R.string.record_stop_title)
        compose.onNodeWithText(text(R.string.record_stop_now)).performClick()
        waitFor(R.string.review_title)
        compose.onNodeWithText(text(R.string.review_too_dark)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(sentence).performScrollTo().assertIsDisplayed()
        draw("52-review-prompt")
    }

    @Test
    fun `interrupted, running and finished recording`() {
        openRecording()
        draw("25-interrupted")
        reach(R.string.record_finish)
        tap(R.string.record_resume)
        compose.waitUntil(10_000) { platform.camera.segment != null }
        platform.camera.segment!!.run {
            listener.started(platform.clock.elapsedUs())
            waitUntilRecording()
            film(63_000)
        }
        val stop = hasContentDescription(text(R.string.record_hold_to_stop))
        compose.waitUntil(10_000) { compose.onAllNodes(stop).fetchSemanticsNodes().isNotEmpty() }
        platform.phone = platform.phone.copy(thermalState = ThermalState.SERIOUS)
        waitFor(R.string.record_alert_temperature)
        compose.onNode(stop).assertIsDisplayed()
        compose.onNodeWithContentDescription(text(R.string.record_status_a11y, formatLength(105_000))).assertIsDisplayed()
        draw("26-recording")
        compose.onNode(stop).performClick()
        waitFor(R.string.record_stop_title)
        draw("27-stop-dialog", compose.onNode(isDialog()))
        compose.onNodeWithText(text(R.string.record_stop_now)).performClick()
        waitFor(R.string.review_title)
        draw("28-review")
        reach(R.string.review_send_note)
        reach(R.string.review_send)
        draw("29-review-end")
        tap(R.string.review_discard_action)
        waitFor(R.string.review_discard_title)
        draw("30-discard-dialog", compose.onNode(isDialog()))
    }

    @Test
    fun `a recording that the size limit ended`() {
        openRecording(maxVideoBytes = 100_000_000)
        tap(R.string.record_resume)
        compose.waitUntil(10_000) { platform.camera.segment != null }
        platform.camera.segment!!.run {
            listener.started(platform.clock.elapsedUs())
            waitUntilRecording()
            film(50_000, bytes = 98_000_000)
        }
        waitFor(text(R.string.review_ended_size, formatLength(92_000)))
        draw("28-review-size")
    }

    @Test
    fun `recording that could not be completed`() {
        platform.finalizer.broken = true
        openRecording()
        tap(R.string.record_finish)
        waitFor(R.string.record_failed_title)
        draw("31-failed")
        reach(R.string.record_finish)
        reach(R.string.review_retake)
    }

    @Test
    fun `recording that failed without any video starts again without a question`() {
        platform.finalizer.broken = true
        openRecording(savedMs = 0)
        tap(R.string.record_finish)
        waitFor(R.string.record_failed_empty_body)
        draw("32-failed-empty")
        tap(R.string.review_retake)
        waitFor(R.string.compat_ok)
    }

    /** A list at 200% text shows one card at a time. */
    private fun scrollTo(id: Int) {
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text(id)))
        compose.onNodeWithText(text(id)).assertIsDisplayed()
    }

    @Test
    fun `upload queue, its question and the history`() {
        val server = FakeUploads(backend)
        server.stalled = true
        server.refusals += 409 to """"code":"slot_already_recorded""""
        val recordings = listOf(
            platform.staged("user-a", "task-1", 1) { it.send("res") },
            platform.staged("user-a", "task-2", 2) { it.send("res") },
            platform.staged("user-a", "task-3", 3) { it.send("res").to(RecordingState.UPLOAD_PAUSED) },
            platform.staged("user-a", "task-4", 4),
        )
        signIn()
        waitFor(R.string.pending_restored_title)
        compose.onNodeWithText(text(R.string.pending_restored_title)).performScrollTo()
        draw("33-home-restored")
        openTab(R.string.nav_production)
        compose.waitUntil(20_000) {
            val states = container.account.value!!.recorder.state.value.recordings.associate { it.id to it }
            states[recordings[0]]?.state == RecordingState.UPLOAD_FAILED && (states[recordings[1]]?.upload?.sentBytes ?: 0) > 1_000_000
        }
        waitFor(R.string.production_segment_status)
        scrollTo(R.string.upload_retry)
        draw("34-uploads")
        scrollTo(R.string.upload_resumable)
        draw("35-uploading")
        scrollTo(R.string.review_title)
        draw("36-uploads-end")
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.CELLULAR)
        compose.waitUntil(10_000) {
            runCatching { scrollTo(R.string.upload_change_network) }.isSuccess
        }
        draw("37-waiting-wifi")
        compose.onNodeWithText(text(R.string.upload_change_network)).performClick()
        waitFor(R.string.upload_mobile_body)
        draw("38-mobile-dialog", compose.onNode(isDialog()))
        compose.onNodeWithText(text(R.string.upload_wait_wifi)).performClick()
        server.stalled = false
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.WIFI)
        compose.waitUntil(20_000) { server.recordings.any { it.verified } }
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text(R.string.production_segment_status)))
        compose.onNodeWithText(text(R.string.production_segment_status)).performClick()
        waitFor(R.string.upload_state_uploaded)
        draw("39-history")
    }

    @Test
    fun `a file that broke after the server had registered it`() {
        FakeUploads(backend)
        platform.staged("user-a", FakeTasks.ID) {
            val sent = it.send("res").to(RecordingState.UPLOAD_FAILED)
            sent.copy(upload = sent.upload!!.copy(
                recordingId = "00000000-0000-4000-9000-000000000001", problem = UploadProblem(UploadProblem.FILE_DAMAGED)))
        }
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_production)
        waitFor(R.string.upload_state_unsendable)
        scrollTo(R.string.review_discard_action)
        compose.onNodeWithText(text(R.string.upload_damaged_discard_body)).assertExists()
        for (id in listOf(R.string.review_retake, R.string.upload_retry, R.string.settings_help)) {
            compose.onNodeWithText(text(id)).assertDoesNotExist()
        }
        draw("42-damaged")
    }

    @Test
    fun `a recording that the server ended without checking its files`() {
        val server = FakeUploads(backend)
        server.checks = false
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        waitFor(R.string.device_registered)
        compose.waitUntil(20_000) { container.account.value?.recorder?.state?.value?.recordings?.singleOrNull()?.state == RecordingState.UPLOADED }
        server.recordings.single().state = "POLICY_BLOCKED"
        openTab(R.string.nav_production)
        waitFor(R.string.upload_ended_body)
        scrollTo(R.string.review_discard_action)
        for (id in listOf(R.string.upload_state_verifying, R.string.upload_retry)) {
            compose.onNodeWithText(text(id)).assertDoesNotExist()
        }
        draw("43-ended")
        compose.onNodeWithText(text(R.string.review_discard_action)).performClick()
        waitFor(R.string.review_discard_title)
    }

    @Test
    fun `a recording that is too late`() {
        val server = FakeUploads(backend)
        server.refusals += 410 to """"code":"task_expired""""
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_production)
        waitFor(R.string.upload_too_late_body)
        scrollTo(R.string.review_discard_action)
        for (id in listOf(R.string.error_task_expired, R.string.upload_retry)) {
            compose.onNodeWithText(text(id)).assertDoesNotExist()
        }
        draw("47-too-late")
    }

    @Test
    fun `the deadline to send, and giving up a recording that waits`() {
        FakeUploads(backend)
        val until = Instant.parse("2027-01-02T08:30:00Z")
        tasks.acceptUntil = until
        tasks.reserve()
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.CELLULAR)
        platform.staged("user-a", FakeTasks.ID, reservationId = BundleFixture.reservation.id)
        openTask()
        compose.onNodeWithContentDescription(text(R.string.action_back)).performClick()
        openTab(R.string.nav_production)
        scrollTo(R.string.review_title)
        compose.onNodeWithText(text(R.string.review_title)).performClick()
        val deadline = text(R.string.upload_send_before, formatDate(until), formatTime(until))
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(deadline)).fetchSemanticsNodes().isNotEmpty() }
        draw("48-review-deadline")
        tap(R.string.review_send)
        waitFor(R.string.upload_reason_wifi)
        scrollTo(R.string.review_discard_action)
        draw("49-waiting")
        compose.onNodeWithText(text(R.string.review_discard_action)).performClick()
        waitFor(R.string.review_discard_title)
        compose.onNodeWithText(text(R.string.upload_discard_body, formatLength(128_000))).assertExists()
        draw("50-give-up-dialog", compose.onNode(isDialog()))
    }

    private fun openRecordingDetail(qa: FakeQa) {
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(qa.title(qa.first)))
        compose.onNodeWithText(qa.title(qa.first)).performClick()
        waitFor(R.string.production_step_validation)
        compose.waitForIdle()
    }

    private fun reopenDetail(qa: FakeQa) {
        compose.onNodeWithContentDescription(text(R.string.action_back)).performScrollTo().performClick()
        openRecordingDetail(qa)
    }

    private fun tapLast(id: Int) {
        val button = compose.onAllNodes(hasText(text(id))).onLast()
        compose.waitUntil(10_000) { runCatching { button.assertIsEnabled() }.isSuccess }
        if (runCatching { button.assertIsDisplayed() }.isFailure) button.performScrollTo()
        button.assertIsDisplayed().performClick()
    }

    @Test
    fun `human QA from sending to the result`() {
        val qa = FakeQa(backend)
        qa.unitBasis = "milestone"
        qa.milestones = listOf("k1" to "Synthetic milestone", "k2" to "Another synthetic milestone")
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_production)
        waitFor(R.string.production_segment_status)
        compose.onNodeWithText(text(R.string.production_segment_status)).performClick()
        waitFor(qa.title(qa.first))
        draw("54-status-list")
        openRecordingDetail(qa)
        draw("55-ready")
        tapLast(R.string.production_submit_action)
        waitFor(R.string.production_submit_select)
        draw("56-submit")
        compose.onNodeWithText("1. Synthetic milestone").performScrollTo().performClick()
        draw("57-submit-end")
        tapLast(R.string.production_submit_action)
        waitFor(R.string.production_withdraw_action)
        draw("58-in-qa")
        tapLast(R.string.production_withdraw_action)
        waitFor(R.string.production_withdraw_title)
        draw("59-withdraw-dialog", compose.onNode(isDialog()))
        compose.onNodeWithText(text(R.string.production_withdraw_keep)).performClick()

        qa.decide("rework")
        qa.recordAgainUntil = Instant.parse("2027-01-05T03:00:00Z")
        reopenDetail(qa)
        waitFor(R.string.production_reason_unknown)
        draw("60-revision")
        compose.onNodeWithText(text(R.string.production_dispute)).performScrollTo()
        draw("61-revision-end")
        tapLast(R.string.production_dispute)
        waitFor(R.string.production_dispute_claim)
        draw("62-dispute")
        compose.onNodeWithContentDescription(text(R.string.action_back)).performScrollTo().performClick()
        qa.recordAgainUntil = null
        qa.decide("rejected")
        qa.dispute = qa.disputed("evidence_requested")
        reopenDetail(qa)
        waitFor(R.string.production_dispute_reply)
        draw("63-rejected")
        compose.onNodeWithText(text(R.string.production_dispute_reply)).performScrollTo()
        draw("64-rejected-end")
        qa.dispute = "null"
        qa.review = "null"
        qa.decision = "null"
        qa.reasonCodes = listOf("object_missing")
        qa.first.state = "POLICY_BLOCKED"
        reopenDetail(qa)
        waitFor(R.string.production_result_policy)
        compose.onNodeWithText(text(R.string.production_step_waiting)).assertDoesNotExist()
        draw("68-policy")
        qa.reasonCodes = emptyList()
        qa.decide("accepted")
        reopenDetail(qa)
        waitFor(R.string.production_result_accepted)
        draw("65-accepted")
        compose.onNodeWithContentDescription(text(R.string.action_back)).performScrollTo().performClick()
        openTab(R.string.nav_home)
        waitFor(R.string.home_latest_qa)
        compose.onNodeWithText(qa.title(qa.first)).performScrollTo()
        draw("66-home-results")
    }

    @Test
    fun `a replacement that has to wait for another slot`() {
        FakeUploads(backend).refusals += 409 to """"code":"other_slot_open""""
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_production)
        waitFor(R.string.error_other_slot_open)
        compose.onNodeWithText(text(R.string.upload_state_unsent)).assertExists()
        compose.onNodeWithText(text(R.string.upload_state_retry)).assertDoesNotExist()
        for (id in listOf(R.string.upload_retry, R.string.review_discard_action)) scrollTo(id)
        draw("67-other-slot")
    }

    @Test
    fun `settings and sign-out with recordings`() {
        FakeUploads(backend)
        platform.phone = platform.phone.copy(network = PhoneReadings.Network.CELLULAR)
        platform.staged("user-a", FakeTasks.ID) { it.send("res") }
        signIn()
        waitFor(R.string.device_registered)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performScrollTo().performClick()
        waitFor(R.string.settings_storage)
        reach(R.string.settings_storage)
        draw("40-settings-storage")
        reach(R.string.settings_voice_volume)
        draw("53-settings-voice")
        tap(R.string.settings_voice)
        compose.onNodeWithText(text(R.string.settings_voice_volume)).assertDoesNotExist()
        assertFalse(platform.voice.voiceOn)
        tap(R.string.signout_action)
        waitFor(R.string.signout_delete)
        for (id in listOf(R.string.signout_open_uploads, R.string.signout_delete)) {
            compose.onNodeWithText(text(id)).assertIsDisplayed()
        }
        draw("41-signout-pending", compose.onNode(isDialog()))
    }

    @Test
    fun `record tab without a reservation`() {
        signIn()
        waitFor(R.string.device_registered)
        openTab(R.string.nav_record)
        waitFor(R.string.record_no_task_title)
        draw("22-record-empty")
    }

    @Test
    fun `security code screen`() {
        backend.signInAs("user-a", factors = """[{"id":"f1","factor_type":"totp","status":"verified"}]""")
        signIn()
        waitFor(R.string.mfa_title)
        draw("5-mfa")
        compose.onNodeWithText(text(R.string.action_cancel)).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `revoked phone screen`() {
        backend.replies["POST /api/v1/capture/devices"] = 409 to """{"error":{"code":"device_revoked","message":"Revoked"}}"""
        signIn()
        waitFor(R.string.device_revoked_title)
        draw("6-revoked")
        compose.onNodeWithText(text(R.string.settings_help)).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `registered phones and their confirmation`() {
        signIn()
        waitFor(R.string.device_registered)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        compose.onNodeWithText(text(R.string.settings_devices)).performScrollTo().performClick()
        waitFor(R.string.settings_device_this)
        draw("7-devices")
        compose.onNodeWithText(text(R.string.settings_device_revoke)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.settings_device_revoke_body)).assertIsDisplayed()
        draw("8-revoke-dialog", compose.onNode(isDialog()))
    }

    private fun phone(id: String, platform: String, brand: String, name: String, tested: Boolean) =
        """{"id":"$id","platform":"$platform","brand":"$brand","name":"$name","recommendation":"recommended",
            "camera_note":{"en":"Synthetic camera note","id":"Catatan kamera sintetis"},"verification":"${if (tested) "team_tested" else "published_specs"}"}"""

    private fun openDevices() {
        waitFor(R.string.device_registered)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        compose.onNodeWithText(text(R.string.settings_devices)).performScrollTo().performClick()
        waitFor(R.string.settings_device_this)
    }

    @Test
    fun `recommended phones, and what this phone is`() {
        val known = phone("m1", "android", "Brand A", "Phone One", tested = true)
        backend.replies["POST /api/v1/capture/devices"] = 200 to backend.device("d1", known)
        backend.replies["GET /api/v1/capture/devices"] =
            200 to """{"items":[${backend.device("d1", known)},${backend.device("d2", "null")}],"next_cursor":null}"""
        backend.replies["GET /api/v1/capture/phone-models"] = 200 to
            """{"items":[$known,${phone("m2", "android", "Brand A", "Phone Two", tested = false)},${phone("m3", "android", "Brand B", "Phone Three", tested = false)}]}"""
        signIn()
        waitFor("Brand A Phone One")
        openDevices()
        draw("70-devices-known")
        reach(R.string.phone_recommended)
        tap(R.string.phones_action)
        waitFor(R.string.phones_title)
        waitFor("Phone One")
        draw("71-phones")
        compose.onNodeWithText(text(R.string.phones_iphone)).performClick()
        waitFor(R.string.phones_empty)
    }

    @Test
    fun `a phone outside the list is told that it can still record`() {
        backend.replies["POST /api/v1/capture/devices"] = 200 to backend.device(BundleFixture.DEVICE, "null")
        backend.replies["GET /api/v1/capture/devices"] = 200 to """{"items":[${backend.device(BundleFixture.DEVICE, "null")}],"next_cursor":null}"""
        backend.replies["GET /api/v1/capture/phone-models"] = 200 to """{"items":[]}"""
        tasks.reserve()
        tasks.accepted = true
        platform.modes = emptyList()
        openPreparation()
        waitFor(R.string.compat_blocked)
        tap(R.string.phones_action)
        waitFor(R.string.phones_empty)
    }

    @Test
    fun `a phone outside the list in the account`() {
        backend.replies["POST /api/v1/capture/devices"] = 200 to backend.device("d1", "null")
        backend.replies["GET /api/v1/capture/devices"] = 200 to """{"items":[${backend.device("d1", "null")}],"next_cursor":null}"""
        signIn()
        openDevices()
        waitFor(R.string.phone_not_listed)
        draw("72-device-not-listed")
    }

    private fun openEarnings(): FakeEarnings {
        val earnings = FakeEarnings(backend)
        signIn()
        waitFor(R.string.home_balance_available)
        draw("80-home-balance")
        openTab(R.string.nav_earnings)
        waitFor(R.string.earnings_account)
        return earnings
    }

    @Test
    fun `balances, history and one earning`() {
        openEarnings()
        draw("81-earnings")
        scrollTo(R.string.earnings_history)
        draw("82-history")
        scrollTo(R.string.earnings_referral)
        draw("83-history-end")
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text(R.string.earnings_status_waiting)))
        compose.onNodeWithText(text(R.string.earnings_status_waiting)).performClick()
        waitFor(R.string.earnings_shared_amount)
        draw("84-earning")
        reach(R.string.earnings_reason_release_waiting)
        draw("85-earning-reason")
    }

    @Test
    fun `withdrawing, its question and what stands in the way`() {
        val earnings = openEarnings()
        val withdraw = hasText(text(R.string.earnings_withdraw)) and SemanticsMatcher.keyIsDefined(SemanticsActions.OnClick)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(withdraw)
        compose.waitUntil(10_000) { runCatching { compose.onNode(withdraw).assertIsEnabled() }.isSuccess }
        compose.onNode(withdraw).performClick()
        waitFor(R.string.withdraw_history)
        compose.onNodeWithText(text(R.string.withdraw_amount, "IDR"), substring = true).performScrollTo().performTextInput("1")
        compose.waitUntil(10_000) { runCatching { compose.onNode(withdraw).assertIsEnabled() }.isSuccess }
        if (runCatching { compose.onNode(withdraw).assertIsDisplayed() }.isFailure) compose.onNode(withdraw).performScrollTo()
        compose.onNode(withdraw).performClick()
        draw("90-withdraw")
        compose.onNodeWithText(text(R.string.withdraw_amount, "IDR"), substring = true).performScrollTo().performTextInput("00000")
        if (runCatching { compose.onNode(withdraw).assertIsDisplayed() }.isFailure) compose.onNode(withdraw).performScrollTo()
        compose.onNode(withdraw).performClick()
        waitFor(R.string.action_cancel)
        draw("91-withdraw-dialog", compose.onNode(isDialog()))
        compose.onNodeWithText(text(R.string.action_cancel)).performClick()
        earnings.eligible = false
        earnings.reasonCode = "payout_account_missing"
        earnings.payoutStatus = "queued"
        container.account.value!!.withdrawals("indonesia").refresh()
        waitFor(R.string.withdraw_block_account)
        draw("92-withdraw-blocked")
        reach(R.string.withdraw_cancel)
        draw("93-withdraw-history")
    }

    @Test
    fun `every action stays reachable`() {
        signIn(drawing = true)
        waitFor(R.string.device_registered)
        waitFor(R.string.verification_not_started)
        draw("2-home")
        compose.onNodeWithText(text(R.string.verification_action_web)).performScrollTo().assertIsDisplayed()

        openTab(R.string.nav_earnings)
        waitFor(R.string.feature_unavailable_title)
        compose.onNodeWithText(text(R.string.feature_unavailable_title)).assertIsDisplayed()
        draw("3-unavailable")
        openTab(R.string.nav_home)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        waitFor(R.string.profile_title)
        reach(R.string.settings_privacy)
        draw("4-account")
        compose.onNodeWithText(text(R.string.signout_action)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.signout_title)).assertIsDisplayed()
        draw("9-signout-dialog", compose.onNode(isDialog()))
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun cases() = listOf(
            arrayOf<Any>("id-light", "in-w360dp-h780dp-notnight-xhdpi", 1f),
            arrayOf<Any>("en-dark", "en-w360dp-h780dp-night-xhdpi", 1f),
            arrayOf<Any>("id-large", "in-w360dp-h780dp-notnight-xhdpi", 2f),
            arrayOf<Any>("en-wide", "en-w780dp-h360dp-land-notnight-xhdpi", 1f),
        )
    }
}
