package ai.egvox.capture.ui.earnings

import ai.egvox.capture.core.earnings.Balance
import ai.egvox.capture.core.earnings.Earning
import ai.egvox.capture.core.earnings.Earnings
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.data.EarningsRepository
import ai.egvox.capture.data.Saved
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Balances and history, shared by Home and the earnings tab. Belongs to the signed-in account. */
class EarningsModel(private val earnings: EarningsRepository, private val scope: CoroutineScope) {
    data class State(
        val saved: Saved<Earnings>? = null,
        /** Entries that the person asked for beyond the first page. */
        val older: List<Earning> = emptyList(),
        val olderCursor: String? = null,
        val refreshing: Boolean = false,
        val loadingMore: Boolean = false,
        val error: ApiException? = null,
        val moreError: ApiException? = null,
        /** The server has answered since the app was opened. */
        val confirmed: Boolean = false,
    ) {
        val balances: List<Balance> get() = saved?.value?.balances.orEmpty()
        val history: List<Earning> get() = (saved?.value?.page?.items.orEmpty() + older).distinctBy { it.id }
        val nextCursor: String? get() = if (older.isEmpty()) saved?.value?.page?.nextCursor else olderCursor

        /** Money may only be moved while the server answers. */
        val canWithdraw: Boolean get() = confirmed && error == null
    }

    private val progress = MutableStateFlow(State())

    val state: StateFlow<State> = combine(earnings.saved, progress) { saved, progress -> progress.copy(saved = progress.saved ?: saved) }
        .stateIn(scope, SharingStarted.Eagerly, State(refreshing = true))

    fun refresh() {
        if (progress.value.refreshing) return
        progress.update { it.copy(refreshing = true) }
        scope.launch {
            try {
                val fresh = earnings.refresh()
                progress.update {
                    // Older entries still follow the first page only when that page has not moved on.
                    val same = it.saved?.value?.page?.items?.map(Earning::id) == fresh.value.page.items.map(Earning::id)
                    State(fresh, it.older.takeIf { same }.orEmpty(), it.olderCursor.takeIf { same }, loadingMore = it.loadingMore, confirmed = true)
                }
            } catch (e: ApiException) {
                progress.update { it.copy(refreshing = false, error = e) }
            }
        }
    }

    fun more() {
        val from = state.value
        val cursor = from.nextCursor ?: return
        if (from.loadingMore) return
        progress.update { it.copy(loadingMore = true, moreError = null) }
        scope.launch {
            try {
                val page = earnings.more(cursor)
                progress.update {
                    val current = it.copy(saved = it.saved ?: from.saved)
                    // A refresh in the meantime may have started the list again.
                    if (current.nextCursor != cursor) it.copy(loadingMore = false)
                    else it.copy(older = it.older + page.items, olderCursor = page.nextCursor, loadingMore = false)
                }
            } catch (e: ApiException) {
                progress.update { it.copy(loadingMore = false, moreError = e) }
            }
        }
    }
}
