package ai.egvox.capture.core.record

import java.nio.ByteBuffer

/** Random access to plain content, whatever stores it. Returns the number of bytes read, or -1 at the end. */
fun interface ContentReader {
    fun read(position: Long, target: ByteArray, offset: Int, length: Int): Int
}

object FragmentedMp4 {
    /**
     * Length up to the end of the last complete fragment. A file that was cut off ends in the middle of one, and some
     * players refuse the whole file because of it. Zero means that not even the first fragment is there.
     */
    fun usableLength(size: Long, content: ContentReader): Long {
        var position = 0L
        var usable = 0L
        var hasIndex = false
        while (true) {
            val header = ByteArray(16)
            if (!content.fully(position, header, 8)) break
            val short = ByteBuffer.wrap(header).int.toLong() and 0xffff_ffffL
            val type = String(header, 4, 4, Charsets.ISO_8859_1)
            val length = when (short) {
                1L -> if (content.fully(position, header, 16)) ByteBuffer.wrap(header, 8, 8).long else break
                else -> short
            }
            if (length < 8 || length > size - position) break
            position += length
            if (type == "moov") hasIndex = true
            if (type == "mdat" && hasIndex) usable = position
        }
        return usable
    }

    private fun ContentReader.fully(position: Long, target: ByteArray, length: Int): Boolean {
        var done = 0
        while (done < length) {
            val count = read(position + done, target, done, length - done)
            if (count <= 0) return false
            done += count
        }
        return true
    }
}
