package ai.egvox.capture.ui.account

import ai.egvox.capture.core.device.Device
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.net.ApiException
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

class DevicesViewModel(private val api: DeviceApi) : ViewModel() {
    data class State(val devices: List<Device>? = null, val busy: Boolean = false, val error: ApiException? = null)

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    init {
        load()
    }

    fun load() = run {}

    /** The list is read again after revoking, so it always shows what the server holds. */
    fun revoke(id: String) = run { api.revoke(id) }

    private fun run(command: suspend () -> Unit) {
        if (mutableState.value.busy) return
        mutableState.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            try {
                command()
                val devices = api.listActive()
                mutableState.value = State(devices)
            } catch (e: ApiException) {
                mutableState.update { it.copy(busy = false, error = e) }
            }
        }
    }
}
