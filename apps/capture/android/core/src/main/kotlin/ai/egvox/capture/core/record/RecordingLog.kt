package ai.egvox.capture.core.record

import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

/** The phone's clocks. [elapsedUs] keeps counting in sleep, never jumps, and starts again when the phone restarts. */
interface Clock {
    fun elapsedUs(): Long

    /** Changes with every restart of the phone, so an elapsed time is never compared with one from before. */
    fun bootCount(): Int
    fun now(): Instant
}

/** One continuous stretch of video. [durationMs] is null until the file has been measured. */
data class Segment(val index: Int, val startOffsetMs: Long, val durationMs: Long?)

/** Everything about one recording that must survive the end of the process. */
data class RecordingLog(
    val id: String,
    val taskId: String,
    val state: RecordingState = RecordingState.CREATED,
    val startedAt: Instant? = null,
    /** Capture time of the first frame: zero of the recording clock. */
    val zeroUs: Long? = null,
    val bootCount: Int? = null,
    val segments: List<Segment> = emptyList(),
    val events: List<RecordingEvent> = emptyList(),
    /** Set while paused, so the screen can explain itself after a restart. */
    val interruption: Interruption? = null,
) {
    val savedMs: Long get() = segments.sumOf { it.durationMs ?: 0 }

    fun to(next: RecordingState): RecordingLog {
        check(next in state.next) { "$state cannot become $next" }
        return copy(state = next)
    }

    /** The recording clock ends with a restart of the phone, so nothing may be added to the video after one. */
    fun canResume(clock: Clock): Boolean = state == RecordingState.PAUSED_INTERRUPTED && bootCount == clock.bootCount()

    /** Milliseconds on the recording clock. After a restart of the phone it stays at the last known moment. */
    fun offset(clock: Clock): Long {
        val zero = zeroUs ?: return 0
        val known = maxOf(events.lastOrNull()?.offsetMs ?: 0, segments.lastOrNull()?.let { it.startOffsetMs + (it.durationMs ?: 0) } ?: 0)
        return if (bootCount == clock.bootCount()) maxOf((clock.elapsedUs() - zero) / 1_000, known) else known
    }

    fun record(content: EventContent, clock: Clock): RecordingLog {
        val event = RecordingEvent(events.size + 1, content.type, offset(clock), stamp(clock.now()), content.data)
        return copy(events = events + event)
    }

    /** [zeroUs] is the capture time of the first frame that goes into the file. */
    fun begin(zeroUs: Long, clock: Clock): RecordingLog {
        val startedAt = clock.now().minus(clock.elapsedUs() - zeroUs, ChronoUnit.MICROS)
        return to(RecordingState.RECORDING).copy(
            startedAt = startedAt,
            zeroUs = zeroUs,
            bootCount = clock.bootCount(),
            segments = listOf(Segment(0, 0, null)),
            events = listOf(RecordingEvent(1, EventContent.Started.type, 0, stamp(startedAt), EventContent.Started.data)),
        )
    }

    fun interrupt(reason: Interruption, segmentMs: Long, clock: Clock): RecordingLog =
        to(RecordingState.PAUSED_INTERRUPTED).copy(interruption = reason).measured(segmentMs)
            .record(EventContent.InterruptionBegan(reason), clock)

    /** [firstFrameUs] is the capture time of the first frame of the new segment. */
    fun resume(firstFrameUs: Long, clock: Clock): RecordingLog {
        check(canResume(clock)) { "The recording cannot continue" }
        val now = maxOf((firstFrameUs - zeroUs!!) / 1_000, offsetOfLastEvent())
        return to(RecordingState.RECORDING)
            .copy(interruption = null, segments = segments + Segment(segments.size, now, null))
            .record(EventContent.InterruptionEnded(now - lastInterruptionMs()), clock)
    }

    /** [segmentMs] is the length of the running segment, or null when the recording is already paused. */
    fun finish(segmentMs: Long?, clock: Clock): RecordingLog {
        val done = to(RecordingState.FINALIZING).copy(interruption = null)
        return (if (segmentMs == null) done else done.measured(segmentMs))
            .let { it.record(EventContent.Finalized(it.savedMs), clock) }
    }

    private fun measured(segmentMs: Long) =
        copy(segments = segments.dropLast(1) + segments.last().copy(durationMs = segmentMs))

    private fun offsetOfLastEvent() = events.last().offsetMs

    private fun lastInterruptionMs() = events.last { it.type == "interruption_began" }.offsetMs

    companion object {
        private val STAMP = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC)

        /** UTC with exactly three fraction digits, as the contract requires. */
        fun stamp(time: Instant): String = STAMP.format(time)
    }
}
