package ai.egvox.capture.core.config

import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Public runtime configuration. Only publishable values belong here. */
class CaptureConfig private constructor(
    val apiUrl: HttpUrl,
    val supabaseUrl: HttpUrl,
    val supabaseKey: String,
) {
    enum class Problem { API_URL, SUPABASE_URL, SUPABASE_KEY, PRIVILEGED_KEY }

    sealed interface Result {
        data class Valid(val config: CaptureConfig) : Result
        data class Invalid(val problems: Set<Problem>) : Result
    }

    companion object {
        /** Fails closed: any missing, non-HTTPS or privileged value makes the whole configuration invalid. */
        fun parse(apiUrl: String, supabaseUrl: String, supabaseKey: String): Result =
            parse(apiUrl, supabaseUrl, supabaseKey, requireHttps = true)

        internal fun parse(apiUrl: String, supabaseUrl: String, supabaseKey: String, requireHttps: Boolean): Result {
            val api = origin(apiUrl, requireHttps)
            val supabase = origin(supabaseUrl, requireHttps)
            val key = supabaseKey.trim()
            val problems = buildSet {
                if (api == null) add(Problem.API_URL)
                if (supabase == null) add(Problem.SUPABASE_URL)
                if (key.isEmpty()) add(Problem.SUPABASE_KEY)
                if (isPrivileged(key)) add(Problem.PRIVILEGED_KEY)
            }
            if (api == null || supabase == null || problems.isNotEmpty()) return Result.Invalid(problems)
            return Result.Valid(CaptureConfig(api, supabase, key))
        }

        private fun origin(value: String, requireHttps: Boolean): HttpUrl? {
            val url = value.trim().toHttpUrlOrNull() ?: return null
            if (requireHttps && !url.isHttps) return null
            if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
            if (url.query != null || url.fragment != null || url.encodedPath != "/") return null
            return url
        }

        /** Detects a Supabase secret key or a service-role JWT, neither of which may ever ship in an app. */
        private fun isPrivileged(key: String): Boolean {
            if (key.startsWith("sb_secret_")) return true
            val payload = key.split('.').takeIf { it.size == 3 }?.get(1) ?: return false
            val role = runCatching {
                Json.parseToJsonElement(String(Base64.getUrlDecoder().decode(payload)))
                    .jsonObject["role"]?.jsonPrimitive?.content
            }.getOrNull()
            return role != "anon"
        }
    }
}
