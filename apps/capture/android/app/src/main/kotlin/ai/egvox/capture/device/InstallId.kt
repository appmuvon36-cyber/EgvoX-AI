package ai.egvox.capture.device

import java.io.File
import java.util.UUID

/** Random identifier of this installation. It is not derived from hardware and is not a secret. */
class InstallId(private val file: File) {

    @Synchronized
    fun get(): String {
        val existing = if (file.exists()) runCatching { UUID.fromString(file.readText()).toString() }.getOrNull() else null
        return existing ?: UUID.randomUUID().toString().also { file.writeText(it) }
    }

    /** The server refuses a revoked installation forever, so signing in again registers a new one. */
    @Synchronized
    fun renew() {
        file.delete()
    }
}
