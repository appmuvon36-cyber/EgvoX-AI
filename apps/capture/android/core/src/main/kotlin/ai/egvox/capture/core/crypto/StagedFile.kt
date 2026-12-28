package ai.egvox.capture.core.crypto

import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.channels.WritableByteChannel
import java.security.GeneralSecurityException
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Encrypted media written front to back, so no plain copy ever reaches the storage. The content is split into chunks, each
 * sealed with AES-256-GCM and preceded by its length. A nonce is the chunk number and a mark on the last chunk, which is safe
 * because every file has its own key: the recording's key combined with random bytes at the start of the file.
 *
 * Moving, dropping or altering chunks is detected. A file without its last chunk is one that was cut short: its complete
 * chunks can still be read, and [Reader.complete] tells the difference.
 */
object StagedFile {
    const val CHUNK_BYTES = 64 * 1024
    private const val TAG_BYTES = 16
    private const val NONCE_BYTES = 12
    private const val SALT_BYTES = 32
    private const val LENGTH_BYTES = 4
    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun fileKey(recordingKey: SecretKey, salt: ByteArray): SecretKey {
        val mac = Mac.getInstance("HmacSHA256").apply { init(recordingKey) }
        return SecretKeySpec(mac.doFinal("staged-file".toByteArray() + salt), "AES")
    }

    private fun cipher(mode: Int, key: SecretKey, chunk: Long, last: Boolean): Cipher =
        Cipher.getInstance(TRANSFORMATION).apply {
            val nonce = ByteBuffer.allocate(NONCE_BYTES).putLong(chunk).putInt(if (last) 1 else 0).array()
            init(mode, key, GCMParameterSpec(TAG_BYTES * 8, nonce))
        }

    /** Writes to a new file. A crash loses what came after the last [flush]. Not thread-safe. Complete only after [close]. */
    class Writer(private val out: OutputStream, recordingKey: SecretKey) : WritableByteChannel {
        private val key: SecretKey
        private val pending = ByteBuffer.allocate(CHUNK_BYTES)
        private var chunk = 0L
        private var open = true

        /** Plain bytes accepted so far. */
        var size = 0L
            private set

        init {
            val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
            key = fileKey(recordingKey, salt)
            out.write(salt)
        }

        override fun write(source: ByteBuffer): Int {
            if (!open) throw IOException("The staged file is closed")
            val count = source.remaining()
            while (source.hasRemaining()) {
                // A full chunk waits until more follows, because the last one is sealed differently.
                if (!pending.hasRemaining()) seal(last = false)
                val part = source.slice().limit(minOf(source.remaining(), pending.remaining())) as ByteBuffer
                pending.put(part)
                source.position(source.position() + part.limit())
            }
            size += count
            return count
        }

        /** Hands everything so far to the system, so that it outlives this process. */
        fun flush() {
            if (open && pending.position() > 0) seal(last = false)
        }

        private fun seal(last: Boolean) {
            val sealed = cipher(Cipher.ENCRYPT_MODE, key, chunk++, last).doFinal(pending.array(), 0, pending.position())
            try {
                out.write(ByteBuffer.allocate(LENGTH_BYTES + sealed.size).putInt(sealed.size).put(sealed).array())
            } catch (e: IOException) {
                // Part of the chunk may be there. Nothing may follow it, or the chunks behind it would be unreadable.
                open = false
                out.close()
                throw e
            }
            pending.clear()
        }

        override fun isOpen() = open

        override fun close() {
            if (!open) return
            open = false
            out.use { seal(last = true) }
        }
    }

    /** Random access to the plain content. Not thread-safe. */
    class Reader(file: File, recordingKey: SecretKey) : AutoCloseable {
        private class Chunk(val number: Long, val filePosition: Long, val sealedBytes: Int, val start: Long) {
            val end get() = start + sealedBytes - TAG_BYTES
        }

        private val input = RandomAccessFile(file, "r")
        private val key: SecretKey
        private val chunks: List<Chunk>
        private var cachedChunk: Chunk? = null
        private var cached = ByteArray(0)

        /** False when the writer was cut off before it could close the file. */
        val complete: Boolean

        /** Readable plain bytes. */
        val size: Long

        init {
            try {
                val salt = ByteArray(SALT_BYTES)
                if (input.length() >= SALT_BYTES) input.readFully(salt)
                key = fileKey(recordingKey, salt)
                val found = findChunks()
                val closing = found.lastOrNull()?.let { open(it, last = true) }
                complete = closing != null
                // Without its closing chunk the file may end in one that never became whole.
                val lastReadable = complete || found.isEmpty() || open(found.last(), last = false) != null
                chunks = if (lastReadable) found else found.dropLast(1)
                size = chunks.lastOrNull()?.end ?: 0
                if (closing != null) {
                    cachedChunk = found.last()
                    cached = closing
                }
            } catch (e: Exception) {
                input.close()
                throw e
            }
        }

        /** Every chunk whose bytes are all there. The lengths are not secret, and a wrong one fails when it is opened. */
        private fun findChunks(): List<Chunk> {
            val found = mutableListOf<Chunk>()
            val length = input.length()
            val head = ByteArray(LENGTH_BYTES)
            var position = SALT_BYTES.toLong()
            var start = 0L
            while (position + LENGTH_BYTES <= length) {
                input.seek(position)
                input.readFully(head)
                val sealed = ByteBuffer.wrap(head).getInt()
                position += LENGTH_BYTES
                if (sealed !in TAG_BYTES..CHUNK_BYTES + TAG_BYTES || position + sealed > length) break
                val chunk = Chunk(found.size.toLong(), position, sealed, start)
                found += chunk
                position += sealed
                start = chunk.end
            }
            return found
        }

        private fun open(chunk: Chunk, last: Boolean): ByteArray? {
            val sealed = ByteArray(chunk.sealedBytes)
            input.seek(chunk.filePosition)
            input.readFully(sealed)
            return try {
                cipher(Cipher.DECRYPT_MODE, key, chunk.number, last).doFinal(sealed)
            } catch (_: GeneralSecurityException) {
                null
            }
        }

        /** Copies up to [length] bytes from [position]. Returns -1 at the end. Throws [IOException] for altered content. */
        fun read(position: Long, target: ByteArray, offset: Int, length: Int): Int {
            if (position >= size) return -1
            val chunk = cachedChunk?.takeIf { position in it.start..<it.end } ?: chunks[
                chunks.binarySearch { if (it.end <= position) -1 else if (it.start > position) 1 else 0 },
            ]
            if (chunk !== cachedChunk) {
                cached = try {
                    // The closing chunk was opened and cached first; read again it still needs its own mark.
                    open(chunk, last = complete && chunk === chunks.last())
                } catch (e: EOFException) {
                    throw IOException("The staged file changed while it was read", e)
                } ?: throw IOException("The staged file was altered")
                cachedChunk = chunk
            }
            val from = (position - chunk.start).toInt()
            val count = minOf(length, cached.size - from)
            cached.copyInto(target, offset, from, from + count)
            return count
        }

        override fun close() = input.close()
    }
}
