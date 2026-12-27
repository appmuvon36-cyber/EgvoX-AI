package ai.egvox.capture.core.record

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonClassDiscriminator
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.Json

/**
 * One line of the recording sidecar (packages/json-schemas/capture/RECORDING_SIDECAR.md). All times are microseconds;
 * `t_us` is on the recording clock, whose zero is the first frame of the video.
 */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@Serializable
@JsonClassDiscriminator("type")
sealed interface SidecarLine {
    @Serializable
    @SerialName("header")
    data class Header(
        @SerialName("schema_version") val schemaVersion: String,
        @SerialName("artifact_type") val artifactType: String,
        @SerialName("client_recording_id") val clientRecordingId: String,
        @SerialName("profile_version_id") val profileVersionId: String,
        val source: String,
        @SerialName("started_at") val startedAt: String,
        @SerialName("clock_aligned") val clockAligned: Boolean,
        val imu: Boolean,
    ) : SidecarLine

    @Serializable
    @SerialName("frame")
    data class Frame(
        val n: Int,
        @SerialName("t_us") val timeUs: Long,
        @SerialName("pts_us") val ptsUs: Long,
        /** Null when the phone does not report it. */
        @SerialName("exposure_us") val exposureUs: Long?,
    ) : SidecarLine

    @Serializable
    @SerialName("drop")
    data class Drop(
        @SerialName("t_us") val timeUs: Long,
        /** Null when the platform reports a loss without a number. */
        val count: Int?,
        val reason: DropReason,
    ) : SidecarLine

    @Serializable
    @SerialName("imu")
    data class Imu(val sensor: MotionSensor, val samples: List<JsonArray>) : SidecarLine

    @Serializable
    @SerialName("end")
    data class End(
        val frames: Int,
        @SerialName("duration_ms") val durationMs: Long,
        val closed: Closed,
    ) : SidecarLine

    @Serializable
    enum class DropReason {
        @SerialName("encoder_backpressure") ENCODER_BACKPRESSURE,
        @SerialName("out_of_buffers") OUT_OF_BUFFERS,
        @SerialName("capture_failed") CAPTURE_FAILED,
    }

    @Serializable
    enum class MotionSensor {
        @SerialName("accelerometer") ACCELEROMETER,
        @SerialName("gyroscope") GYROSCOPE,
    }

    @Serializable
    enum class Closed {
        @SerialName("normal") NORMAL,

        /** Built after an app restart from what survived. */
        @SerialName("recovered") RECOVERED,
    }

    companion object {
        private val json = Json { explicitNulls = true }

        fun sample(timeUs: Long, x: Long, y: Long, z: Long) = JsonArray(listOf(timeUs, x, y, z).map(::JsonPrimitive))

        fun encode(line: SidecarLine): String = json.encodeToString(serializer(), line) + "\n"

        /** Reads what a phone wrote before. A torn or unreadable last line is left out. */
        fun decodeAll(text: String): List<SidecarLine> {
            val whole = text.substring(0, text.lastIndexOf('\n') + 1)
            return whole.lineSequence().filter { it.isNotEmpty() }.map {
                try {
                    json.decodeFromString(serializer(), it)
                } catch (e: SerializationException) {
                    throw IllegalArgumentException("Not a sidecar line", e)
                }
            }.toList()
        }
    }
}

/** A stretch of video as it is in its file: when it began on the recording clock and the time of each of its frames. */
data class SegmentFrames(val startUs: Long, val ptsUs: List<Long>, val measurements: List<SidecarLine>)

/**
 * Builds the final sidecar from the video itself, so the two always agree, also after a crash. What was measured while
 * recording adds exposure, losses and motion. Segments follow each other in the file without the gaps between them.
 */
class SidecarAssembler(private val header: SidecarLine.Header, private val frameUs: Long) {
    private var frames = 0

    /** Where the next segment starts in the joined video. */
    var nextPtsUs = 0L
        private set

    fun header(): String = SidecarLine.encode(header)

    fun segment(segment: SegmentFrames): Sequence<String> {
        val base = nextPtsUs
        val first = frames
        frames += segment.ptsUs.size
        segment.ptsUs.lastOrNull()?.let { nextPtsUs = base + it + frameUs }
        val exposures = segment.measurements.filterIsInstance<SidecarLine.Frame>().associate { it.ptsUs to it.exposureUs }
        val lines = segment.ptsUs.asSequence().mapIndexed { index, pts ->
            SidecarLine.Frame(first + index, segment.startUs + pts, base + pts, exposures[pts])
        } + segment.measurements.asSequence().filter { it is SidecarLine.Drop || it is SidecarLine.Imu }
        return lines.map(SidecarLine::encode)
    }

    fun end(closed: SidecarLine.Closed): String =
        SidecarLine.encode(SidecarLine.End(frames, nextPtsUs / 1_000, closed))
}
