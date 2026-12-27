package ai.egvox.capture.core.net

import ai.egvox.capture.core.MemorySessionStore
import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.auth.GoTrueClient
import ai.egvox.capture.core.auth.SessionManager
import ai.egvox.capture.core.auth.SignOutReason
import ai.egvox.capture.core.json
import ai.egvox.capture.core.session
import ai.egvox.capture.core.testConfig
import ai.egvox.capture.core.tokenJson
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.Serializable
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class ApiClientTest {
    @Serializable
    data class Pong(val ok: Boolean)

    private val server = MockWebServer()
    private val store = MemorySessionStore(session("a1"))
    private lateinit var sessions: SessionManager
    private lateinit var api: ApiClient

    @Before
    fun start() {
        server.start()
        val config = testConfig(server)
        val http = OkHttpClient()
        sessions = SessionManager(GoTrueClient(config, http, { 1_000 }), store) { 1_000 }
        api = ApiClient(config, http, sessions, { "id" })
    }

    @After fun stop() = server.close()

    private suspend fun ping(key: String? = null) = api.call(HttpMethod.POST, "ping", Pong.serializer(), idempotencyKey = key)

    private suspend inline fun <reified E : ApiException> expect(block: suspend () -> Unit): E {
        try {
            block()
        } catch (e: ApiException) {
            if (e is E) return e
            throw e
        }
        fail("expected ${E::class.simpleName}")
        error("unreachable")
    }

    @Test
    fun `request carries identity, locale, correlation and idempotency headers`() = runTest {
        sessions.restore()
        server.enqueue(json(200, """{"ok":true,"added_later":1}"""))

        assertTrue(ping("key-1").ok)

        val request = server.takeRequest()
        assertEquals("/api/v1/ping", request.target)
        assertEquals("Bearer a1", request.headers["Authorization"])
        assertEquals("id", request.headers["Accept-Language"])
        assertEquals("key-1", request.headers["Idempotency-Key"])
        assertNotNull(request.headers["X-Request-ID"])
        assertNull("the API must not receive the Supabase key", request.headers["apikey"])
    }

    @Test
    fun `a 401 refreshes once and retries with the same idempotency key`() = runTest {
        sessions.restore()
        server.enqueue(json(401, "{}"))
        server.enqueue(tokenJson("a2"))
        server.enqueue(json(200, """{"ok":true}"""))

        ping("key-1")

        assertEquals("key-1", server.takeRequest().headers["Idempotency-Key"])
        server.takeRequest()
        val retry = server.takeRequest()
        assertEquals("Bearer a2", retry.headers["Authorization"])
        assertEquals("key-1", retry.headers["Idempotency-Key"])
    }

    @Test
    fun `a second 401 ends the session without looping`() = runTest {
        sessions.restore()
        server.enqueue(json(401, "{}"))
        server.enqueue(tokenJson("a2"))
        server.enqueue(json(401, "{}"))

        expect<ApiException.SignedOut> { ping() }

        assertEquals(3, server.requestCount)
        assertEquals(AuthState.SignedOut(SignOutReason.SESSION_EXPIRED), sessions.state.value)
    }

    @Test
    fun `a revoked device is signed out and its session erased`() = runTest {
        sessions.restore()
        server.enqueue(
            json(403, """{"error":{"code":"HTTP_ERROR","message":"Revoked","details":{"code":"device_revoked"}},"request_id":"r1"}"""),
        )
        server.enqueue(json(204, ""))

        assertEquals("r1", expect<ApiException.DeviceRevoked> { ping() }.requestId)
        assertEquals(AuthState.SignedOut(SignOutReason.DEVICE_REVOKED), sessions.state.value)
        assertNull(store.saved)
    }

    @Test
    fun `error envelope is exposed but not placed in the exception message`() = runTest {
        sessions.restore()
        server.enqueue(json(422, """{"error":{"code":"VALIDATION_ERROR","message":"Private text","details":{}},"request_id":"r2"}"""))

        val error = expect<ApiException.Rejected> { ping() }

        assertEquals(422, error.status)
        assertEquals("VALIDATION_ERROR", error.code)
        assertEquals("Private text", error.userMessage)
        assertFalse(error.message.orEmpty().contains("Private"))
    }

    @Test
    fun `transport failure keeps the session`() = runTest {
        sessions.restore()
        server.close()
        expect<ApiException.Offline> { ping() }
        assertTrue(sessions.state.value is AuthState.SignedIn)
    }

    @Test
    fun `nothing is sent when signed out`() = runTest {
        store.saved = null
        sessions.restore()
        expect<ApiException.SignedOut> { ping() }
        assertEquals(0, server.requestCount)
    }

    @Test
    fun `non-JSON success is reported as malformed`() = runTest {
        sessions.restore()
        server.enqueue(json(200, "<html>"))
        expect<ApiException.MalformedResponse> { ping() }
    }
}
