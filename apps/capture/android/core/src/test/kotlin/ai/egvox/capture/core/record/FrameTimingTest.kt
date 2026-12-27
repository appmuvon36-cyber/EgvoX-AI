package ai.egvox.capture.core.record

import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Test

class FrameTimingTest {
    @Test
    fun `the clock of the camera is recognised and converted`() {
        // The phone has slept for 1000 s, so the two clocks are that far apart.
        val onElapsed = FrameTimebase.detect(rawUs = 4_999_950_000, elapsedUs = 5_000_000_000, uptimeUs = 4_000_000_000)
        assertEquals(4_999_950_000, onElapsed.toElapsedUs(4_999_950_000))
        val onUptime = FrameTimebase.detect(rawUs = 3_999_950_000, elapsedUs = 5_000_000_000, uptimeUs = 4_000_000_000)
        assertEquals(4_999_950_000, onUptime.toElapsedUs(3_999_950_000))
    }

    private fun frame(n: Int) = SidecarLine.Frame(n, n * 33_333L, n * 33_333L, null)

    @Test
    fun `exposures reach their frame in any order and are never guessed`() {
        val written = mutableListOf<SidecarLine.Frame>()
        val matcher = ExposureMatcher(33_333, patience = 2, emit = written::add)
        matcher.exposure(100, 8_000)
        matcher.frame(frame(0))
        matcher.frame(frame(1))
        matcher.frame(frame(2))
        assertEquals(1, written.size)
        matcher.exposure(66_700, 9_000)
        matcher.frame(frame(3))
        matcher.exposure(100_100, 0)
        matcher.close()
        assertEquals(listOf(0, 1, 2, 3), written.map { it.n })
        assertEquals(listOf(8_000L, null, 9_000L, null), written.map { it.exposureUs })
    }

    @Test
    fun `a cut file is usable up to its last complete fragment`() {
        fun box(type: String, size: Int) = ByteBuffer.allocate(size).putInt(size).put(type.toByteArray()).array()
        val whole = box("ftyp", 24) + box("moov", 100) + box("moof", 50) + box("mdat", 500) + box("moof", 50) + box("mdat", 300)
        fun usable(bytes: ByteArray) = FragmentedMp4.usableLength(bytes.size.toLong()) { position, target, offset, length ->
            val count = minOf(length.toLong(), bytes.size - position).toInt()
            if (count <= 0) -1 else count.also { bytes.copyInto(target, offset, position.toInt(), position.toInt() + it) }
        }
        assertEquals(1024, usable(whole))
        assertEquals(674, usable(whole.copyOf(1023)))
        assertEquals(674, usable(whole.copyOf(700)))
        assertEquals(0, usable(whole.copyOf(300)))
        assertEquals(0, usable(ByteArray(0)))
    }
}
