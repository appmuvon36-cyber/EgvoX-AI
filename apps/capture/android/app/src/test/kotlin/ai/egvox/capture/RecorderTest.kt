package ai.egvox.capture

import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.Outage
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.record.ObjectMoment
import ai.egvox.capture.core.record.PromptMoment
import ai.egvox.capture.core.record.QualityMoment
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.task.ThermalState
import ai.egvox.capture.record.Prompter
import ai.egvox.capture.record.Recorder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RecorderTest {
    private val platform = FakePlatform()
    private val camera = platform.camera
    private val clock = platform.clock
    private var scope = CoroutineScope(SupervisorJob())
    private var recorder = openRecorder()

    private val terms = RecordingTerms("task", "res", "profile", "spec", true, minDurationMs = 10_000, maxDurationMs = 60_000)
    private val settings = CaptureSettings(1920, 1080, 30, "h264", false, true, 1, true)

    private fun openRecorder() = platform.openRecorder("user", scope, Dispatchers.IO)

    @After fun stop() = scope.cancel()

    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(20_000) { block() } }

    private suspend fun reach(state: RecordingState): RecordingLog =
        recorder.state.first { it.of("res")?.state == state }.of("res")!!

    private suspend fun until(condition: () -> Boolean) {
        while (!condition()) delay(5)
    }

    private suspend fun record(ms: Long = 20_000) {
        recorder.openCamera(settings)
        recorder.start(terms, settings)
        film(ms)
    }

    private suspend fun film(ms: Long) {
        until { camera.segment != null && recorder.state.value.starting }
        camera.segment!!.listener.started(clock.elapsedUs())
        reach(RecordingState.RECORDING)
        clock.ms += ms
        camera.segment!!.film(ms)
    }

    /** The process ends without any warning. */
    private fun die() {
        scope.cancel()
        camera.segment = null
        scope = CoroutineScope(SupervisorJob())
        recorder = openRecorder()
    }

    @Test
    fun `a recording runs from the first frame to the encrypted file`() = test {
        record(20_000)
        assertEquals(20_000, recorder.state.value.runningMs)
        recorder.finish(recorder.state.value.running!!.id)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        assertEquals(listOf("recording_started", "recording_finalized"), done.events.map { it.type }.filter { "thermal" !in it })
        assertEquals(20_000, done.result!!.durationMs)
        assertNull(camera.opened)
        recorder.discard(done.id)
        recorder.state.first { it.recordings.isEmpty() }
        assertEquals(0, platform.recordingRoot.walk().count { it.isFile })
    }

    @Test
    fun `leaving the app pauses with the right reason, and the gap stays on the clock`() = test {
        record(20_000)
        recorder.leave()
        assertEquals(Interruption.APP_BACKGROUNDED, reach(RecordingState.PAUSED_INTERRUPTED).interruption)
        clock.ms += 7_000
        recorder.resume(recorder.state.value.of("res")!!.id)
        film(5_000)
        platform.phone = platform.phone.copy(inCall = true)
        recorder.leave()
        val paused = reach(RecordingState.PAUSED_INTERRUPTED)
        assertEquals(Interruption.INCOMING_CALL, paused.interruption)
        assertEquals(25_000, paused.savedMs)
        assertEquals(27_000, paused.segments[1].startOffsetMs)
        assertEquals("7000", paused.events.first { it.type == "interruption_ended" }.data["gap_ms"].toString())
    }

    @Test
    fun `the longest duration ends the recording by itself`() = test {
        record(60_000)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        assertEquals(60_000, done.savedMs)
        assertFalse(done.endedBySize)
    }

    @Test
    fun `a video that gets too large to send ends like the longest duration`() = test {
        val limited = terms.copy(maxVideoBytes = 30_000_000)
        assertEquals(27_000, recorder.longestMs(limited, settings))
        assertEquals("the task is shorter", 60_000, recorder.longestMs(terms, settings))
        recorder.openCamera(settings)
        recorder.start(limited, settings)
        film(20_000)
        camera.segment!!.film(26_000, 26_000_000)
        assertEquals(RecordingState.RECORDING, recorder.state.value.of("res")!!.state)
        camera.segment!!.film(27_000, 27_000_000)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        assertTrue(done.endedBySize)
        assertEquals(emptyList<Interruption>(), done.interruptions())
        assertEquals(27_000, done.savedMs)
    }

    @Test
    fun `a closed app keeps what was filmed and can go on, but not after a restart of the phone`() = test {
        record(20_000)
        platform.finalizer.measured = 19_000
        die()
        val saved = reach(RecordingState.PAUSED_INTERRUPTED)
        assertEquals(Interruption.PROCESS_KILLED, saved.interruption)
        assertEquals(19_000, saved.savedMs)
        assertTrue(saved.canResume(clock))
        clock.boot = 2
        assertFalse(saved.canResume(clock))
        recorder.finish(saved.id)
        reach(RecordingState.STAGED_ENCRYPTED)
    }

    @Test
    fun `a full storage and a hot phone stop the recording, warnings come before`() = test {
        platform.phone = platform.phone.copy(thermalState = ThermalState.SERIOUS, batteryLow = true)
        record(20_000)
        recorder.state.first { it.alert == Recorder.Alert.Temperature }
        platform.phone = platform.phone.copy(thermalState = ThermalState.NOMINAL)
        recorder.state.first { it.alert == Recorder.Alert.Battery }
        platform.phone = platform.phone.copy(thermalState = ThermalState.CRITICAL)
        val hot = reach(RecordingState.PAUSED_INTERRUPTED)
        assertEquals(Interruption.THERMAL_CRITICAL, hot.interruption)
        assertEquals(3, hot.events.count { it.type == "thermal_state_changed" })

        platform.phone = platform.phone.copy(thermalState = ThermalState.NOMINAL)
        recorder.resume(hot.id)
        film(1_000)
        camera.writable = false
        platform.finalizer.measured = 900
        camera.segment!!.listener.failed(Interruption.STORAGE_FULL)
        val full = reach(RecordingState.PAUSED_INTERRUPTED)
        assertEquals(Interruption.STORAGE_FULL, full.interruption)
        assertEquals(20_900, full.savedMs)
    }

    @Test
    fun `a camera that is taken away pauses, a broken encoder still leaves the saved part`() = test {
        record(20_000)
        camera.lose()
        val paused = reach(RecordingState.PAUSED_INTERRUPTED)
        assertEquals(Interruption.CAMERA_UNAVAILABLE, paused.interruption)
        recorder.resume(paused.id)
        film(2_000)
        camera.segment!!.listener.failed(null)
        assertEquals(22_000, reach(RecordingState.RECORDING_FAILED).savedMs)
        platform.finalizer.broken = true
        recorder.finish(paused.id)
        reach(RecordingState.FINALIZE_FAILED)
        platform.finalizer.broken = false
        recorder.finish(paused.id)
        reach(RecordingState.STAGED_ENCRYPTED)
    }

    @Test
    fun `without a first frame there is no recording`() = test {
        recorder.openCamera(settings)
        camera.available = false
        recorder.start(terms, settings)
        recorder.state.first { it.cameraLost }
        assertTrue(recorder.state.value.recordings.isEmpty())
        camera.available = true
        recorder.start(terms, settings)
        until { camera.segment != null }
        recorder.leave()
        recorder.state.first { it.recordings.isEmpty() && !it.starting }
        die()
        assertTrue(recorder.state.first { it.loaded }.recordings.isEmpty())
    }

    private fun RecordingLog.prompts() = events.filter { "prompt" in it.type || it.type == "guidance_degraded" }
        .map { event -> event.data.filterKeys { it != "catalog_version_id" }.values.joinToString(" ") { it.toString().replace("\"", "") } }

    @Test
    fun `prompts are spoken, felt and logged, and a failure is announced`() = test {
        val prompter = platform.prompter
        recorder.openCamera(settings)
        recorder.start(terms.copy(guidance = GuidanceFixture.terms, prompts = GuidanceFixture.prompts), settings)
        until { camera.segment != null && recorder.state.value.starting }
        val listener = camera.segment!!.listener
        val zero = clock.elapsedUs()
        listener.started(zero)
        assertEquals(true, recorder.state.first { it.guidance != null }.voice)
        listener.detected(GuidanceFixture.objects(zero, "panel"))
        clock.ms += 1_000
        listener.detected(GuidanceFixture.objects(zero + 1_000_000, "panel"))
        val shown = recorder.state.first { it.prompt != null }.prompt!!
        assertTrue(shown.spoken)
        assertEquals(listOf("Target object is not visible."), prompter.said)
        assertEquals(1, prompter.vibrations)

        // The failure cuts it off, and the late end of the first one does not end the second.
        camera.segment!!.film(20_000)
        clock.ms += 6_000
        val first = prompter.end
        listener.failed(Interruption.STORAGE_FULL)
        val paused = recorder.state.first { state -> state.of("res")!!.prompts().size == 2 }
        first()
        assertNull(paused.prompt)
        assertEquals(listOf("target_object_not_visible [voice,visual,haptic]", "stopped [voice,visual,haptic]"), paused.of("res")!!.prompts())
        recorder.finish(paused.of("res")!!.id)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        assertEquals(listOf("target_object_not_visible", "stopped"), done.moments().filterIsInstance<PromptMoment>().map { it.key })
    }

    @Test
    fun `a dark picture is asked about, logged, and marked in the video`() = test {
        recorder.openCamera(settings)
        recorder.start(terms.copy(quality = GuidanceFixture.quality, prompts = GuidanceFixture.prompts), settings)
        until { camera.segment != null && recorder.state.value.starting }
        assertEquals(GuidanceFixture.quality, camera.segment!!.quality)
        // The camera was open without the checks and had to be opened again.
        assertEquals(GuidanceFixture.quality, camera.checks)
        val listener = camera.segment!!.listener
        val zero = clock.elapsedUs()
        fun dark(ms: Long, bad: Boolean?) {
            clock.ms = maxOf(clock.ms, (zero / 1_000) + ms)
            listener.checked(QualityResult(QualityCheck.TOO_DARK, bad, zero + ms * 1_000))
        }
        listener.started(zero)
        reach(RecordingState.RECORDING)
        dark(0, true)
        dark(1_000, true)
        assertEquals("too_dark", recorder.state.first { it.prompt != null }.prompt!!.prompt.key)
        dark(1_500, null)
        dark(2_000, false)
        dark(2_300, false)
        recorder.state.first { it.prompt == null }
        camera.segment!!.film(20_000)
        clock.ms += 20_000
        recorder.finish(recorder.state.value.running!!.id)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        val logged = done.events.filter { "quality" in it.type }.map { "${it.type} ${it.data}" }
        assertEquals(
            listOf("quality_warning {\"kind\":\"too_dark\"}", "quality_recovered {\"kind\":\"too_dark\",\"warning_ms\":1300}"), logged,
        )
        assertEquals(listOf("too_dark", "too_dark"), done.moments().map { if (it is QualityMoment) it.check.wire else (it as PromptMoment).key })
    }

    @Test
    fun `without a voice the prompt is still shown and felt, and leaving the app says nothing`() = test {
        platform.prompter.speech = Prompter.Speech.NO_VOICE
        recorder.openCamera(settings)
        recorder.start(terms.copy(guidance = GuidanceFixture.terms, prompts = GuidanceFixture.prompts), settings)
        until { camera.segment != null && recorder.state.value.starting }
        val listener = camera.segment!!.listener
        val zero = clock.elapsedUs()
        listener.started(zero)
        listener.detected(GuidanceFixture.objects(zero, "panel"))
        clock.ms += 1_000
        listener.detected(GuidanceFixture.objects(zero + 1_000_000, "panel"))
        assertFalse(recorder.state.first { it.prompt != null }.prompt!!.spoken)
        recorder.leave()
        assertEquals(listOf("voice_unavailable", "target_object_not_visible [visual,haptic]"), reach(RecordingState.PAUSED_INTERRUPTED).prompts())
        assertEquals(1, platform.prompter.vibrations)
    }

    @Test
    fun `advice is logged with the recording and never stops it`() = test {
        val advised = terms.copy(guidance = GuidanceFixture.terms)
        recorder.openCamera(settings)
        recorder.start(advised, settings)
        until { camera.segment != null && recorder.state.value.starting }
        val listener = camera.segment!!.listener
        val zero = clock.elapsedUs()
        listener.started(zero)
        recorder.state.first { it.guidance != null }
        listener.detected(GuidanceFixture.objects(zero, "wrench", "panel"))
        clock.ms += 2_000
        listener.detected(GuidanceFixture.objects(zero + 1_000_000, "panel"))
        listener.detected(GuidanceFixture.objects(zero + 2_000_000, "panel"))
        listener.detected(DetectorReport.Unavailable(zero + 2_500_000, Outage.INFERENCE_FAILED))
        recorder.state.first { it.guidance?.outage != null }
        camera.segment!!.film(20_000)
        clock.ms += 18_000
        recorder.finish(recorder.state.value.running!!.id)
        val done = reach(RecordingState.STAGED_ENCRYPTED)
        assertNull(recorder.state.value.guidance)
        assertEquals(
            listOf("recording_started", "object_missing", "guidance_degraded", "recording_finalized"),
            done.events.map { it.type }.filter { "thermal" !in it },
        )
        assertEquals(listOf(ObjectMoment("wrench", true, 2_000)), done.moments())
        // A detector that reports after the end changes nothing.
        listener.detected(GuidanceFixture.objects(zero + 3_000_000))
        delay(100)
        assertEquals(done.events, recorder.state.value.of("res")!!.events)
    }

    @Test
    fun `a second recording for the same reservation is refused`() = test {
        record()
        recorder.finish(recorder.state.value.running!!.id)
        val first = reach(RecordingState.STAGED_ENCRYPTED)
        recorder.start(terms, settings)
        recorder.discardTest()
        delay(100)
        assertNull(camera.segment)
        assertEquals(listOf(first.id), recorder.state.value.recordings.map { it.id })
    }

    @Test
    fun `a test lasts five seconds and disappears with the screen`() = test {
        recorder.openCamera(settings)
        recorder.test()
        until { camera.segment != null }
        assertNull(camera.segment!!.files.measurements)
        camera.segment!!.film(4_990)
        assertEquals(Recorder.Test.RECORDING, recorder.state.value.test)
        camera.segment!!.film(5_010)
        recorder.state.first { it.test == Recorder.Test.READY }
        assertNotNull(recorder.state.value)
        assertTrue(recorder.state.value.recordings.isEmpty())
        recorder.leave()
        recorder.state.first { it.test == Recorder.Test.NONE }
        assertEquals(0, platform.recordingRoot.walk().count { it.isFile })
    }
}
