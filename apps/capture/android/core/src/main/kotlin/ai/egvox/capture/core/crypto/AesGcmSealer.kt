package ai.egvox.capture.core.crypto

import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * AES-256-GCM envelope: one version byte, one IV-length byte, IV, ciphertext with tag. The provider chooses the IV
 * because Android Keystore refuses caller-supplied ones. [purpose] is authenticated, so a blob sealed for one use
 * cannot be opened as another.
 */
class AesGcmSealer(private val purpose: String, private val key: () -> SecretKey) {

    fun seal(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(purpose.toByteArray())
        val encrypted = cipher.doFinal(plain)
        return ByteBuffer.allocate(2 + cipher.iv.size + encrypted.size)
            .put(VERSION).put(cipher.iv.size.toByte()).put(cipher.iv).put(encrypted).array()
    }

    /** Throws [GeneralSecurityException] for any blob that is malformed, altered, or sealed with another key. */
    fun open(sealed: ByteArray): ByteArray {
        if (sealed.size < 2 + IV_BYTES + TAG_BITS / 8 || sealed[0] != VERSION || sealed[1].toInt() != IV_BYTES) {
            throw GeneralSecurityException("Unsupported envelope")
        }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, sealed, 2, IV_BYTES))
        cipher.updateAAD(purpose.toByteArray())
        return cipher.doFinal(sealed, 2 + IV_BYTES, sealed.size - 2 - IV_BYTES)
    }

    private companion object {
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val VERSION: Byte = 1
        const val IV_BYTES = 12
        const val TAG_BITS = 128
    }
}
