package ai.egvox.capture.core.record

import java.io.InputStream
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

        /** The lines that were written completely. A crash can tear the last one, which then has no line break. */
        fun wholeLines(input: InputStream): Sequence<String> = sequence {
            val reader = input.bufferedReader()
            val line = StringBuilder()
            while (true) {
                val next = reader.read()
                if (next < 0) break
                if (next == '\n'.code) {
                    yield(line.toString())
                    line.setLength(0)
                } else {
                    line.append(next.toChar())
                }
            }
        }

        /** Reads one line without its line break. */
        fun decode(line: String): SidecarLine = try {
            json.decodeFromString(serializer(), line)
        } catch (e: SerializationException) {
            throw IllegalArgumentException("Not a sidecar line", e)
        }
    }
}

/**
 * Builds the final sidecar from the finished video, so the two always agree, also after a crash. What was measured while
 * recording adds the exact time and exposure of each frame, losses and motion. Lines go straight to [write], because the
 * motion samples of a long recording do not fit into memory.
 */
class SidecarAssembler(private val frameUs: Long, private val write: (String) -> Unit) {
    private var frames = 0
    private var lastPtsUs = -frameUs

    fun header(header: SidecarLine.Header) = write(SidecarLine.encode(header))

    /**
     * [ptsUs] are the times of this segment's frames in the finished video. [measurements] are the whole lines written
     * while recording, whose frames are counted from the start of the segment. A crash can leave fewer of them than the
     * video has frames, or a few more. [startUs] is used only when there are none.
     */
    fun segment(startUs: Long, ptsUs: LongArray, measurements: Sequence<String>) {
        var next = 0
        var offset = if (ptsUs.isEmpty()) 0 else startUs - ptsUs[0]
        fun frame(timeUs: Long, exposureUs: Long?) {
            lastPtsUs = ptsUs[next++]
            write(SidecarLine.encode(SidecarLine.Frame(frames++, timeUs, lastPtsUs, exposureUs)))
        }
        for (line in measurements) {
            if (!line.startsWith(FRAME)) {
                write(line + "\n")
                continue
            }
            val measured = SidecarLine.decode(line) as SidecarLine.Frame
            if (measured.n != next || next == ptsUs.size) continue
            offset = measured.timeUs - ptsUs[next]
            frame(measured.timeUs, measured.exposureUs)
        }
        while (next < ptsUs.size) frame(ptsUs[next] + offset, null)
    }

    fun end(closed: SidecarLine.Closed) =
        write(SidecarLine.encode(SidecarLine.End(frames, (lastPtsUs + frameUs) / 1_000, closed)))

    private companion object {
        const val FRAME = "{\"type\":\"frame\""
    }
}
