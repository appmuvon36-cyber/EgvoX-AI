package ai.egvox.capture.core.auth

import ai.egvox.capture.core.crypto.SealedFile
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

class SealedSessionStore(
    private val file: SealedFile,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) : SessionStore {
    override suspend fun load(): Session? = withContext(io) {
        val plain = file.read() ?: return@withContext null
        try {
            Json.decodeFromString<Session>(plain.decodeToString())
        } catch (_: SerializationException) {
            file.delete()
            null
        }
    }

    override suspend fun save(session: Session) = withContext(io) {
        file.write(Json.encodeToString(session).encodeToByteArray())
    }

    override suspend fun clear() = withContext(io) { file.delete() }
}
