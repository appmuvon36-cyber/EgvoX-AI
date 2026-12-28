package ai.egvox.capture.core.record

import ai.egvox.capture.core.model.GuidanceTerms
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.prompt.PromptTerms
import ai.egvox.capture.core.prompt.PromptChannel
import ai.egvox.capture.core.task.CaptureProfile
import ai.egvox.capture.core.task.TaskBundle
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive

private object InstantText : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("Instant", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = Instant.parse(decoder.decodeString())
}

/** The phone's clocks. [elapsedUs] keeps counting in sleep, never jumps, and starts again when the phone restarts. */
interface Clock {
    fun elapsedUs(): Long

    /** Changes with every restart of the phone, so an elapsed time is never compared with one from before. */
    fun bootCount(): Int
    fun now(): Instant
}

/** One continuous stretch of video. [durationMs] is null until the file has been measured. */
@Serializable
data class Segment(val index: Int, val startOffsetMs: Long, val durationMs: Long?)

/** The versions and format a recording is made with, copied from the signed bundle when it starts. */
@Serializable
data class RecordingTerms(
    val taskId: String,
    val reservationId: String,
    val profileVersionId: String,
    val specificationVersionId: String,
    val landscape: Boolean,
    val minDurationMs: Long,
    val maxDurationMs: Long,
    /** Null when there is no detection, which is a normal recording. */
    val guidance: GuidanceTerms? = null,
    /** Null when the task has no prompts. */
    val prompts: PromptTerms? = null,
    /** Null when the picture is not checked. */
    val quality: QualityRules? = null,
    val maxVideoBytes: Long = VideoSize.LARGEST_BYTES,
) {
    companion object {
        fun of(bundle: TaskBundle, guidance: GuidanceTerms? = null): RecordingTerms = with(bundle.profile) {
            RecordingTerms(
                bundle.taskId, bundle.reservationId, versionId, bundle.specificationVersionId,
                landscape = video.orientation == CaptureProfile.Orientation.LANDSCAPE,
                minDurationMs = video.minDurationMs,
                maxDurationMs = video.maxDurationMs,
                guidance = guidance,
                prompts = PromptTerms.of(bundle.profile, bundle.prompts),
                quality = quality?.rules(),
                maxVideoBytes = bundle.maxVideoBytes,
            )
        }
    }
}

/** The finished files, measured before encryption. The server checks both hashes (FR-C-31). */
@Serializable
data class StagedResult(
    val durationMs: Long,
    /** As shown, after rotation. */
    val width: Int,
    val height: Int,
    /** Measured frame rate in thousandths. */
    val fpsMilli: Int,
    val codec: String,
    val videoSha256: String,
    val videoBytes: Long,
    val sidecarSha256: String,
    val sidecarBytes: Long,
)

/** Something the phone noticed or said, in video time. Advice, never a verdict. */
sealed interface Moment {
    val videoMs: Long
}

/** A required object went missing or came back. */
data class ObjectMoment(val key: String, val missing: Boolean, override val videoMs: Long) : Moment

/** The picture had been dark, bright or shaking for a while. */
data class QualityMoment(val check: QualityCheck, override val videoMs: Long) : Moment

/** A prompt that was spoken. */
data class PromptMoment(val key: String, override val videoMs: Long) : Moment

/** Everything about one recording that must survive the end of the process. */
@Serializable
data class RecordingLog(
    val id: String,
    val terms: RecordingTerms,
    val settings: CaptureSettings,
    val state: RecordingState = RecordingState.CREATED,
    @Serializable(InstantText::class) val startedAt: Instant? = null,
    val timezoneOffsetMinutes: Int = 0,
    /** Capture time of the first frame: zero of the recording clock. */
    val zeroUs: Long? = null,
    val bootCount: Int? = null,
    val segments: List<Segment> = emptyList(),
    val events: List<RecordingEvent> = emptyList(),
    /** Set while paused, so the screen can explain itself after a restart. */
    val interruption: Interruption? = null,
    val result: StagedResult? = null,
    /** Set once the person has sent the recording. */
    val upload: Upload? = null,
    /** The app ended it, because the video would have become too large to send. */
    val endedBySize: Boolean = false,
) {
    val savedMs: Long get() = segments.sumOf { it.durationMs ?: 0 }

    /** Whether it can be thrown away on this phone alone: the server never had it, refused it, or has ended it. */
    val canDiscard: Boolean
        get() = RecordingState.DISCARDED_BY_USER in state.next &&
            when (upload?.problem?.code) {
                UploadProblem.ENDED -> true
                UploadProblem.REGISTERED -> false
                else -> upload?.recordingId == null
            }

    /** Whether sending it again could help. The person decides that, for example after freeing a slot. */
    val canRetry: Boolean
        get() = when (state) {
            RecordingState.CHECKSUM_MISMATCH -> true
            RecordingState.UPLOAD_FAILED -> when (upload?.problem?.code) {
                UploadProblem.ENDED, UploadProblem.FILE_DAMAGED -> false
                in UploadProblem.TOO_LATE -> upload?.recordingId != null
                else -> true
            }
            else -> false
        }

    /** Whether the server has to give it up first, because it holds or may hold a slot there. Not while it is being sent. */
    val canGiveUp: Boolean
        get() = !canDiscard && state in setOf(
            RecordingState.UPLOAD_QUEUED, RecordingState.UPLOAD_PAUSED, RecordingState.CHECKSUM_MISMATCH, RecordingState.UPLOAD_FAILED,
        )

    /** Why the recording was interrupted, in order. */
    fun interruptions(): List<Interruption> = events.filter { it.type == INTERRUPTION_BEGAN }.mapNotNull { event ->
        Interruption.entries.firstOrNull { it.wire == (event.data["reason"] as? JsonPrimitive)?.content }
    }

    /**
     * Where a moment of the recording clock lies in the video, which has no gaps. A moment inside an interruption is
     * where the video goes on.
     */
    fun videoMs(offsetMs: Long): Long {
        val before = segments.takeWhile { it.startOffsetMs + (it.durationMs ?: 0) <= offsetMs }.sumOf { it.durationMs ?: 0 }
        val within = segments.firstOrNull { offsetMs in it.startOffsetMs..<it.startOffsetMs + (it.durationMs ?: 0) }
        return before + (within?.let { offsetMs - it.startOffsetMs } ?: 0)
    }

    /** In the order in which they happened. */
    fun moments(): List<Moment> = events.mapNotNull { event ->
        fun text(name: String) = (event.data[name] as? JsonPrimitive)?.content
        val at = videoMs(event.offsetMs)
        when (event.type) {
            "object_missing", "object_recovered" -> text("object_key")?.let { ObjectMoment(it, event.type == "object_missing", at) }
            "quality_warning" -> QualityCheck.entries.firstOrNull { it.wire == text("kind") }?.let { QualityMoment(it, at) }
            "prompt_shown" -> {
                val spoken = (event.data["channels"] as? JsonArray)?.contains(JsonPrimitive(PromptChannel.VOICE.wire)) == true
                text("prompt_key")?.takeIf { spoken }?.let { PromptMoment(it, at) }
            }
            else -> null
        }
    }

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

    /** What is left after the process died while the camera was running. [segmentMs] is what the file still holds. */
    fun afterProcessDeath(segmentMs: Long, clock: Clock): RecordingLog =
        interrupt(Interruption.PROCESS_KILLED, segmentMs, clock)

    /** The encoder gave up. What was written before can still be finished. */
    fun fail(segmentMs: Long): RecordingLog = to(RecordingState.RECORDING_FAILED).measured(segmentMs)

    private fun measured(segmentMs: Long) =
        copy(segments = segments.dropLast(1) + segments.last().copy(durationMs = segmentMs))

    private fun offsetOfLastEvent() = events.last().offsetMs

    private fun lastInterruptionMs() = events.last { it.type == INTERRUPTION_BEGAN }.offsetMs

    companion object {
        private const val INTERRUPTION_BEGAN = "interruption_began"
        private val STAMP = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC)

        /** UTC with exactly three fraction digits, as the contract requires. */
        fun stamp(time: Instant): String = STAMP.format(time)
    }
}
