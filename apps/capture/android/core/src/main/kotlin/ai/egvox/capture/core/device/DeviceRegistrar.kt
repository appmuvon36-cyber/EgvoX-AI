package ai.egvox.capture.core.device

import ai.egvox.capture.core.net.ApiException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

sealed interface DeviceState {
    data object Unregistered : DeviceState
    data object Registering : DeviceState
    data class Registered(val deviceId: String, val phone: PhoneMatch = PhoneMatch.NotSent) : DeviceState
    data class Failed(val error: ApiException) : DeviceState
}

/**
 * Binds this installation to the signed-in session. Registration is repeated for every session, because the server ties
 * a device to the login session and never trusts a device id sent by the client.
 */
class DeviceRegistrar(private val api: DeviceApi, private val describe: suspend () -> DeviceInput) {
    private val lock = Mutex()
    private val mutableState = MutableStateFlow<DeviceState>(DeviceState.Unregistered)
    val state: StateFlow<DeviceState> = mutableState.asStateFlow()

    suspend fun register() = lock.withLock {
        if (mutableState.value is DeviceState.Registered) return@withLock
        mutableState.value = DeviceState.Registering
        mutableState.value = try {
            api.register(describe()).registered()
        } catch (e: ApiException) {
            DeviceState.Failed(e)
        }
    }

    /** The id of this phone, registering it first when needed. */
    suspend fun registeredId(): String {
        register()
        return idOrThrow()
    }

    /** Registers again for the current session. The known id stays in use meanwhile, so other calls keep their header. */
    suspend fun renew(): String = lock.withLock {
        try {
            api.register(describe()).registered().also { mutableState.value = it }.deviceId
        } catch (e: ApiException) {
            mutableState.value = DeviceState.Failed(e)
            throw e
        }
    }

    private fun Device.registered() = DeviceState.Registered(id, phone)

    private fun idOrThrow(): String = when (val state = mutableState.value) {
        is DeviceState.Registered -> state.deviceId
        is DeviceState.Failed -> throw state.error
        DeviceState.Unregistered, DeviceState.Registering -> throw ApiException.SignedOut()
    }

    suspend fun reset() = lock.withLock { mutableState.value = DeviceState.Unregistered }
}
