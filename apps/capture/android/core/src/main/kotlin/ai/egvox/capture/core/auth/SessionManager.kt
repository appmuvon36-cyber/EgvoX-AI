package ai.egvox.capture.core.auth

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Owns the session lifecycle. All token changes run under one lock: Supabase rotates refresh tokens, and two parallel
 * refreshes with the same token would invalidate the session.
 */
class SessionManager(
    private val auth: GoTrueClient,
    private val store: SessionStore,
    private val nowEpochSeconds: () -> Long = { System.currentTimeMillis() / 1000 },
) {
    private class PendingMfa(val session: Session, val factorId: String)

    private val lock = Mutex()
    private var session: Session? = null
    private var pendingMfa: PendingMfa? = null

    private val mutableState = MutableStateFlow<AuthState>(AuthState.Loading)
    val state: StateFlow<AuthState> = mutableState.asStateFlow()

    suspend fun restore() = lock.withLock {
        session = store.load()
        mutableState.value = session?.signedIn() ?: AuthState.SignedOut(SignOutReason.NONE)
    }

    suspend fun signIn(email: String, password: String) = lock.withLock {
        val result = auth.signIn(email.trim(), password)
        if (result.totpFactorId == null) {
            accept(result.session)
        } else {
            pendingMfa = PendingMfa(result.session, result.totpFactorId)
            mutableState.value = AuthState.MfaRequired
        }
    }

    suspend fun submitMfaCode(code: String) = lock.withLock {
        val pending = pendingMfa ?: throw AuthException(AuthFailure.INVALID_CREDENTIALS)
        accept(auth.verifyTotp(pending.session, pending.factorId, code.trim()))
    }

    suspend fun cancelMfa() = lock.withLock {
        val pending = pendingMfa ?: return@withLock
        revokeQuietly(pending.session)
        end(SignOutReason.NONE)
    }

    suspend fun signOut() = lock.withLock {
        session?.let { revokeQuietly(it) }
        end(SignOutReason.USER)
    }

    /** The server rejected this device. The local session is dropped so that nothing more is sent. */
    suspend fun deviceRevoked() = lock.withLock {
        session?.let { revokeQuietly(it) }
        end(SignOutReason.DEVICE_REVOKED)
    }

    /**
     * Returns a usable access token, or null when signed out. Being offline throws [AuthFailure.NETWORK] and keeps the
     * session: only an explicit rejection of the refresh token signs the user out.
     */
    suspend fun accessToken(): String? = lock.withLock {
        val current = session ?: return@withLock null
        if (current.expiresAtEpochSeconds - EXPIRY_MARGIN_SECONDS > nowEpochSeconds()) return@withLock current.accessToken
        refreshLocked(current)
    }

    /** Called after a 401. Refreshes only if [rejectedToken] is still the current one. */
    suspend fun accessTokenAfterRejection(rejectedToken: String): String? = lock.withLock {
        val current = session ?: return@withLock null
        if (current.accessToken != rejectedToken) return@withLock current.accessToken
        refreshLocked(current)
    }

    /** Ends the session when even a freshly refreshed token is rejected. */
    suspend fun sessionRejected(rejectedToken: String) = lock.withLock {
        if (session?.accessToken == rejectedToken) end(SignOutReason.SESSION_EXPIRED)
    }

    private suspend fun refreshLocked(current: Session): String? = try {
        val next = auth.refresh(current.refreshToken)
        accept(next)
        next.accessToken
    } catch (e: AuthException) {
        if (e.failure != AuthFailure.INVALID_CREDENTIALS) throw e
        end(SignOutReason.SESSION_EXPIRED)
        null
    }

    private suspend fun accept(next: Session) {
        store.save(next)
        session = next
        pendingMfa = null
        mutableState.value = next.signedIn()
    }

    private suspend fun end(reason: SignOutReason) {
        session = null
        pendingMfa = null
        store.clear()
        mutableState.value = AuthState.SignedOut(reason)
    }

    /** Local sign-out must succeed even when the server cannot be reached. */
    private suspend fun revokeQuietly(target: Session) {
        try {
            auth.signOut(target.accessToken)
        } catch (_: AuthException) {
            // The access token stays valid until it expires; the local copy is erased regardless.
        }
    }

    private fun Session.signedIn() = AuthState.SignedIn(userId, email)

    private companion object {
        const val EXPIRY_MARGIN_SECONDS = 60L
    }
}
