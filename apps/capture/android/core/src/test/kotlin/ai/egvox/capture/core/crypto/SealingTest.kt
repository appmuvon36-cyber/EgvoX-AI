package ai.egvox.capture.core.crypto

import java.security.GeneralSecurityException
import javax.crypto.KeyGenerator
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SealingTest {
    @get:Rule val folder = TemporaryFolder()

    private val key = newKey()
    private val sealer = AesGcmSealer("session") { key }
    private val secret = "refresh-token".toByteArray()

    private fun newKey() = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test
    fun `sealed data opens again and never repeats`() {
        val first = sealer.seal(secret)
        assertArrayEquals(secret, sealer.open(first))
        assertFalse(first.contentEquals(sealer.seal(secret)))
    }

    @Test
    fun `alteration, another key and another purpose are all refused`() {
        val sealed = sealer.seal(secret)
        for (index in sealed.indices) {
            val altered = sealed.copyOf().also { it[index] = (it[index].toInt() xor 1).toByte() }
            assertThrows(GeneralSecurityException::class.java) { sealer.open(altered) }
        }
        val otherKey = newKey()
        assertThrows(GeneralSecurityException::class.java) { AesGcmSealer("session") { otherKey }.open(sealed) }
        assertThrows(GeneralSecurityException::class.java) { AesGcmSealer("database") { key }.open(sealed) }
        assertThrows(GeneralSecurityException::class.java) { sealer.open(ByteArray(0)) }
    }

    @Test
    fun `file holds no plaintext and an unreadable file is removed`() {
        val path = folder.root.resolve("session.bin")
        val file = SealedFile(path, sealer)
        assertNull(file.read())

        file.write("old".toByteArray())
        file.write(secret)
        assertArrayEquals(secret, file.read())
        assertFalse(path.readBytes().decodeToString().contains("refresh-token"))

        path.writeBytes(ByteArray(64))
        assertNull(file.read())
        assertFalse(path.exists())
    }
}
