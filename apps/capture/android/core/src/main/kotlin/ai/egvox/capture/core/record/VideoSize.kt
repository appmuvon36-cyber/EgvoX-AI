package ai.egvox.capture.core.record

/** Keeps a video below the largest file that the server accepts (`max_video_bytes` of the bundle). */
object VideoSize {
    /** Used when the server does not name a limit. */
    const val LARGEST_BYTES = 1_900_000_000L

    /** Video that may still arrive between the decision to stop and the last frame. */
    private const val RESERVE_MS = 3_000L

    /** How long a video can get, estimated from the bit rate of the encoder. */
    fun longestMs(maxBytes: Long, bytesPerSecond: Long): Long = maxOf(maxBytes * 1_000 / bytesPerSecond - RESERVE_MS, 0)

    /**
     * Whether the video has to end now. [segmentBytes] were written in the last [segmentMs], after [earlierBytes] of other parts.
     * An encoder may use more than its bit rate, so what it really used counts as well.
     */
    fun reached(maxBytes: Long, bytesPerSecond: Long, earlierBytes: Long, segmentBytes: Long, segmentMs: Long): Boolean {
        val used = if (segmentMs < MEASURED_AFTER_MS) 0 else segmentBytes * 1_000 / segmentMs
        return earlierBytes + segmentBytes + maxOf(bytesPerSecond, used) * RESERVE_MS / 1_000 >= maxBytes
    }

    private const val MEASURED_AFTER_MS = 1_000L
}
