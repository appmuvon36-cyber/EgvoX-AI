package ai.egvox.capture.core

import ai.egvox.capture.core.auth.Session
import ai.egvox.capture.core.auth.SessionStore
import ai.egvox.capture.core.config.CaptureConfig
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class MemorySessionStore(var saved: Session? = null) : SessionStore {
    override suspend fun load() = saved
    override suspend fun save(session: Session) {
        saved = session
    }
    override suspend fun clear() {
        saved = null
    }
}

fun testConfig(server: MockWebServer): CaptureConfig {
    val origin = server.url("/").toString()
    val result = CaptureConfig.parse(origin, origin, "sb_publishable_test", requireHttps = false)
    return (result as CaptureConfig.Result.Valid).config
}

fun json(status: Int, body: String): MockResponse =
    MockResponse.Builder().code(status).addHeader("Content-Type", "application/json").body(body).build()

fun tokenJson(access: String, refresh: String = "refresh-$access", factors: String = "[]") = json(
    200,
    """{"access_token":"$access","refresh_token":"$refresh","expires_in":3600,"token_type":"bearer",
       "user":{"id":"user-1","email":"test@example.invalid","factors":$factors}}""",
)

fun session(access: String = "a1", expiresAt: Long = 10_000) =
    Session(access, "refresh-$access", expiresAt, "user-1", "test@example.invalid")
