package ai.egvox.capture.core.auth

import kotlinx.serialization.Serializable

@Serializable
data class Session(
    val accessToken: String,
    val refreshToken: String,
    val expiresAtEpochSeconds: Long,
    val userId: String,
    val email: String,
) {
    /** Tokens must never reach logs, crash reports or exception messages. */
    override fun toString(): String = "Session(redacted)"
}

/** Persists one session. Implementations must encrypt at rest with a hardware-backed key where available. */
interface SessionStore {
    suspend fun load(): Session?
    suspend fun save(session: Session)
    suspend fun clear()
}

sealed interface AuthState {
    data object Loading : AuthState
    data class SignedOut(val reason: SignOutReason) : AuthState

    /** Password accepted; the account has a verified authenticator, so no session is stored until it is checked. */
    data object MfaRequired : AuthState
    data class SignedIn(val userId: String, val email: String) : AuthState
}

enum class SignOutReason { NONE, USER, SESSION_EXPIRED, DEVICE_REVOKED }

enum class AuthFailure {
    INVALID_CREDENTIALS,
    EMAIL_NOT_CONFIRMED,
    INVALID_MFA_CODE,
    RATE_LIMITED,
    NETWORK,
    SERVER,
}

/** The message is the failure name only, so provider responses cannot leak through it. */
class AuthException(val failure: AuthFailure) : Exception(failure.name)
