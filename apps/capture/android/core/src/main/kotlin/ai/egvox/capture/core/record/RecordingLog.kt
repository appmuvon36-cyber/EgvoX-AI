package ai.egvox.capture.core.record

import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/** The phone's clocks. [elapsedMs] keeps counting in sleep, never jumps, and starts again when the phone restarts. */
interface Clock {
    fun elapsedMs(): Long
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
    val startedElapsedMs: Long? = null,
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

    /**
     * Milliseconds since the recording started. After a restart of the phone the elapsed clock is useless and the
     * wall clock takes over. Offsets never go back, even if someone changes the time.
     */
    fun offset(clock: Clock): Long {
        val started = startedElapsedMs ?: return 0
        val elapsed = clock.elapsedMs() - started
        val measured = if (elapsed >= 0) elapsed else clock.now().toEpochMilli() - startedAt!!.toEpochMilli()
        return maxOf(measured, events.lastOrNull()?.offsetMs ?: 0)
    }

    fun record(content: EventContent, clock: Clock): RecordingLog {
        val event = RecordingEvent(events.size + 1, content.type, offset(clock), stamp(clock.now()), content.data)
        return copy(events = events + event)
    }

    /** Called when the first frame is on its way to the file. */
    fun begin(clock: Clock): RecordingLog = to(RecordingState.RECORDING)
        .copy(startedAt = clock.now(), startedElapsedMs = clock.elapsedMs(), segments = listOf(Segment(0, 0, null)))
        .record(EventContent.Started, clock)

    fun interrupt(reason: Interruption, segmentMs: Long, clock: Clock): RecordingLog =
        to(RecordingState.PAUSED_INTERRUPTED).copy(interruption = reason).measured(segmentMs)
            .record(EventContent.InterruptionBegan(reason), clock)

    fun resume(clock: Clock): RecordingLog {
        val now = offset(clock)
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

    private fun lastInterruptionMs() = events.last { it.type == "interruption_began" }.offsetMs

    companion object {
        private val STAMP = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC)

        /** UTC with exactly three fraction digits, as the contract requires. */
        fun stamp(time: Instant): String = STAMP.format(time)
    }
}
