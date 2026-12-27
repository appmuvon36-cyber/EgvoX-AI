package ai.egvox.capture.ui.tasks

import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.task.TaskSummary
import ai.egvox.capture.data.Saved
import ai.egvox.capture.data.TaskRepository
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** The task list, shared by Home, Tasks and Record. Belongs to the signed-in account like [TaskRepository]. */
class TasksModel(private val tasks: TaskRepository, private val scope: CoroutineScope) {
    data class State(
        val saved: Saved<List<TaskSummary>>? = null,
        val refreshing: Boolean = true,
        val error: ApiException? = null,
    ) {
        /** The task that holds one of this person's recording slots, if any. */
        fun reserved(now: Instant): TaskSummary? =
            saved?.value?.firstOrNull { it.reservation?.holdsSlot(now) == true }
    }

    private val refresh = MutableStateFlow(State())

    val state: StateFlow<State> = combine(tasks.list, refresh) { saved, refresh -> refresh.copy(saved = saved) }
        .stateIn(scope, SharingStarted.Eagerly, State())

    init {
        load()
    }

    fun refresh() {
        if (!refresh.value.refreshing) load()
    }

    private fun load() {
        refresh.value = State(refreshing = true)
        scope.launch {
            val error = try {
                tasks.refreshList()
                null
            } catch (e: ApiException) {
                e
            }
            refresh.value = State(refreshing = false, error = error)
        }
    }
}
