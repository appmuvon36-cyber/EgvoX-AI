package ai.egvox.capture.core.record

import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import java.io.File
import java.io.IOException
import java.security.SecureRandom
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/**
 * The recordings of one account, each in its own folder with its own key (SEC-APP-4). They are kept apart from the
 * cached account data because they outlive a session that ended without the person asking for it (SEC-APP-9).
 *
 * [root] must be private to the app and excluded from backup.
 */
class RecordingStore(private val root: File, private val account: String, private val wrappingKey: () -> SecretKey) {
    private val json = Json { encodeDefaults = true }
    private val home = File(root, account)

    fun create(log: RecordingLog) {
        val folder = folder(log.id)
        check(folder.mkdirs()) { "The recording already exists or cannot be created" }
        keyFile(log.id).write(ByteArray(KEY_BYTES).also(SecureRandom()::nextBytes))
        reserve(log.id).writeBytes(ByteArray(RESERVE_BYTES))
        save(log)
    }

    /** Also works on a full storage: the space kept for this moment is given back first. */
    fun save(log: RecordingLog) {
        val bytes = json.encodeToString(RecordingLog.serializer(), log).toByteArray()
        try {
            logFile(log.id).write(bytes)
        } catch (_: IOException) {
            reserve(log.id).delete()
            logFile(log.id).write(bytes)
        }
    }

    /** Oldest first. A folder whose key or log cannot be read again holds nothing that anyone could open. */
    fun all(): List<RecordingLog> = home.listFiles().orEmpty().mapNotNull { load(it.name) }.sortedBy { it.startedAt }

    fun load(id: String): RecordingLog? {
        val bytes = logFile(id).read() ?: return null
        return try {
            json.decodeFromString(RecordingLog.serializer(), bytes.decodeToString())
        } catch (_: SerializationException) {
            null
        }
    }

    fun key(id: String): SecretKey? = keyFile(id).read()?.let { SecretKeySpec(it, "AES") }

    fun segmentVideo(id: String, index: Int) = File(folder(id), "segment-$index.video")
    fun segmentMeasurements(id: String, index: Int) = File(folder(id), "segment-$index.measurements")
    fun video(id: String) = File(folder(id), "video")
    fun sidecar(id: String) = File(folder(id), "sidecar")

    /** The key goes first: without it the rest is unreadable even if a file cannot be removed. */
    fun delete(id: String) {
        keyFile(id).delete()
        folder(id).deleteRecursively()
    }

    fun usedBytes(): Long = home.walk().filter { it.isFile }.sumOf { it.length() }

    fun deleteAll() {
        home.listFiles().orEmpty().forEach { delete(it.name) }
        home.delete()
    }

    private fun folder(id: String): File {
        require(ID.matches(id)) { "Not a recording ID" }
        return File(home, id)
    }

    private fun reserve(id: String) = File(folder(id), "reserve")
    private fun keyFile(id: String) = SealedFile(File(folder(id), "key"), AesGcmSealer("recording-key:$account:$id", wrappingKey))
    private fun logFile(id: String) = SealedFile(File(folder(id), "log"), AesGcmSealer("recording-log:$account:$id", wrappingKey))

    private companion object {
        const val KEY_BYTES = 32

        /** Several times the size of a log, which grows by about 150 bytes with each event. */
        const val RESERVE_BYTES = 256 * 1024
        val ID = Regex("[0-9a-f-]{36}")
    }
}
