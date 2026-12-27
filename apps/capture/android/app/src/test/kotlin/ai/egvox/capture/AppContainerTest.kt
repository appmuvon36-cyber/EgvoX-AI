package ai.egvox.capture

import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.auth.Session
import ai.egvox.capture.core.device.DeviceState
import android.app.Application
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
class AppContainerTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val platform = FakePlatform()
    private val container = testContainer(backend, platform, scope)

    @After fun stop() = scope.cancel()

    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(20_000) { block() } }

    private suspend fun until(condition: () -> Boolean) {
        while (!condition()) delay(10)
    }

    private suspend fun signedInAs(userId: String): AccountScope {
        container.sessions.signIn("$userId@example.com", "password")
        val account = container.account.first { it?.userId == userId }!!
        account.home.state.first { it.snapshot != null }
        container.devices.state.first { it is DeviceState.Registered }
        return account
    }

    @Test
    fun `signing out erases cached data and a second account never sees the first one`() = test {
        container.start()
        container.sessions.state.first { it is AuthState.SignedOut }
        val first = signedInAs("user-a")
        container.sessions.signOut()
        container.account.first { it == null }
        until { platform.deletions.lastOrNull() == null && !platform.databases[0].isOpen }

        backend.signInAs("user-b")
        val second = signedInAs("user-b")
        assertNotSame(first.home, second.home)
        assertEquals("Name of user-b", second.home.state.value.snapshot?.displayName)
        assertEquals("user-b", platform.deletions.last())
    }

    @Test
    fun `an expired session also erases cached data`() = test {
        platform.savedSession = Session("old", "old", 0, "user-a", "user-a@example.com")
        backend.replies["POST /auth/v1/token"] = 400 to """{"error_code":"refresh_token_not_found"}"""
        container.start()
        container.sessions.state.first { it is AuthState.SignedOut }
        until { platform.deletions.isNotEmpty() && platform.deletions.last() == null }
        assertNull(platform.savedSession)
        assertNull(container.account.value)
        assertFalse(platform.databases.any { it.isOpen })
        assertEquals(0, platform.renewals)
    }

    @Test
    fun `a revoked phone is signed out and gets a new installation id`() = test {
        backend.replies["POST /api/v1/capture/devices"] = 409 to """{"error":{"code":"device_revoked","message":"Revoked"}}"""
        container.start()
        container.sessions.signIn("user-a@example.com", "password")
        until { platform.renewals == 1 }
        assertNull(container.account.value)
        assertNull(platform.deletions.last())
    }
}
