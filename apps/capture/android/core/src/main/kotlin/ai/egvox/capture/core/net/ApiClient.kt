package ai.egvox.capture.core.net

import ai.egvox.capture.core.auth.AuthException
import ai.egvox.capture.core.auth.AuthFailure
import ai.egvox.capture.core.auth.SessionManager
import ai.egvox.capture.core.config.CaptureConfig
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.coroutines.executeAsync

enum class HttpMethod { GET, POST, PUT, PATCH, DELETE }

sealed class ApiException(message: String) : Exception(message) {
    class Offline : ApiException("offline")
    class SignedOut : ApiException("signed out")
    class DeviceRevoked(val requestId: String?) : ApiException("device revoked")
    class MalformedResponse(val requestId: String?) : ApiException("malformed response")

    /** [userMessage] is the server's localized text. It is shown to the user but kept out of the exception message. */
    class Rejected(
        val status: Int,
        val code: String?,
        val userMessage: String?,
        val requestId: String?,
        val details: JsonObject = JsonObject(emptyMap()),
    ) : ApiException("rejected with status $status")
}

/** Transport for the EgvoX FastAPI `/api/v1` contract: the only business API the app talks to. */
class ApiClient(
    private val config: CaptureConfig,
    private val http: OkHttpClient,
    private val sessions: SessionManager,
    private val languageTag: () -> String,
    private val deviceId: () -> String? = { null },
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    private class Reply(val status: Int, val body: String, val requestId: String?)

    /**
     * [idempotencyKey] must be created by the caller and reused when the same command is retried.
     * [path] is relative to `/api/v1`, for example `me`.
     */
    suspend fun <T> call(
        method: HttpMethod,
        path: String,
        response: KSerializer<T>,
        body: JsonElement? = null,
        query: Map<String, String> = emptyMap(),
        idempotencyKey: String? = null,
    ): T {
        val reply = authorized { token -> send(method, path, body, query, idempotencyKey, token) }
        return try {
            wireJson.decodeFromString(response, reply.body.ifEmpty { "{}" })
        } catch (_: SerializationException) {
            throw ApiException.MalformedResponse(reply.requestId)
        }
    }

    private suspend fun authorized(send: suspend (String) -> Reply): Reply {
        val token = token { sessions.accessToken() }
        var reply = send(token)
        if (reply.status == 401) {
            val renewed = token { sessions.accessTokenAfterRejection(token) }
            reply = send(renewed)
            if (reply.status == 401) {
                sessions.sessionRejected(renewed)
                throw ApiException.SignedOut()
            }
        }
        if (reply.status in 200..299) return reply
        val error = rejection(reply)
        if (error.code == DEVICE_REVOKED) {
            sessions.deviceRevoked()
            throw ApiException.DeviceRevoked(error.requestId)
        }
        throw error
    }

    private suspend fun token(source: suspend () -> String?): String = try {
        source() ?: throw ApiException.SignedOut()
    } catch (e: AuthException) {
        if (e.failure == AuthFailure.NETWORK) throw ApiException.Offline()
        throw ApiException.Rejected(status = 503, code = null, userMessage = null, requestId = null)
    }

    private suspend fun send(
        method: HttpMethod,
        path: String,
        body: JsonElement?,
        query: Map<String, String>,
        idempotencyKey: String?,
        token: String,
    ): Reply = withContext(io) {
        val url = config.apiUrl.newBuilder()
            .addPathSegments("api/v1/$path")
            .apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }
            .build()
        val sentRequestId = UUID.randomUUID().toString()
        val payload = body?.toString()?.toRequestBody(JSON_MEDIA_TYPE)
            ?: if (method == HttpMethod.GET || method == HttpMethod.DELETE) null else EMPTY_JSON.toRequestBody(JSON_MEDIA_TYPE)
        val request = Request.Builder()
            .url(url)
            .method(method.name, payload)
            .header("Accept", "application/json")
            .header("Accept-Language", languageTag())
            .header("Authorization", "Bearer $token")
            .header("X-Request-ID", sentRequestId)
            .apply {
                idempotencyKey?.let { header("Idempotency-Key", it) }
                deviceId()?.let { header("X-Egvox-Device-Id", it) }
            }
            .build()
        try {
            http.newCall(request).executeAsync().use {
                Reply(it.code, it.body.string(), it.header("X-Request-ID") ?: sentRequestId)
            }
        } catch (_: IOException) {
            throw ApiException.Offline()
        }
    }

    private fun rejection(reply: Reply): ApiException.Rejected {
        val envelope = runCatching { wireJson.decodeFromString<ErrorEnvelope>(reply.body) }.getOrNull()
        // FastAPI raises domain errors as HTTPException(detail={"code": ...}); the envelope then carries the specific
        // code in `details` and a generic one at the top level.
        val specific = runCatching { envelope?.error?.details?.get("code")?.jsonPrimitive?.contentOrNull }.getOrNull()
        return ApiException.Rejected(
            status = reply.status,
            code = specific ?: envelope?.error?.code,
            userMessage = envelope?.error?.message,
            requestId = envelope?.requestId ?: reply.requestId,
            details = envelope?.error?.details ?: JsonObject(emptyMap()),
        )
    }

    @Serializable
    private data class ErrorEnvelope(val error: Error, @SerialName("request_id") val requestId: String? = null)

    @Serializable
    private data class Error(
        val code: String? = null,
        val message: String? = null,
        val details: JsonObject = JsonObject(emptyMap()),
    )

    private companion object {
        const val DEVICE_REVOKED = "device_revoked"
        const val EMPTY_JSON = "{}"
    }
}
