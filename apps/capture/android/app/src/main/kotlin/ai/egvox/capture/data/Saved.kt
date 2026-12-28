package ai.egvox.capture.data

import ai.egvox.capture.core.net.wireJson
import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException

/** A server answer and when it was received. */
data class Saved<T>(val value: T, val at: Instant)

internal suspend fun <T> CachedDocumentDao.save(name: String, serializer: KSerializer<T>, value: T, at: Instant) =
    save(CachedDocument(name, wireJson.encodeToString(serializer, value), at.toEpochMilli()))

/** A copy written by another app version may not be readable; it is then simply not there. */
internal fun <T> CachedDocument.read(serializer: KSerializer<T>): Saved<T>? = try {
    Saved(wireJson.decodeFromString(serializer, json), Instant.ofEpochMilli(savedAtEpochMillis))
} catch (_: SerializationException) {
    null
}
