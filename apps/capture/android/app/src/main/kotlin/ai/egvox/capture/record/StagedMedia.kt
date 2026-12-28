package ai.egvox.capture.record

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.record.FragmentedMp4
import android.media.MediaDataSource
import java.io.File
import javax.crypto.SecretKey

/** An encrypted video that the platform can read without a plain copy ever being made. */
class StagedMedia(file: File, key: SecretKey) : MediaDataSource() {
    private val reader = StagedFile.Reader(file, key)
    private val usable = FragmentedMp4.usableLength(reader.size) { position, target, offset, length ->
        reader.read(position, target, offset, length)
    }

    /** False when the file was cut short. What is left is still readable. */
    val complete: Boolean get() = reader.complete && usable == reader.size

    override fun getSize(): Long = usable

    @Synchronized
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position >= usable) return -1
        val wanted = minOf(size.toLong(), usable - position).toInt()
        var done = 0
        while (done < wanted) {
            val count = reader.read(position + done, buffer, offset + done, wanted - done)
            if (count <= 0) break
            done += count
        }
        return done
    }

    @Synchronized
    override fun close() = reader.close()
}
