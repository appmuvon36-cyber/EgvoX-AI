package ai.egvox.capture.core.record

import ai.egvox.capture.core.record.RecordingState.*
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

val TERMS = RecordingTerms("t", "res", "p", "spec", landscape = true, minDurationMs = 1_000, maxDurationMs = 60_000)

val SETTINGS = CaptureSettings(1920, 1080, 30, "hevc", audio = false, imu = true, displayRotation = 1, clockAligned = true)

class RecordingLogTest {
    private class FakeClock : Clock {
        var elapsed = 50_000L
        var boot = 7
        var wall: Instant = Instant.parse("2027-01-01T00:00:00Z")
        override fun elapsedUs() = elapsed * 1_000
        override fun bootCount() = boot
        override fun now() = wall
        fun pass(ms: Long) { elapsed += ms; wall = wall.plusMillis(ms) }
    }

    private val clock = FakeClock()
    private val ready = RecordingLog("r", TERMS, SETTINGS, PREFLIGHT_PASSED)

    @Test
    fun `exactly the listed transitions are possible`() {
        val allowed = """
            CREATED PREFLIGHT_PASSED PREFLIGHT_FAILED TASK_EXPIRED DISCARDED_BY_USER
            PREFLIGHT_FAILED PREFLIGHT_PASSED PREFLIGHT_FAILED TASK_EXPIRED DISCARDED_BY_USER
            PREFLIGHT_PASSED RECORDING PREFLIGHT_FAILED RECORDING_FAILED TASK_EXPIRED DISCARDED_BY_USER
            RECORDING PAUSED_INTERRUPTED FINALIZING RECORDING_FAILED
            PAUSED_INTERRUPTED RECORDING FINALIZING RECORDING_FAILED DISCARDED_BY_USER
            RECORDING_FAILED FINALIZING DISCARDED_BY_USER
            FINALIZING STAGED_ENCRYPTED FINALIZE_FAILED
            FINALIZE_FAILED FINALIZING DISCARDED_BY_USER
            STAGED_ENCRYPTED UPLOAD_QUEUED DISCARDED_BY_USER
            UPLOAD_QUEUED UPLOADING UPLOAD_PAUSED UPLOAD_FAILED
            UPLOADING UPLOAD_QUEUED UPLOAD_PAUSED UPLOAD_FAILED UPLOADED CHECKSUM_MISMATCH
            UPLOAD_PAUSED UPLOAD_QUEUED
            UPLOAD_FAILED UPLOAD_QUEUED DISCARDED_BY_USER
            UPLOADED CHECKSUM_MISMATCH UPLOAD_FAILED
            CHECKSUM_MISMATCH UPLOAD_QUEUED
            TASK_EXPIRED
            DISCARDED_BY_USER
        """.trimIndent().lines().associate { line -> line.split(" ").let { it.first() to it.drop(1).toSet() } }
        for (from in RecordingState.entries) for (to in RecordingState.entries) {
            val log = RecordingLog("r", TERMS, SETTINGS, from)
            if (to.name in allowed.getValue(from.name)) {
                assertEquals(to, log.to(to).state)
            } else {
                assertThrows("$from to $to", IllegalStateException::class.java) { log.to(to) }
            }
        }
    }

    @Test
    fun `an interruption leaves a gap that the log names`() {
        var log = ready.begin(clock.elapsedUs(), clock)
        clock.pass(60_000)
        log = log.interrupt(Interruption.INCOMING_CALL, 59_900, clock)
        assertEquals(Interruption.INCOMING_CALL, log.interruption)
        clock.pass(15_000)
        log = log.resume(clock.elapsedUs(), clock)
        clock.pass(30_000)
        log = log.finish(29_950, clock)

        assertEquals(89_850, log.savedMs)
        assertEquals(listOf(Segment(0, 0, 59_900), Segment(1, 75_000, 29_950)), log.segments)
        assertEquals(
            listOf(
                "1 recording_started 0 {}",
                """2 interruption_began 60000 {"reason":"incoming_call"}""",
                """3 interruption_ended 75000 {"gap_ms":15000}""",
                """4 recording_finalized 105000 {"duration_ms":89850}""",
            ),
            log.events.map { "${it.seq} ${it.type} ${it.offsetMs} ${it.data}" },
        )
        assertEquals("2027-01-01T00:01:45.000Z", log.events.last().at)
    }

    @Test
    fun `a restart of the phone ends the recording clock`() {
        var log = ready.begin(clock.elapsedUs(), clock)
        clock.pass(10_000)
        log = log.interrupt(Interruption.PROCESS_KILLED, 9_000, clock)
        assertTrue(log.canResume(clock))
        clock.elapsed = 900_000
        clock.boot++
        assertFalse(log.canResume(clock))
        assertThrows(IllegalStateException::class.java) { log.resume(clock.elapsedUs(), clock) }
        assertEquals(10_000, log.finish(null, clock).events.last().offsetMs)
    }

    @Test
    fun `the start is the capture time of the first frame, not of the callback`() {
        val firstFrame = clock.elapsedUs()
        clock.pass(120)
        val log = ready.begin(firstFrame, clock)
        assertEquals("2027-01-01T00:00:00.000Z", log.events.single().at)
        assertEquals(120, log.offset(clock))
    }

    @Test
    fun `a paused recording can be finished without a running segment`() {
        var log = ready.begin(clock.elapsedUs(), clock)
        clock.pass(5_000)
        log = log.interrupt(Interruption.STORAGE_FULL, 4_800, clock).finish(null, clock)
        assertEquals(FINALIZING, log.state)
        assertEquals(4_800, log.savedMs)
    }
}
