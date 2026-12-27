package ai.egvox.capture.core

import ai.egvox.capture.core.auth.GoTrueClient
import ai.egvox.capture.core.auth.SessionManager
import ai.egvox.capture.core.net.ApiClient
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.rules.ExternalResource

/** A signed-in [ApiClient] against an in-process server. */
class ApiFixture : ExternalResource() {
    val server = MockWebServer()
    lateinit var sessions: SessionManager
        private set
    lateinit var api: ApiClient
        private set
    var deviceId: String? = null

    override fun before() {
        server.start()
        val config = testConfig(server)
        val http = OkHttpClient()
        sessions = SessionManager(GoTrueClient(config, http, { 1_000 }), MemorySessionStore(session("a1"))) { 1_000 }
        api = ApiClient(config, http, sessions, { "en" }, { deviceId })
    }

    override fun after() = server.close()
}
