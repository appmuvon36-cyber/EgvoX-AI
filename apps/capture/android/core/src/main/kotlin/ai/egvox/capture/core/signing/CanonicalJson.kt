package ai.egvox.capture.core.signing

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException

class NotCanonicalException(message: String) : Exception(message)

/** Canonical JSON of CANONICAL_JSON_AND_SIGNING.md: RFC 8785 without fractions and with ASCII snake_case keys. */
object CanonicalJson {
    const val MAX_BYTES = 1024 * 1024
    private const val MAX_SAFE_INTEGER = 9_007_199_254_740_991L
    private const val MAX_DEPTH = 16
    private val KEY = Regex("[a-z][a-z0-9_]{0,63}")
    private val INTEGER = Regex("-?(0|[1-9][0-9]{0,15})")

    fun encode(value: JsonElement): ByteArray = buildString { write(value, 1) }.toByteArray()

    /**
     * Reads bytes that must already be canonical. The parser keeps the last duplicate key and tolerates spacing, so
     * encoding the result again and comparing bytes is what refuses duplicates, spacing, key order and other spellings.
     */
    fun parse(bytes: ByteArray): JsonElement {
        if (bytes.size > MAX_BYTES) throw NotCanonicalException("payload is too large")
        val value = try {
            Json.parseToJsonElement(Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString())
        } catch (_: CharacterCodingException) {
            throw NotCanonicalException("payload is not valid UTF-8")
        } catch (_: SerializationException) {
            throw NotCanonicalException("payload is not valid JSON")
        }
        if (!encode(value).contentEquals(bytes)) throw NotCanonicalException("payload is not canonical JSON")
        return value
    }

    private fun StringBuilder.write(value: JsonElement, depth: Int) {
        if (value !is JsonPrimitive && depth > MAX_DEPTH) throw NotCanonicalException("nesting is too deep")
        when (value) {
            is JsonObject -> {
                append('{')
                // Keys are ASCII, so string order equals byte order.
                value.keys.sorted().forEachIndexed { index, key ->
                    if (!KEY.matches(key)) throw NotCanonicalException("object keys must be lowercase snake_case")
                    if (index > 0) append(',')
                    append('"').append(key).append("\":")
                    write(value.getValue(key), depth + 1)
                }
                append('}')
            }
            is JsonArray -> {
                append('[')
                value.forEachIndexed { index, item ->
                    if (index > 0) append(',')
                    write(item, depth + 1)
                }
                append(']')
            }
            is JsonNull -> append("null")
            is JsonPrimitive -> if (value.isString) writeString(value.content) else writeLiteral(value.content)
        }
    }

    private fun StringBuilder.writeLiteral(content: String) {
        if (content == "true" || content == "false") {
            append(content)
            return
        }
        val number = content.takeIf(INTEGER::matches)?.toLong()
        if (number == null || number !in -MAX_SAFE_INTEGER..MAX_SAFE_INTEGER) {
            throw NotCanonicalException("numbers must be integers within 53 bits")
        }
        append(number)
    }

    private fun StringBuilder.writeString(text: String) {
        append('"')
        var index = 0
        while (index < text.length) {
            val char = text[index]
            when {
                char == '"' -> append("\\\"")
                char == '\\' -> append("\\\\")
                char == '\b' -> append("\\b")
                char == '\t' -> append("\\t")
                char == '\n' -> append("\\n")
                char == '\u000c' -> append("\\f")
                char == '\r' -> append("\\r")
                char < ' ' -> append("\\u00").append(char.code.toString(16).padStart(2, '0'))
                char.isHighSurrogate() && index + 1 < text.length && text[index + 1].isLowSurrogate() ->
                    append(char).append(text[++index])
                char.isSurrogate() -> throw NotCanonicalException("strings must not contain lone surrogates")
                else -> append(char)
            }
            index++
        }
        append('"')
    }
}
