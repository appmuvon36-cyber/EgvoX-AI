package ai.egvox.capture.core.model

import ai.egvox.capture.core.net.wireJson
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/** The content is not the file that the signed manifest names. */
class ModelFileException : IOException("The model file does not match its manifest")

/**
 * Model files of this phone by hash, and the last list of revoked versions. Neither is personal, so both outlive an
 * account. [root] must be private to the app and left out of backups.
 */
class ModelStore(private val root: File) {
    /** A file may belong to several models. It goes when all of them are revoked. */
    @Serializable
    private data class Owner(val bundle: String, val model: String)

    @Serializable
    private data class Index(val revoked: Set<String>? = null, val files: Map<String, Set<Owner>> = emptyMap())

    private val indexFile = File(root, "index.json")
    private var index: Index = try {
        if (indexFile.exists()) wireJson.decodeFromString(Index.serializer(), indexFile.readText()) else Index()
    } catch (_: IOException) {
        Index()
    } catch (_: SerializationException) {
        Index()
    }

    /** Null until the server was asked once, or when the list cannot be read. No model is used without a list. */
    val revoked: Set<String>? @Synchronized get() = index.revoked

    @Synchronized
    fun replaceRevoked(ids: Set<String>) = save(index.copy(revoked = ids))

    init {
        // What a download left behind when the app was closed.
        root.listFiles().orEmpty().filter { it.name.endsWith(PART) }.forEach { it.delete() }
    }

    /** Deletes what only revoked models need, except those [inUse]. */
    @Synchronized
    fun deleteRevoked(inUse: Set<String>) {
        val revoked = index.revoked.orEmpty()
        val kept = index.files.filterValues { owners ->
            owners.any { it.model in inUse || it.bundle !in revoked && it.model !in revoked }
        }
        root.listFiles().orEmpty().filter { it != indexFile && !it.name.endsWith(PART) && it.name !in kept }.forEach { it.delete() }
        if (kept.size != index.files.size) save(index.copy(files = kept))
    }

    /** Reads the whole file. A damaged one is deleted. */
    @Synchronized
    fun has(file: ModelFile): Boolean {
        val stored = File(root, file.sha256)
        if (!stored.exists()) return false
        val intact = stored.length() == file.bytes &&
            stored.inputStream().use { copy(it, null, file.bytes) } == file.sha256
        if (!intact) stored.delete()
        return intact
    }

    /** Notes that [model] needs its files, before the first of them is written. */
    @Synchronized
    fun claim(bundle: ModelBundle, model: DetectionModel) {
        val owner = Owner(bundle.versionId, model.versionId)
        val files = index.files + model.files.associate { it.sha256 to index.files[it.sha256].orEmpty() + owner }
        if (files != index.files) save(index.copy(files = files))
    }

    /** Keeps [content] only if it is exactly [file]. [proceed] is asked between blocks and may throw to stop. */
    fun receive(file: ModelFile, content: InputStream, proceed: () -> Unit) {
        root.mkdirs()
        val part = File.createTempFile(file.sha256, PART, root)
        try {
            val hash = part.outputStream().use { out ->
                copy(content, { buffer, count -> proceed(); out.write(buffer, 0, count) }, file.bytes).also { out.fd.sync() }
            }
            if (hash != file.sha256 || part.length() != file.bytes) throw ModelFileException()
            if (!part.renameTo(File(root, file.sha256))) throw IOException("The model file cannot be stored")
        } finally {
            part.delete()
        }
    }

    /** Returns the hash. Stops as soon as more than [limit] bytes arrive. */
    private fun copy(source: InputStream, write: ((ByteArray, Int) -> Unit)?, limit: Long): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val count = source.read(buffer)
            if (count < 0) return digest.digest().toHexString()
            total += count
            if (total > limit) throw ModelFileException()
            digest.update(buffer, 0, count)
            write?.invoke(buffer, count)
        }
    }

    private fun save(next: Index) {
        root.mkdirs()
        val part = File(root, "index$PART")
        part.outputStream().use {
            it.write(wireJson.encodeToString(Index.serializer(), next).toByteArray())
            it.fd.sync()
        }
        if (!part.renameTo(indexFile)) throw IOException("The model index cannot be stored")
        index = next
    }

    private companion object {
        const val PART = ".part"
    }
}
