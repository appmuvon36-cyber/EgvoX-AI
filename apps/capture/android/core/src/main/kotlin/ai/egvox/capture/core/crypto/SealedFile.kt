package ai.egvox.capture.core.crypto

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.GeneralSecurityException

/** One encrypted value on disk, replaced atomically so a crash never leaves a half-written secret. */
class SealedFile(private val file: File, private val sealer: AesGcmSealer) {

    /** Returns null when absent. An unreadable value (altered file, lost Keystore key) is deleted and treated as absent. */
    fun read(): ByteArray? {
        if (!file.exists()) return null
        return try {
            sealer.open(file.readBytes())
        } catch (_: GeneralSecurityException) {
            delete()
            null
        }
    }

    fun write(plain: ByteArray) {
        val temporary = File(file.path + ".tmp")
        temporary.writeBytes(sealer.seal(plain))
        Files.move(temporary.toPath(), file.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
    }

    fun delete() {
        Files.deleteIfExists(file.toPath())
    }
}
