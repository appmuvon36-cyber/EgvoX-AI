package ai.egvox.capture.core.model

import ai.egvox.capture.core.prompt.Need
import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.EventContent
import java.nio.ByteBuffer
import kotlinx.serialization.Serializable

/** The checks of IMAGE_QUALITY.md. [wire] is the `kind` of the event log. */
enum class QualityCheck(val wire: String, val trigger: PromptTrigger) {
    TOO_DARK("too_dark", PromptTrigger.TOO_DARK),
    TOO_BRIGHT("too_bright", PromptTrigger.TOO_BRIGHT),
    CAMERA_UNSTABLE("unstable", PromptTrigger.CAMERA_UNSTABLE),
}

/** How long a check must be bad before it warns, and good before the warning ends. */
@Serializable
data class WarningTimes(val onsetMs: Long, val clearMs: Long) {
    val usable: Boolean get() = onsetMs > 0 && clearMs > 0
}

/** [luma] is the highest value that counts as dark, or the lowest that counts as bright. */
@Serializable
data class LumaLimit(val luma: Int, val pixelsPermille: Int, val times: WarningTimes) {
    val usable: Boolean get() = luma in 0..255 && pixelsPermille in 0..1_000 && times.usable
}

@Serializable
data class TurningLimit(val speedMradS: Int, val windowMs: Int, val times: WarningTimes) {
    val usable: Boolean get() = speedMradS in 1..35_000 && windowMs in 2..2_000 && times.usable
}

/** Always from the signed profile. A check that is null is off. */
@Serializable
data class QualityRules(
    val sampleHz: Int,
    val maxGapMs: Long,
    val tooDark: LumaLimit?,
    val tooBright: LumaLimit?,
    val unstable: TurningLimit?,
) {
    val usable: Boolean
        get() = sampleHz > 0 && maxGapMs > 0 && tooDark?.usable != false && tooBright?.usable != false && unstable?.usable != false

    val needsPicture: Boolean get() = tooDark != null || tooBright != null

    val times: Map<QualityCheck, WarningTimes>
        get() = buildMap {
            tooDark?.let { put(QualityCheck.TOO_DARK, it.times) }
            tooBright?.let { put(QualityCheck.TOO_BRIGHT, it.times) }
            unstable?.let { put(QualityCheck.CAMERA_UNSTABLE, it.times) }
        }
}

/** One check of the frame captured at [frameUs]. A null [bad] means that nobody can tell. */
data class QualityResult(val check: QualityCheck, val bad: Boolean?, val frameUs: Long)

/** Picks the first frame of each interval of the sampling rate. */
class FrameSampler(private val hz: Int) {
    private var last = Long.MIN_VALUE

    fun take(timeUs: Long): Boolean {
        val slot = Math.floorDiv(timeUs * hz, 1_000_000L)
        return (slot != last).also { last = slot }
    }
}

/** Brightness of one frame, in full range, from every fourth pixel of every fourth row. */
class LumaCount private constructor(private val pixels: LongArray) {
    private val counted = pixels.sum()

    fun tooDark(limit: LumaLimit): Boolean? = share(0..limit.luma, limit)

    fun tooBright(limit: LumaLimit): Boolean? = share(limit.luma..255, limit)

    private fun share(range: IntRange, limit: LumaLimit): Boolean? =
        if (counted == 0L) null else 1_000 * range.sumOf { pixels[it] } >= limit.pixelsPermille * counted

    companion object {
        private const val STEP = 4

        /** [pixels] are four bytes each, without gaps between the rows. */
        fun ofRgba(pixels: ByteBuffer, width: Int, height: Int): LumaCount = counting(width, height) { x, y ->
            val at = (y * width + x) * 4
            fun byte(channel: Int) = pixels[at + channel].toInt() and 0xFF
            luma(byte(0), byte(1), byte(2))
        }

        /** Already on the full range. */
        fun luma(red: Int, green: Int, blue: Int): Int = (54 * red + 183 * green + 19 * blue + 128) / 256

        /** [plane] is an 8-bit luma plane whose rows begin [stride] bytes apart. */
        fun of(plane: ByteBuffer, width: Int, height: Int, stride: Int, videoRange: Boolean): LumaCount =
            counting(width, height) { x, y ->
                val luma = plane[y * stride + x].toInt() and 0xFF
                if (videoRange) fullRange(luma) else luma
            }

        private inline fun counting(width: Int, height: Int, lumaAt: (x: Int, y: Int) -> Int): LumaCount {
            val pixels = LongArray(256)
            for (y in 0 until height step STEP) {
                for (x in 0 until width step STEP) pixels[lumaAt(x, y)]++
            }
            return LumaCount(pixels)
        }

        fun fullRange(luma: Int): Int = (minOf(maxOf(luma - 16, 0), 219) * 255 + 109) / 219
    }
}

/** How fast the phone has been turning just before a frame. Times are in microseconds of one clock. */
class TurningWindow(private val limit: TurningLimit) {
    private class Sample(val timeUs: Long, val squared: Long)

    private val samples = ArrayDeque<Sample>()
    private val windowUs = limit.windowMs * 1_000L

    /** The axes are in rad/s × 1,000,000, as in the sidecar. */
    fun add(timeUs: Long, x: Long, y: Long, z: Long) {
        samples.addLast(Sample(timeUs, square(x) + square(y) + square(z)))
    }

    /** Null without a sample in both halves of the window. Frames must come in order. */
    fun unstable(frameUs: Long): Boolean? {
        while (samples.isNotEmpty() && frameUs - samples.first().timeUs >= windowUs) samples.removeFirst()
        val within = samples.filter { it.timeUs <= frameUs }
        val (newer, older) = within.partition { 2 * (frameUs - it.timeUs) < windowUs }
        if (newer.isEmpty() || older.isEmpty()) return null
        val speed = limit.speedMradS * 1_000L
        return within.sumOf { it.squared } >= speed * speed * within.size
    }

    private fun square(axis: Long): Long = axis.coerceIn(-MAX_AXIS, MAX_AXIS).let { it * it }

    private companion object {
        /** So that the sum fits in 64 bits. */
        const val MAX_AXIS = 35_000_000L
    }
}

/**
 * The warnings during one segment of a recording that began at [startMs] of its clock. Like all advice of the phone they
 * decide nothing about the recording (FR-C-44).
 */
class QualityWarnings(private val rules: QualityRules, startMs: Long) {
    private class Watch(val machine: Coverage) {
        var lastMs: Long? = null
    }

    private val watches = rules.times.mapValues { (_, times) ->
        Watch(Coverage(CoverageThresholds(times.onsetMs, times.onsetMs, times.clearMs), rules.maxGapMs).apply { start(startMs) })
    }

    /** Returns what belongs in the event log. [zeroUs] is the zero of the recording clock. */
    fun next(result: QualityResult, zeroUs: Long): EventContent? {
        val watch = watches[result.check] ?: return null
        val bad = result.bad
        if (bad == null) {
            watch.machine.unavailable()
            watch.lastMs = null
            return null
        }
        val atMs = (result.frameUs - zeroUs) / 1_000
        val event = watch.machine.result(there = !bad, atMs)
        watch.lastMs = atMs
        return when (event) {
            is Coverage.Event.Missing -> EventContent.QualityWarning(result.check)
            is Coverage.Event.Recovered -> EventContent.QualityRecovered(result.check, event.missingMs)
            null -> null
        }
    }

    /** What is wrong with the picture at [nowMs], for the prompts. A check whose results stopped cannot tell. */
    fun needs(nowMs: Long): List<Need> = watches.mapNotNull { (check, watch) ->
        val state = watch.machine.state
        if (state != Coverage.State.MISSING && state != Coverage.State.RECOVERING) return@mapNotNull null
        val current = watch.lastMs?.let { nowMs - it <= rules.maxGapMs } == true
        Need(check.trigger, active = current && state == Coverage.State.MISSING)
    }
}
