package ai.egvox.capture.core.record

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class SidecarTest {
    private val example = File(System.getProperty("egvox.examples"), "recording-sidecar.jsonl").readText()

    @Test
    fun `lines have the shape of the contract example`() {
        // Reasons that only iOS reports are not part of this app's vocabulary.
        val text = example.replace("\"late\"", "\"out_of_buffers\"")
        assertEquals(text, SidecarLine.decodeAll(text).joinToString("", transform = SidecarLine::encode))
    }

    @Test
    fun `a torn last line is dropped, a damaged one in the middle is not ignored`() {
        val frame = SidecarLine.encode(SidecarLine.Frame(0, 0, 0, null))
        assertEquals(1, SidecarLine.decodeAll(frame + """{"type":"fra""").size)
        assertEquals(0, SidecarLine.decodeAll("""{"type":"fra""").size)
        assertThrows(IllegalArgumentException::class.java) { SidecarLine.decodeAll("nonsense\n$frame") }
    }

    @Test
    fun `joined segments number frames through and keep the gap on the recording clock`() {
        val header = SidecarLine.decodeAll(example.substringBefore('\n') + "\n").single() as SidecarLine.Header
        val assembler = SidecarAssembler(header, frameUs = 33_333)
        val drop = SidecarLine.Drop(50_000, 1, SidecarLine.DropReason.OUT_OF_BUFFERS)
        val first = SegmentFrames(0, listOf(0, 33_333), listOf(SidecarLine.Frame(0, 0, 0, 8_000), drop))
        val second = SegmentFrames(5_000_000, listOf(0, 40_000), emptyList())
        val lines = SidecarLine.decodeAll(
            assembler.header() + assembler.segment(first).joinToString("") + assembler.segment(second).joinToString("") +
                assembler.end(SidecarLine.Closed.RECOVERED),
        )
        assertEquals(
            listOf(
                header,
                SidecarLine.Frame(0, 0, 0, 8_000),
                SidecarLine.Frame(1, 33_333, 33_333, null),
                drop,
                SidecarLine.Frame(2, 5_000_000, 66_666, null),
                SidecarLine.Frame(3, 5_040_000, 106_666, null),
                SidecarLine.End(4, 139, SidecarLine.Closed.RECOVERED),
            ),
            lines,
        )
    }
}
