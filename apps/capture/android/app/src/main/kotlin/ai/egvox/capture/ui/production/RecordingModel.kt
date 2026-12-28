package ai.egvox.capture.ui.production

import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.qa.ReasonCode
import ai.egvox.capture.core.qa.RecordingDetail
import ai.egvox.capture.data.Batch
import ai.egvox.capture.data.RecordingRepository
import ai.egvox.capture.data.TaskRepository
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One recording on the server: where it is in QA, and what the contributor may do about it. */
class RecordingModel(
    private val recordingId: String,
    private val recordings: RecordingRepository,
    private val tasks: TaskRepository,
    private val scope: CoroutineScope,
    private val onChanged: () -> Unit,
) {
    enum class Action { CHOOSE, SUBMIT, WITHDRAW, DISPUTE, RECORD_AGAIN }

    /** Why a command did not do what was asked, when it is not an error. */
    enum class Message { STATUS_CHANGED, SUBMIT_BLOCKED, OTHER_SLOT_FIRST }

    data class State(
        val detail: RecordingDetail? = null,
        val reasons: Map<String, ReasonCode>? = null,
        /** The screen is open and has asked the server. */
        val visited: Boolean = false,
        val refreshing: Boolean = false,
        val error: ApiException? = null,
        val action: Action? = null,
        val actionError: ApiException? = null,
        val message: Message? = null,
        /** Set while the contributor looks at what will be sent. */
        val batch: Batch? = null,
        /** The slot is free for another recording; the preparation screen takes over. */
        val readyToRecord: Boolean = false,
        /** Counts commands that the server has carried out, so that a form knows when to close. */
        val completed: Int = 0,
    ) {
        /** Commands are offered only on data that the server confirmed in this visit. */
        val confirmed: Boolean get() = visited && !refreshing && error == null && action == null
    }

    private class Attempt(val content: List<String>, val key: String)

    private val progress = MutableStateFlow(State())
    private var attempt: Attempt? = null

    val state: StateFlow<State> = combine(recordings.recording(recordingId), recordings.reasons, progress) { saved, reasons, progress ->
        // The answer itself, because the stored copy arrives a moment after it.
        progress.copy(detail = progress.detail ?: saved, reasons = reasons)
    }.stateIn(scope, SharingStarted.Eagerly, State(refreshing = true))

    fun refresh() {
        if (progress.value.refreshing || progress.value.action != null) {
            progress.update { it.copy(visited = true) }
            return
        }
        progress.update { it.copy(visited = true, refreshing = true, error = null) }
        scope.launch {
            val error = failureOf { load() }
            progress.update { it.copy(refreshing = false, error = error) }
        }
    }

    /** What was said about the last command is over, and the next visit starts with a new answer. */
    fun leave() = progress.update { it.copy(visited = false, message = null, actionError = null) }

    fun chooseBatch() = perform(Action.CHOOSE) { detail ->
        val batch = recordings.batch(detail)
        if (batch.milestones.isEmpty() || batch.recordings.none { it.mediaFileId == detail.mediaFileId }) return@perform false
        progress.update { it.copy(batch = batch) }
        true
    }

    fun closeBatch() = progress.update { it.copy(batch = null, actionError = null) }

    fun submit(milestoneId: String) = perform(Action.SUBMIT) { detail ->
        val files = progress.value.batch?.recordings?.map { it.mediaFileId } ?: return@perform false
        once(listOf(detail.workOrderId, milestoneId) + files) { recordings.submit(detail, milestoneId, files, it) }
        true
    }

    fun withdraw() = perform(Action.WITHDRAW) { detail ->
        recordings.withdraw(detail.qa.review ?: return@perform false)
        true
    }

    fun dispute(claim: String) = perform(Action.DISPUTE) { detail ->
        val review = detail.qa.review ?: return@perform false
        val category = detail.qa.disputeCategory ?: return@perform false
        once(listOf(review.id, review.itemId, category, claim)) { recordings.dispute(review, category, claim, it) }
        true
    }

    /** Asks for the slot first, so that nobody films a video that the server would not take. */
    fun recordAgain() = perform(Action.RECORD_AGAIN) { detail ->
        val reservation = tasks.refreshTask(detail.taskId).reservation
        when {
            reservation?.holdsSlot(Instant.now()) != true -> return@perform false
            reservation.id != detail.reservationId -> progress.update { it.copy(message = Message.OTHER_SLOT_FIRST) }
            else -> progress.update { it.copy(readyToRecord = true) }
        }
        true
    }

    fun preparationOpened() = progress.update { it.copy(readyToRecord = false) }

    /** An unanswered command is repeated with the same key, so the server carries it out once. */
    private suspend fun once(content: List<String>, command: suspend (key: String) -> Unit) {
        val current = attempt?.takeIf { it.content == content } ?: Attempt(content, UUID.randomUUID().toString()).also { attempt = it }
        try {
            command(current.key)
            attempt = null
        } catch (e: ApiException.Rejected) {
            if (e.status in 400..499) attempt = null
            throw e
        }
    }

    /** [command] returns false when what the server says now no longer allows it. */
    private fun perform(action: Action, command: suspend (RecordingDetail) -> Boolean) {
        val detail = state.value.detail ?: return
        if (progress.value.action != null) return
        progress.update { it.copy(action = action, actionError = null, message = null) }
        scope.launch {
            var allowed = true
            val error = failureOf { allowed = command(detail) }
            val conflict = !allowed || (error as? ApiException.Rejected)?.status == CONFLICT
            val writes = action != Action.CHOOSE && action != Action.RECORD_AGAIN
            if (conflict || error is ApiException.Rejected || error == null && writes) reload(action, conflict)
            progress.update {
                it.copy(
                    action = null,
                    actionError = error.takeUnless { conflict },
                    batch = it.batch.takeUnless { conflict || error == null && action == Action.SUBMIT },
                    completed = if (conflict || error == null && writes) it.completed + 1 else it.completed,
                )
            }
            if (writes) onChanged()
        }
    }

    private suspend fun reload(action: Action, conflict: Boolean) {
        var canSubmit = false
        val error = failureOf { canSubmit = load().qa.canSubmit }
        val message = when {
            !conflict || error != null -> null
            canSubmit && (action == Action.SUBMIT || action == Action.CHOOSE) -> Message.SUBMIT_BLOCKED
            else -> Message.STATUS_CHANGED
        }
        progress.update { it.copy(error = error, message = message) }
    }

    private suspend fun load(): RecordingDetail =
        recordings.refresh(recordingId).also { detail -> progress.update { it.copy(detail = detail) } }

    private suspend fun failureOf(block: suspend () -> Unit): ApiException? = try {
        block()
        null
    } catch (e: ApiException) {
        e
    }

    private companion object {
        const val CONFLICT = 409
    }
}
