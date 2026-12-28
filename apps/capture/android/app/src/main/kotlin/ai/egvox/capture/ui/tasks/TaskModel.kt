package ai.egvox.capture.ui.tasks

import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.task.BundleRefusedException
import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.LegalDocument
import ai.egvox.capture.core.task.PhoneCheck
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.core.task.TaskBundle
import ai.egvox.capture.data.Saved
import ai.egvox.capture.data.TaskRepository
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One task from its detail screen to the preparation checklist. Belongs to the signed-in account. */
class TaskModel(
    val taskId: String,
    private val tasks: TaskRepository,
    private val hardware: CaptureHardware,
    private val device: StateFlow<DeviceState>,
    private val scope: CoroutineScope,
    private val onReservationChanged: () -> Unit,
    private val onInstructions: (TaskBundle, Task) -> Unit,
) {
    enum class Action { RESERVE, RELEASE, CONSENT }

    /** The two legal texts a contributor agrees to, exactly as published. */
    sealed interface Legal {
        data object Loading : Legal
        data class Ready(val consent: LegalDocument, val scenes: LegalDocument) : Legal

        /** Not published. Recording stays closed and nothing takes the place of the text. */
        data object Missing : Legal
        data class Failed(val error: ApiException) : Legal
    }

    sealed interface Instructions {
        data object Loading : Instructions
        data class Ready(val bundle: TaskBundle, val check: PhoneCheck) : Instructions

        /** The signature or content did not verify. There is no way past this except downloading again. */
        data object Refused : Instructions
        data class Failed(val error: ApiException) : Instructions
    }

    data class State(
        val saved: Saved<Task>? = null,
        val deviceId: String? = null,
        val refreshing: Boolean = false,
        val error: ApiException? = null,
        val action: Action? = null,
        val actionError: ApiException? = null,
        val rulesChanged: Boolean = false,
        val legal: Legal = Legal.Loading,
        val instructions: Instructions = Instructions.Loading,
        val phoneCheckSeen: Boolean = false,
    ) {
        /** Commands are offered only on data the server confirmed in this visit. */
        val confirmed: Boolean get() = !refreshing && error == null
    }

    private val progress = MutableStateFlow(State())
    private var reserveKey: String? = null

    val state: StateFlow<State> = combine(tasks.task(taskId), progress, device) { saved, progress, device ->
        progress.copy(saved = saved, deviceId = (device as? DeviceState.Registered)?.deviceId)
    }.stateIn(scope, SharingStarted.Eagerly, State(refreshing = true))

    fun refresh() {
        if (progress.value.refreshing) return
        progress.update { it.copy(refreshing = true, error = null) }
        scope.launch {
            val error = failureOf { tasks.refreshTask(taskId) }
            progress.update { it.copy(refreshing = false, error = error) }
        }
    }

    fun reserve() = perform(Action.RESERVE) {
        // An unanswered attempt is repeated with the same key; the server then returns the slot it already holds.
        val key = reserveKey ?: UUID.randomUUID().toString().also { reserveKey = it }
        try {
            tasks.reserve(taskId, key)
            reserveKey = null
        } catch (e: ApiException.Rejected) {
            if (e.status in 400..499) reserveKey = null
            throw e
        }
    }

    fun release() {
        val reservation = state.value.saved?.value?.reservation ?: return
        perform(Action.RELEASE) { tasks.release(taskId, reservation) }
    }

    fun consent(task: Task, documents: Legal.Ready) = perform(Action.CONSENT) {
        tasks.consent(task, documents.consent.id, documents.scenes.id)
        progress.update { it.copy(rulesChanged = false) }
    }

    private fun perform(action: Action, command: suspend () -> Unit) {
        if (progress.value.action != null) return
        progress.update { it.copy(action = action, actionError = null) }
        scope.launch {
            val error = failureOf(command)
            val outdated = error is ApiException.Rejected && error.code == "consent_outdated"
            if (error is ApiException.Rejected) {
                // The refusal means that this phone's copy is out of date.
                val reload = failureOf { tasks.refreshTask(taskId) }
                progress.update { it.copy(error = reload) }
            }
            progress.update {
                it.copy(
                    action = null,
                    actionError = error.takeUnless { outdated },
                    rulesChanged = outdated || it.rulesChanged,
                )
            }
            if (action != Action.CONSENT) onReservationChanged()
        }
    }

    fun loadLegal(task: Task) {
        val consent = task.consent.consentDocument
        val scenes = task.consent.prohibitedScenesDocument
        if (consent == null || scenes == null) {
            progress.update { it.copy(legal = Legal.Missing) }
            return
        }
        progress.update { it.copy(legal = Legal.Loading) }
        scope.launch {
            val legal = try {
                val (first, second) = listOf(consent, scenes).map { tasks.legalDocument(it) }
                when {
                    first == null || second == null -> Legal.Missing
                    first.id == consent.id && second.id == scenes.id -> Legal.Ready(first, second)
                    else -> {
                        // A newer version was published. The screen loads it once the task names it.
                        val current = tasks.refreshTask(taskId)
                        progress.update { it.copy(rulesChanged = true) }
                        if (current.consent == task.consent) Legal.Missing else Legal.Loading
                    }
                }
            } catch (e: ApiException) {
                Legal.Failed(e)
            }
            progress.update { it.copy(legal = legal) }
        }
    }

    fun loadInstructions() {
        val task = state.value.saved?.value ?: return
        val reservation = task.reservation ?: return
        val deviceId = state.value.deviceId ?: return
        progress.update { it.copy(instructions = Instructions.Loading, phoneCheckSeen = false) }
        scope.launch {
            val instructions = try {
                val bundle = tasks.bundle(reservation, deviceId)
                onInstructions(bundle, task)
                Instructions.Ready(bundle, PhoneCheck.run(bundle.profile, hardware))
            } catch (_: BundleRefusedException) {
                Instructions.Refused
            } catch (e: ApiException) {
                Instructions.Failed(e)
            }
            progress.update { it.copy(instructions = instructions) }
        }
    }

    fun phoneCheckSeen() = progress.update { it.copy(phoneCheckSeen = true) }

    private suspend fun failureOf(block: suspend () -> Unit): ApiException? = try {
        block()
        null
    } catch (e: ApiException) {
        e
    }
}
