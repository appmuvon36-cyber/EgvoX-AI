package ai.egvox.capture.ui.account

import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.PhoneModel
import ai.egvox.capture.core.net.ApiException
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** The list always comes from the server, so the app never recommends a phone that was taken off it. */
class PhonesViewModel(private val api: DeviceApi) : ViewModel() {
    data class State(val phones: List<PhoneModel>? = null, val error: ApiException? = null)

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()

    init {
        load()
    }

    fun load() {
        mutableState.value = State()
        viewModelScope.launch {
            mutableState.value = try {
                State(api.recommendedPhones())
            } catch (e: ApiException) {
                State(error = e)
            }
        }
    }
}
