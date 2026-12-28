package ai.egvox.capture.core.crypto

import ai.egvox.capture.core.crypto.StagedFile.CHUNK_BYTES
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.file.Files
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec
import kotlin.random.Random
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StagedFileTest {
    @get:Rule val folder = TemporaryFolder()
    private val key: SecretKey = SecretKeySpec(ByteArray(32) { it.toByte() }, "AES")
    private val sealedChunk = CHUNK_BYTES + 20

    @Test
    fun `the same content never looks the same twice`() {
        val bytes = ByteArray(100)
        assertFalse(write(bytes).readBytes().contentEquals(write(bytes).readBytes()))
    }

    private fun write(plain: ByteArray, close: Boolean = true): File {
        val file = folder.newFile()
        val writer = StagedFile.Writer(file.outputStream(), key)
        plain.toList().chunked(50_001).forEach { writer.write(ByteBuffer.wrap(it.toByteArray())) }
        assertEquals(plain.size.toLong(), writer.size)
        if (close) writer.close()
        return file
    }

    private fun StagedFile.Reader.all(): ByteArray {
        val result = ByteArray(size.toInt())
        var position = 0
        while (true) {
            val count = read(position.toLong(), result, position, minOf(result.size - position, 9_999))
            if (count <= 0) return result
            position += count
        }
    }

    @Test
    fun `content of any size comes back and is not on disk in the clear`() {
        for (size in listOf(0, 1, CHUNK_BYTES - 1, CHUNK_BYTES, CHUNK_BYTES + 1, 2 * CHUNK_BYTES, 200_000)) {
            val plain = Random(size).nextBytes(size)
            val file = write(plain)
            StagedFile.Reader(file, key).use {
                assertTrue("$size", it.complete)
                assertArrayEquals("$size", plain, it.all())
            }
        }
        assertFalse(write("find me".toByteArray()).readBytes().decodeToString().contains("find me"))
    }

    @Test
    fun `reads may jump back and forth`() {
        val plain = Random(1).nextBytes(3 * CHUNK_BYTES + 100)
        StagedFile.Reader(write(plain), key).use {
            for (position in listOf(3 * CHUNK_BYTES + 50, 10, 2 * CHUNK_BYTES, 3 * CHUNK_BYTES + 99, CHUNK_BYTES - 1)) {
                val byte = ByteArray(1)
                assertEquals(1, it.read(position.toLong(), byte, 0, 1))
                assertEquals(plain[position], byte[0])
            }
            assertEquals(-1, it.read(plain.size.toLong(), ByteArray(1), 0, 1))
        }
    }

    @Test
    fun `a file that was cut short keeps its complete chunks`() {
        val plain = Random(2).nextBytes(2 * CHUNK_BYTES + 500)
        val open = write(plain, close = false)
        for (cut in listOf(open, write(plain).also { f -> f.writeBytes(f.readBytes().copyOf(SALT + 2 * sealedChunk + 77)) })) {
            StagedFile.Reader(cut, key).use {
                assertFalse(it.complete)
                assertArrayEquals(plain.copyOf(2 * CHUNK_BYTES), it.all())
            }
        }
        StagedFile.Reader(folder.newFile(), key).use {
            assertFalse(it.complete)
            assertEquals(0, it.size)
        }
    }

    @Test
    fun `what was flushed outlives the writer, however little it is`() {
        val file = folder.newFile()
        val writer = StagedFile.Writer(file.outputStream(), key)
        val plain = Random(4).nextBytes(CHUNK_BYTES + 300)
        for ((from, to) in listOf(0 to 10, 10 to 200, 200 to CHUNK_BYTES + 250)) {
            writer.write(ByteBuffer.wrap(plain, from, to - from))
            writer.flush()
            writer.flush()
        }
        writer.write(ByteBuffer.wrap(plain, CHUNK_BYTES + 250, 50))
        StagedFile.Reader(file, key).use {
            assertFalse(it.complete)
            assertArrayEquals(plain.copyOf(CHUNK_BYTES + 250), it.all())
        }
        writer.close()
        StagedFile.Reader(file, key).use {
            assertTrue(it.complete)
            assertArrayEquals(plain, it.all())
        }
    }

    @Test
    fun `altered or reordered chunks are refused`() {
        val sealed = write(Random(3).nextBytes(3 * CHUNK_BYTES)).readBytes()
        val altered = sealed.copyOf().also { it[SALT + 5] = (it[SALT + 5] + 1).toByte() }
        val swapped = sealed.copyOf(SALT) + sealed.copyOfRange(SALT + sealedChunk, SALT + 2 * sealedChunk) +
            sealed.copyOfRange(SALT, SALT + sealedChunk) + sealed.copyOfRange(SALT + 2 * sealedChunk, sealed.size)
        for (bytes in listOf(altered, swapped)) {
            val file = folder.newFile().apply { writeBytes(bytes) }
            StagedFile.Reader(file, key).use { reader -> assertThrows(IOException::class.java) { reader.all() } }
        }
    }

    @Test
    fun `another key opens nothing`() {
        val file = write(ByteArray(10))
        StagedFile.Reader(file, SecretKeySpec(ByteArray(32), "AES")).use {
            assertFalse(it.complete)
            assertEquals(0, it.size)
        }
        assertTrue(Files.exists(file.toPath()))
    }

    @Test
    fun `nothing follows a chunk that did not fit`() {
        val target = java.io.ByteArrayOutputStream()
        var room = 2 * sealedChunk + 100
        val full = object : java.io.OutputStream() {
            override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)
            override fun write(b: ByteArray, off: Int, len: Int) {
                target.write(b, off, minOf(len, room))
                room -= minOf(len, room)
                if (room == 0) throw java.io.IOException("No space")
            }
        }
        val writer = StagedFile.Writer(full, key)
        org.junit.Assert.assertThrows(java.io.IOException::class.java) { repeat(5) { writer.write(java.nio.ByteBuffer.allocate(CHUNK_BYTES)) } }
        room = Int.MAX_VALUE
        writer.close()
        val file = folder.newFile().apply { writeBytes(target.toByteArray()) }
        StagedFile.Reader(file, key).use {
            assertFalse(it.complete)
            assertEquals(2L * CHUNK_BYTES, it.size)
        }
    }

    private companion object {
        const val SALT = 32
    }
}
