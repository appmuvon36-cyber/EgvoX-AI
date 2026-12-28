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
 * Encrypted media written front to back, so no plain copy ever reaches the storage. The content is split into chunks of
 * equal size, each sealed with AES-256-GCM. A nonce is the chunk number and a mark on the last chunk, which is safe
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

    /** Writes to a new file. A crash loses at most the last [chunkBytes]. Not thread-safe. Content is complete only after [close]. */
    class Writer(
        private val out: OutputStream,
        recordingKey: SecretKey,
        chunkBytes: Int = CHUNK_BYTES,
    ) : WritableByteChannel {
        private val key: SecretKey
        private val pending = ByteBuffer.allocate(chunkBytes)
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

        private fun seal(last: Boolean) {
            val sealed = cipher(Cipher.ENCRYPT_MODE, key, chunk++, last).doFinal(pending.array(), 0, pending.position())
            try {
                out.write(sealed)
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
    class Reader(file: File, recordingKey: SecretKey, private val chunkBytes: Int = CHUNK_BYTES) : AutoCloseable {
        private val sealedBytes = chunkBytes + TAG_BYTES
        private val input = RandomAccessFile(file, "r")
        private val key: SecretKey
        private var cachedChunk = -1L
        private var cached = ByteArray(0)

        /** False when the writer was cut off before it could close the file. */
        val complete: Boolean

        /** Readable plain bytes. */
        val size: Long

        private val lastChunk: Long

        init {
            try {
                val salt = ByteArray(SALT_BYTES)
                val length = maxOf(input.length() - SALT_BYTES, 0)
                if (input.length() >= SALT_BYTES) input.readFully(salt)
                key = fileKey(recordingKey, salt)
                val whole = length / sealedBytes
                val rest = (length % sealedBytes).toInt()
                val candidate = if (rest == 0) whole - 1 else whole
                val end = if (rest == 0) sealedBytes else rest
                val closing = if (candidate >= 0 && end >= TAG_BYTES) open(candidate, end, last = true) else null
                complete = closing != null
                lastChunk = if (complete) candidate else -1
                size = if (closing != null) candidate * chunkBytes + closing.size else whole * chunkBytes
                if (closing != null) {
                    cachedChunk = candidate
                    cached = closing
                }
            } catch (e: Exception) {
                input.close()
                throw e
            }
        }

        private fun open(chunk: Long, length: Int, last: Boolean): ByteArray? {
            val sealed = ByteArray(length)
            input.seek(SALT_BYTES + chunk * sealedBytes)
            input.readFully(sealed)
            return try {
                cipher(Cipher.DECRYPT_MODE, key, chunk, last).doFinal(sealed)
            } catch (_: GeneralSecurityException) {
                null
            }
        }

        /** Copies up to [length] bytes from [position]. Returns -1 at the end. Throws [IOException] for altered content. */
        fun read(position: Long, target: ByteArray, offset: Int, length: Int): Int {
            if (position >= size) return -1
            val chunk = position / chunkBytes
            if (chunk != cachedChunk) {
                cached = try {
                    // The closing chunk was opened and cached first; read again it still needs its own mark.
                    val end = if (chunk == lastChunk) (size - chunk * chunkBytes).toInt() + TAG_BYTES else sealedBytes
                    open(chunk, end, last = chunk == lastChunk)
                } catch (e: EOFException) {
                    throw IOException("The staged file changed while it was read", e)
                } ?: throw IOException("The staged file was altered")
                cachedChunk = chunk
            }
            val from = (position % chunkBytes).toInt()
            val count = minOf(length, cached.size - from)
            cached.copyInto(target, offset, from, from + count)
            return count
        }

        override fun close() = input.close()
    }
}
