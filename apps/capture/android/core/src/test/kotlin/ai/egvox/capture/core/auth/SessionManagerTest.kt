package ai.egvox.capture.core.auth

import ai.egvox.capture.core.MemorySessionStore
import ai.egvox.capture.core.json
import ai.egvox.capture.core.session
import ai.egvox.capture.core.testConfig
import ai.egvox.capture.core.tokenJson
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

class SessionManagerTest {
    private val server = MockWebServer()
    private var now = 1_000L

    @Before fun start() = server.start()
    @After fun stop() = server.close()

    private fun manager(store: SessionStore) =
        SessionManager(GoTrueClient(testConfig(server), OkHttpClient(), { now }), store) { now }

    private suspend fun failureOf(block: suspend () -> Unit): AuthFailure {
        try {
            block()
        } catch (e: AuthException) {
            return e.failure
        }
        fail("expected AuthException")
        error("unreachable")
    }

    @Test
    fun `password sign-in stores the session`() = runTest {
        val store = MemorySessionStore()
        val manager = manager(store)
        server.enqueue(tokenJson("a1"))

        manager.signIn(" test@example.invalid ", "secret")

        assertEquals(AuthState.SignedIn("user-1", "test@example.invalid"), manager.state.value)
        assertEquals(4_600L, store.saved?.expiresAtEpochSeconds)
        val request = server.takeRequest()
        assertEquals("/auth/v1/token?grant_type=password", request.target)
        assertEquals("sb_publishable_test", request.headers["apikey"])
        assertEquals("""{"email":"test@example.invalid","password":"secret"}""", request.body?.utf8())
    }

    @Test
    fun `account with a verified authenticator stores nothing until the code is checked`() = runTest {
        val store = MemorySessionStore()
        val manager = manager(store)
        server.enqueue(tokenJson("aal1", factors = """[{"id":"f1","factor_type":"totp","status":"verified"}]"""))
        manager.signIn("test@example.invalid", "secret")

        assertEquals(AuthState.MfaRequired, manager.state.value)
        assertNull(store.saved)
        assertNull(manager.accessToken())

        server.enqueue(json(200, """{"id":"c1"}"""))
        server.enqueue(json(422, """{"error_code":"mfa_verification_failed"}"""))
        assertEquals(AuthFailure.INVALID_MFA_CODE, failureOf { manager.submitMfaCode("000000") })
        assertEquals(AuthState.MfaRequired, manager.state.value)

        server.enqueue(json(200, """{"id":"c2"}"""))
        server.enqueue(tokenJson("aal2"))
        manager.submitMfaCode("123456")
        assertEquals("aal2", store.saved?.accessToken)
    }

    @Test
    fun `unverified authenticator does not require a code`() = runTest {
        val manager = manager(MemorySessionStore())
        server.enqueue(tokenJson("a1", factors = """[{"id":"f1","factor_type":"totp","status":"unverified"}]"""))
        manager.signIn("test@example.invalid", "secret")
        assertTrue(manager.state.value is AuthState.SignedIn)
    }

    @Test
    fun `sign-in failures are classified`() = runTest {
        val manager = manager(MemorySessionStore())
        val signIn = suspend { manager.signIn("test@example.invalid", "secret") }
        server.enqueue(json(400, """{"error_code":"invalid_credentials","msg":"Invalid login credentials"}"""))
        assertEquals(AuthFailure.INVALID_CREDENTIALS, failureOf(signIn))
        server.enqueue(json(400, """{"error_code":"email_not_confirmed"}"""))
        assertEquals(AuthFailure.EMAIL_NOT_CONFIRMED, failureOf(signIn))
        server.enqueue(json(429, "{}"))
        assertEquals(AuthFailure.RATE_LIMITED, failureOf(signIn))
        server.enqueue(json(200, "<html>"))
        assertEquals(AuthFailure.SERVER, failureOf(signIn))
    }

    @Test
    fun `parallel callers share one refresh`() = runTest {
        val store = MemorySessionStore(session("a1", expiresAt = now + 30))
        val manager = manager(store)
        manager.restore()
        server.enqueue(tokenJson("a2"))

        val tokens = List(8) { async { manager.accessToken() } }.awaitAll()

        assertEquals(List(8) { "a2" }, tokens)
        assertEquals(1, server.requestCount)
        assertEquals("refresh-a2", store.saved?.refreshToken)
    }

    @Test
    fun `offline or failing refresh keeps the session`() = runTest {
        val store = MemorySessionStore(session("a1", expiresAt = now))
        val manager = manager(store)
        manager.restore()

        server.enqueue(json(503, "{}"))
        assertEquals(AuthFailure.SERVER, failureOf { manager.accessToken() })
        server.close()
        assertEquals(AuthFailure.NETWORK, failureOf { manager.accessToken() })

        assertTrue(manager.state.value is AuthState.SignedIn)
        assertEquals("a1", store.saved?.accessToken)
    }

    @Test
    fun `rejected refresh token ends the session`() = runTest {
        val store = MemorySessionStore(session("a1", expiresAt = now))
        val manager = manager(store)
        manager.restore()
        server.enqueue(json(400, """{"error_code":"refresh_token_already_used"}"""))

        assertNull(manager.accessToken())
        assertEquals(AuthState.SignedOut(SignOutReason.SESSION_EXPIRED), manager.state.value)
        assertNull(store.saved)
    }

    @Test
    fun `sign-out is local to this device and works offline`() = runTest {
        val store = MemorySessionStore(session())
        val manager = manager(store)
        manager.restore()
        server.enqueue(json(503, "{}"))

        manager.signOut()

        assertEquals("/auth/v1/logout?scope=local", server.takeRequest().target)
        assertEquals(AuthState.SignedOut(SignOutReason.USER), manager.state.value)
        assertNull(store.saved)
    }

    @Test
    fun `session text never contains tokens`() {
        assertFalse(session("secret-token").toString().contains("secret-token"))
    }
}
