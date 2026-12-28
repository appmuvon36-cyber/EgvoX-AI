package ai.egvox.capture.core.record

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VideoSizeTest {
    @Test
    fun `the estimate leaves room for the end of the video`() {
        assertEquals(947_000, VideoSize.longestMs(VideoSize.LARGEST_BYTES, 2_000_000))
        assertEquals(0, VideoSize.longestMs(1_000_000, 2_000_000))
    }

    @Test
    fun `a video ends where the estimate says, or earlier when the encoder uses more`() {
        fun reached(bytes: Long, ms: Long, earlier: Long = 0) = VideoSize.reached(50_000_000, 1_000_000, earlier, bytes, ms)
        assertEquals(47_000, VideoSize.longestMs(50_000_000, 1_000_000))
        assertFalse(reached(46_900_000, 46_900))
        assertTrue(reached(47_000_000, 47_000))
        assertTrue(reached(44_000_000, 22_000))
        assertTrue("earlier parts count", reached(7_000_000, 7_000, earlier = 40_000_000))
        assertFalse("one large first frame is no rate", reached(400_000, 33))
    }
}
