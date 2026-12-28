package ai.egvox.capture.detect

import ai.egvox.capture.Platform
import ai.egvox.capture.core.model.DetectionModel
import ai.egvox.capture.core.model.GuidanceTerms
import ai.egvox.capture.core.model.Models
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.task.CaptureProfile
import ai.egvox.capture.core.task.PhoneReadings.Network
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.core.task.TaskBundle
import ai.egvox.capture.record.Recorder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * Gets the on-device models of a task ready before its recording, and drops revoked ones (FR-C-41, FR-C-45). A recording
 * never waits for it: without a usable model it is made without guidance.
 */
class Detection(
    private val models: Models,
    private val recorder: Recorder,
    private val platform: Platform,
    private val scope: CoroutineScope,
) {
    /** What the recording of one reservation may use. */
    data class Ready(val reservationId: String, val terms: GuidanceTerms)

    private val mutableReady = MutableStateFlow<Ready?>(null)
    val ready: StateFlow<Ready?> = mutableReady.asStateFlow()
    private var preparing: Job? = null

    init {
        // Nothing is downloaded while the camera runs.
        scope.launch {
            recorder.state.collect { if (it.starting || it.running != null) preparing?.cancel() }
        }
    }

    /** Asks for the list of revoked models: at the start, on return to the app and before a recording is prepared. */
    fun sync() {
        scope.launch { syncNow() }
    }

    private suspend fun syncNow() {
        val recordings = recorder.state.first { it.loaded }.recordings
        val inUse = recordings.filter { it.state == RecordingState.RECORDING || it.state == RecordingState.PAUSED_INTERRUPTED }
            .mapNotNull { it.terms.guidance }.flatMap { listOfNotNull(it.objectModel?.versionId, it.handModel?.versionId) }
        models.sync(inUse.toSet())
    }

    fun prepare(bundle: TaskBundle, task: Task) {
        preparing?.cancel()
        mutableReady.value = null
        preparing = scope.launch {
            syncNow()
            val rules = bundle.profile.detection.rules() ?: return@launch
            val manifest = bundle.models ?: return@launch
            val roles = listOfNotNull(
                DetectionModel.Role.OBJECTS.takeIf { rules.objects.isNotEmpty() },
                DetectionModel.Role.HANDS.takeIf { rules.hands != null },
            )
            val usable = roles.mapNotNull { role ->
                models.prepare(manifest, role) { allowed(bundle.profile.upload.network) }?.let { role to it }
            }.toMap()
            val terms = GuidanceTerms.of(rules, usable, task.requiredObjects.associate { it.key to it.label })
            mutableReady.value = terms?.let { Ready(bundle.reservationId, it) }
        }
    }

    private fun allowed(rule: CaptureProfile.Network): Boolean = when (platform.readPhone().network) {
        Network.NONE -> false
        Network.WIFI -> true
        Network.CELLULAR, Network.OTHER -> rule == CaptureProfile.Network.ANY_WITH_CONSENT && platform.uploadOverMobile
    }
}
