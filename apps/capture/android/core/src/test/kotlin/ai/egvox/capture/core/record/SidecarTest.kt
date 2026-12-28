package ai.egvox.capture.core.record

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class SidecarTest {
    private val example = File(System.getProperty("egvox.examples"), "recording-sidecar.jsonl").readText()

    private fun read(text: String) = SidecarLine.wholeLines(text.byteInputStream()).map(SidecarLine::decode).toList()

    @Test
    fun `lines have the shape of the contract example`() {
        // Reasons that only iOS reports are not part of this app's vocabulary.
        val text = example.replace("\"late\"", "\"out_of_buffers\"")
        assertEquals(text, read(text).joinToString("", transform = SidecarLine::encode))
    }

    @Test
    fun `a torn last line is dropped, a damaged one in the middle is not ignored`() {
        val frame = SidecarLine.encode(SidecarLine.Frame(0, 0, 0, null))
        assertEquals(1, read(frame + """{"type":"fra""").size)
        assertEquals(0, read("""{"type":"fra""").size)
        assertThrows(IllegalArgumentException::class.java) { read("nonsense\n$frame") }
    }

    @Test
    fun `joined segments number frames through and keep the gap on the recording clock`() {
        val header = read(example.substringBefore('\n') + "\n").single() as SidecarLine.Header
        val written = StringBuilder()
        val assembler = SidecarAssembler(frameUs = 33_333) { written.append(it) }
        val drop = SidecarLine.Drop(50_000, 1, SidecarLine.DropReason.OUT_OF_BUFFERS)
        fun lines(vararg lines: SidecarLine) = lines.asSequence().map { SidecarLine.encode(it).trimEnd() }

        assembler.header(header)
        // The process died: one frame of the video was never measured.
        assembler.segment(0, longArrayOf(0, 33_322), lines(SidecarLine.Frame(0, 0, 0, 8_000), drop))
        // The other way round: a measured frame that did not reach the file. The measured time is the exact one.
        assembler.segment(
            1, longArrayOf(66_655), lines(SidecarLine.Frame(0, 5_000_007, 0, null), SidecarLine.Frame(1, 5_033_340, 33_333, 9)),
        )
        assembler.segment(9_000_000, longArrayOf(100_000), emptySequence())
        assembler.end(SidecarLine.Closed.RECOVERED)

        assertEquals(
            listOf(
                header,
                SidecarLine.Frame(0, 0, 0, 8_000),
                drop,
                SidecarLine.Frame(1, 33_322, 33_322, null),
                SidecarLine.Frame(2, 5_000_007, 66_655, null),
                SidecarLine.Frame(3, 9_000_000, 100_000, null),
                SidecarLine.End(4, 133, SidecarLine.Closed.RECOVERED),
            ),
            read(written.toString()),
        )
    }
}
