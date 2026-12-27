package ai.egvox.capture.core.device

import ai.egvox.capture.core.net.ApiException

/**
 * Runs commands that the server accepts only from a phone registered for this login session. The server answers a plain
 * 403 when the registration belongs to an older session, so it is repeated once before the refusal is believed.
 */
class DeviceSession(private val registrar: DeviceRegistrar) {
    suspend fun <T> command(block: suspend (deviceId: String) -> T): T {
        val deviceId = registrar.registeredId()
        return try {
            block(deviceId)
        } catch (e: ApiException.Rejected) {
            if (e.status != 403 || e.code != GENERIC_ERROR) throw e
            block(registrar.renew())
        }
    }

    private companion object {
        const val GENERIC_ERROR = "HTTP_ERROR"
    }
}
