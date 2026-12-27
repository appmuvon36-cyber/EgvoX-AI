package ai.egvox.capture.ui.shell

import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.data.AccountRepository
import ai.egvox.capture.data.AccountSnapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** Belongs to the signed-in account rather than to a screen, so it can never outlive that account's database. */
class HomeModel(private val accounts: AccountRepository, private val scope: CoroutineScope) {
    data class State(val snapshot: AccountSnapshot? = null, val refreshing: Boolean = true, val error: ApiException? = null)

    private data class Refresh(val running: Boolean, val error: ApiException?)

    private val refresh = MutableStateFlow(Refresh(running = false, error = null))

    val state: StateFlow<State> = combine(accounts.snapshot, refresh) { snapshot, refresh ->
        State(snapshot, refresh.running, refresh.error)
    }.stateIn(scope, SharingStarted.Eagerly, State())

    init {
        refresh()
    }

    fun refresh() {
        if (refresh.value.running) return
        refresh.value = Refresh(running = true, error = null)
        scope.launch {
            val error = try {
                accounts.refresh()
                null
            } catch (e: ApiException) {
                e
            }
            refresh.value = Refresh(running = false, error = error)
        }
    }
}
