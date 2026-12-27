package ai.egvox.capture.core.record

import kotlin.math.abs

/**
 * Cameras stamp frames either on the clock that counts sleep or on the one that does not, and an encoder may convert
 * between them. The nearer clock at the moment the first frame arrives is the right one.
 */
class FrameTimebase private constructor(private val offsetUs: Long) {
    fun toElapsedUs(rawUs: Long) = rawUs + offsetUs

    companion object {
        fun detect(rawUs: Long, elapsedUs: Long, uptimeUs: Long): FrameTimebase =
            if (abs(elapsedUs - rawUs) <= abs(uptimeUs - rawUs)) FrameTimebase(0) else FrameTimebase(elapsedUs - uptimeUs)
    }
}

/**
 * Joins encoded frames with the exposure the camera reports for them. The two arrive separately and in either order;
 * they belong together when their times differ by less than half a frame. A frame waits for at most [patience] later
 * frames and is then written without a value.
 */
class ExposureMatcher(private val frameUs: Long, private val patience: Int = 30, private val emit: (SidecarLine.Frame) -> Unit) {
    private val frames = ArrayDeque<SidecarLine.Frame>()
    private val exposures = ArrayDeque<Pair<Long, Long>>()

    fun frame(frame: SidecarLine.Frame) {
        frames += frame
        settle(patience)
    }

    fun exposure(timeUs: Long, exposureUs: Long) {
        exposures += timeUs to exposureUs
        if (exposures.size > MAX_EXPOSURES) exposures.removeFirst()
        settle(patience)
    }

    fun close() = settle(0)

    private fun settle(waiting: Int) {
        while (frames.isNotEmpty()) {
            val frame = frames.first()
            val match = exposures.firstOrNull { abs(it.first - frame.timeUs) * 2 < frameUs }
            if (match == null && frames.size <= waiting) return
            frames.removeFirst()
            exposures.removeAll { it.first <= (match?.first ?: (frame.timeUs - frameUs)) }
            emit(frame.copy(exposureUs = match?.second?.takeIf { it > 0 }))
        }
    }

    private companion object {
        const val MAX_EXPOSURES = 240
    }
}
