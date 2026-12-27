package ai.egvox.capture.core.auth

import ai.egvox.capture.core.config.CaptureConfig
import ai.egvox.capture.core.net.JSON_MEDIA_TYPE
import ai.egvox.capture.core.net.wireJson
import java.io.IOException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.coroutines.executeAsync

/** Supabase Auth endpoints used by Capture. This is the same account system as the EgvoX web and Expo apps. */
class GoTrueClient(
    private val config: CaptureConfig,
    private val http: OkHttpClient,
    private val nowEpochSeconds: () -> Long = { System.currentTimeMillis() / 1000 },
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    data class SignIn(val session: Session, val totpFactorId: String?)

    suspend fun signIn(email: String, password: String): SignIn {
        val body = buildJsonObject {
            put("email", email)
            put("password", password)
        }
        val response = decode<TokenResponse>(post("token", body, grantType = "password"))
        val factor = response.user.factors.firstOrNull { it.factorType == "totp" && it.status == "verified" }
        return SignIn(response.toSession(), factor?.id)
    }

    suspend fun refresh(refreshToken: String): Session =
        decode<TokenResponse>(
            post("token", buildJsonObject { put("refresh_token", refreshToken) }, grantType = "refresh_token"),
        ).toSession()

    suspend fun verifyTotp(session: Session, factorId: String, code: String): Session {
        val challenge = decode<ChallengeResponse>(
            post("factors/$factorId/challenge", JsonObject(emptyMap()), accessToken = session.accessToken),
        )
        val body = buildJsonObject {
            put("challenge_id", challenge.id)
            put("code", code)
        }
        return decode<TokenResponse>(
            post("factors/$factorId/verify", body, accessToken = session.accessToken, mfa = true),
        ).toSession()
    }

    /** Ends this device's session only; other signed-in EgvoX clients keep theirs. */
    suspend fun signOut(accessToken: String) {
        post("logout", JsonObject(emptyMap()), accessToken = accessToken, scope = "local")
    }

    private fun TokenResponse.toSession() = Session(
        accessToken = accessToken,
        refreshToken = refreshToken,
        expiresAtEpochSeconds = nowEpochSeconds() + expiresIn,
        userId = user.id,
        email = user.email.orEmpty(),
    )

    private suspend fun post(
        path: String,
        body: JsonElement,
        grantType: String? = null,
        scope: String? = null,
        accessToken: String? = null,
        mfa: Boolean = false,
    ): String = withContext(io) {
        val url = config.supabaseUrl.newBuilder()
            .addPathSegments("auth/v1/$path")
            .apply {
                grantType?.let { addQueryParameter("grant_type", it) }
                scope?.let { addQueryParameter("scope", it) }
            }
            .build()
        val request = Request.Builder()
            .url(url)
            .header("apikey", config.supabaseKey)
            .apply { accessToken?.let { header("Authorization", "Bearer $it") } }
            .post(body.toString().toRequestBody(JSON_MEDIA_TYPE))
            .build()
        try {
            http.newCall(request).executeAsync().use { response ->
                val text = response.body.string()
                if (!response.isSuccessful) throw AuthException(failure(response.code, text, mfa))
                text
            }
        } catch (_: IOException) {
            throw AuthException(AuthFailure.NETWORK)
        }
    }

    private inline fun <reified T> decode(text: String): T = try {
        wireJson.decodeFromString<T>(text)
    } catch (_: SerializationException) {
        throw AuthException(AuthFailure.SERVER)
    }

    private fun failure(status: Int, text: String, mfa: Boolean): AuthFailure {
        val code = runCatching { wireJson.decodeFromString<ErrorResponse>(text).errorCode }.getOrNull()
        return when {
            status == 429 -> AuthFailure.RATE_LIMITED
            // Anything but an explicit credential rejection must not sign the user out.
            status !in CREDENTIAL_REJECTIONS -> AuthFailure.SERVER
            code == "email_not_confirmed" -> AuthFailure.EMAIL_NOT_CONFIRMED
            mfa -> AuthFailure.INVALID_MFA_CODE
            else -> AuthFailure.INVALID_CREDENTIALS
        }
    }

    @Serializable
    private data class TokenResponse(
        @SerialName("access_token") val accessToken: String,
        @SerialName("refresh_token") val refreshToken: String,
        @SerialName("expires_in") val expiresIn: Long,
        val user: User,
    )

    @Serializable
    private data class User(val id: String, val email: String? = null, val factors: List<Factor> = emptyList())

    @Serializable
    private data class Factor(
        val id: String,
        @SerialName("factor_type") val factorType: String,
        val status: String,
    )

    @Serializable
    private data class ChallengeResponse(val id: String)

    @Serializable
    private data class ErrorResponse(@SerialName("error_code") val errorCode: String? = null)

    private companion object {
        val CREDENTIAL_REJECTIONS = setOf(400, 401, 403, 422)
    }
}
