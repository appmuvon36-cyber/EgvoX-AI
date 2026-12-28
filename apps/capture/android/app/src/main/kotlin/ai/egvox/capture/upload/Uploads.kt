package ai.egvox.capture.upload

import ai.egvox.capture.Platform
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.UploadProblem
import ai.egvox.capture.core.task.PhoneReadings.Network
import ai.egvox.capture.core.task.Reservation
import ai.egvox.capture.core.upload.RecordingApi
import ai.egvox.capture.core.upload.RecordingUploader
import ai.egvox.capture.core.upload.ServerRecording
import ai.egvox.capture.core.upload.TusClient
import ai.egvox.capture.core.upload.mismatch
import ai.egvox.capture.core.upload.retry
import ai.egvox.capture.core.upload.send
import ai.egvox.capture.data.RecordingRepository
import ai.egvox.capture.record.Recorder
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The upload queue of one account (FR-C-32 to FR-C-35). It works for as long as the process lives, one recording after
 * another, and pauses while the camera records. [UploadWorker] brings the process back when a network returns.
 */
class Uploads(
    private val recorder: Recorder,
    private val api: RecordingApi,
    storage: TusClient,
    private val platform: Platform,
    private val scope: CoroutineScope,
    io: CoroutineDispatcher,
    /** The reservation that now holds a slot of a task for this account, if there is one. */
    private val currentReservation: suspend (taskId: String) -> String?,
    /** The reservation of a task as it was last seen, also without a network. */
    private val savedReservation: (taskId: String) -> Flow<Reservation?>,
    private val recordings: RecordingRepository,
) {
    data class State(
        /** Bytes of the recording being sent that have left the phone. */
        val sent: Map<String, Long> = emptyMap(),
        val network: Network = Network.NONE,
        val overMobile: Boolean = false,
        /** Recordings were already on their way when this account was opened. */
        val foundPending: Boolean = false,
        /** As it was last seen, also without a network. Null until the server has answered once. */
        val history: List<ServerRecording>? = null,
        val refreshing: Boolean = false,
        val error: ApiException? = null,
        /** Recordings that the server is asked to give up, null, or why it did not. */
        val givingUp: Map<String, ApiException?> = emptyMap(),
    ) {
        fun isGivingUp(id: String) = id in givingUp && givingUp[id] == null
    }

    private val uploader = RecordingUploader(api, storage, recorder::reader)
    private val mutableState = MutableStateFlow(State(network = platform.readPhone().network, overMobile = platform.uploadOverMobile))
    val state: StateFlow<State> = mutableState.asStateFlow()

    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var failures = 0
    private val loop: Job = scope.launch(io) {
        val found = recorder.state.first { it.loaded }.recordings.any { it.state.sent }
        mutableState.update { it.copy(foundPending = found) }
        schedule()
        while (true) pass()
    }

    init {
        scope.launch { recordings.list.collect { list -> mutableState.update { it.copy(history = list) } } }
    }

    // Commands from the screens

    fun send(id: String) = change(id) { it.send(it.terms.reservationId) }

    fun pause(id: String) = change(id) { log ->
        if (RecordingState.UPLOAD_PAUSED in log.state.next) log.to(RecordingState.UPLOAD_PAUSED) else log
    }

    fun resume(id: String) = change(id) { log ->
        if (log.state == RecordingState.UPLOAD_PAUSED) log.to(RecordingState.UPLOAD_QUEUED) else log
    }

    fun retry(id: String) = change(id) { log ->
        if (log.state == RecordingState.UPLOAD_FAILED || log.state == RecordingState.CHECKSUM_MISMATCH) log.retry(null) else log
    }

    /** Until when the server registers this recording, if it has said so. */
    fun acceptUntil(log: RecordingLog): Flow<Instant?> = savedReservation(log.terms.taskId).map { reservation ->
        reservation?.takeIf { it.id == (log.upload?.reservationId ?: log.terms.reservationId) }?.recordingAcceptUntil
    }

    /** The server gives the recording up first; only then the video leaves this phone. */
    fun giveUp(id: String) {
        val log = recorder.state.value.recordings.firstOrNull { it.id == id }
        if (log?.canGiveUp != true || mutableState.value.isGivingUp(id)) return
        mutableState.update { it.copy(givingUp = it.givingUp + (id to null)) }
        scope.launch {
            val error = try {
                if (giveUpOnServer(id)) recorder.amend(id) { null }
                null
            } catch (e: ApiException) {
                e
            }
            mutableState.update { it.copy(givingUp = if (error == null) it.givingUp - id else it.givingUp + (id to error)) }
            if ((error as? ApiException.Rejected)?.code == NOT_DISCARDABLE) reload(id)
            schedule()
            refresh()
            wake.trySend(Unit)
        }
    }

    private suspend fun giveUpOnServer(id: String): Boolean {
        // Read through the queue of the recorder: the transfer has either begun by now or sees the mark and does not begin.
        val log = recorder.amend(id) { it }?.takeIf { it.canGiveUp } ?: return false
        // The answer to the registration may have been lost.
        val known = log.upload?.recordingId ?: api.list().firstOrNull { it.clientRecordingId == id }?.id ?: return true
        api.discard(known, damaged = log.upload?.problem?.code == UploadProblem.FILE_DAMAGED)
        return true
    }

    /** The server has the whole file after all, so what it says about it decides. */
    private suspend fun reload(id: String) {
        val log = recorder.state.value.recordings.firstOrNull { it.id == id } ?: return
        val outcome = try {
            uploader.check(log)
        } catch (_: ApiException) {
            return
        }
        recorder.amend(id) {
            when {
                outcome == RecordingUploader.Outcome.Confirmed -> null
                it.state == RecordingState.UPLOAD_FAILED && outcome is RecordingUploader.Outcome.Refused ->
                    it.copy(upload = it.upload?.copy(problem = outcome.problem))
                it.upload?.problem?.code == UploadProblem.FILE_DAMAGED || !it.canGiveUp -> it
                it.state == RecordingState.UPLOAD_QUEUED -> it
                else -> it.to(RecordingState.UPLOAD_QUEUED)
            }
        }
    }

    /** Agrees to the cost for this one recording only. */
    fun allowMobile(id: String) = change(id) { log -> log.copy(upload = log.upload?.copy(mobileAllowed = true)) }

    fun setOverMobile(allowed: Boolean) {
        platform.uploadOverMobile = allowed
        mutableState.update { it.copy(overMobile = allowed) }
        schedule()
        wake.trySend(Unit)
    }

    /** What the server knows, for the history. */
    fun refresh() {
        if (mutableState.value.refreshing) return
        mutableState.update { it.copy(refreshing = true) }
        scope.launch {
            try {
                recordings.refreshList()
                mutableState.update { it.copy(error = null) }
            } catch (e: ApiException) {
                mutableState.update { it.copy(error = e) }
            } finally {
                mutableState.update { it.copy(refreshing = false) }
            }
        }
    }

    suspend fun deleteAll() {
        loop.cancelAndJoin()
        recorder.deleteAll()
    }

    /** Suspends until nothing is left that this phone could do on its own. */
    suspend fun awaitIdle() {
        combine(recorder.state, state) { recordings, uploads -> recordings.loaded && recordings.recordings.none { it.waits(uploads) } }
            .first { it }
    }

    private fun RecordingLog.waits(uploads: State) = when (state) {
        RecordingState.UPLOAD_QUEUED, RecordingState.UPLOADING -> uploads.allows(this)
        RecordingState.UPLOADED -> uploads.network != Network.NONE
        else -> false
    }

    private fun change(id: String, change: (RecordingLog) -> RecordingLog) {
        scope.launch {
            recorder.amend(id, change)
            failures = 0
            schedule()
            wake.trySend(Unit)
        }
    }

    private fun schedule() {
        val waiting = recorder.state.value.recordings.filter { it.state in UNFINISHED }
        if (waiting.isEmpty()) return platform.cancelUploads()
        platform.scheduleUploads(
            overMobile = mutableState.value.overMobile || waiting.any { it.upload?.mobileAllowed == true || it.state == RecordingState.UPLOADED },
        )
    }

    // The queue

    private suspend fun pass() {
        readNetwork()
        val next = recorder.state.value.takeIf { it.running == null && !it.starting }?.recordings.orEmpty()
            .filter { it.waits(mutableState.value) && !mutableState.value.isGivingUp(it.id) }.sortedBy { it.startedAt }
        var tryAgain = false
        for (log in next) tryAgain = !deliver(log) || tryAgain
        if (tryAgain) failures++ else failures = 0
        // Without anything to retry, only the network, the camera or the person can change something.
        val pause = if (tryAgain) minOf(FIRST_RETRY_MS shl minOf(failures - 1, 10), LAST_RETRY_MS) else LOOK_MS
        withTimeoutOrNull(pause) { wake.receive() }
    }

    private fun readNetwork() {
        val network = platform.readPhone().network
        mutableState.update { if (it.network == network) it else it.copy(network = network) }
    }

    /** Returns false when it should be tried again after a while. */
    private suspend fun deliver(log: RecordingLog): Boolean = try {
        if (log.state == RecordingState.UPLOADED) settle(log.id, uploader.check(log)) else transfer(log.id)
    } catch (_: ApiException) {
        // Offline, a busy server, or a session that has just ended and closes this queue.
        requeue(log.id)
        false
    }

    private suspend fun transfer(id: String): Boolean {
        val log = recorder.amend(id) { if (it.state == RecordingState.UPLOAD_QUEUED && !mutableState.value.isGivingUp(id)) it.to(RecordingState.UPLOADING) else it }
        if (log?.state != RecordingState.UPLOADING) return true
        val outcome = whileAllowed(id) {
            uploader.run(
                log,
                { change -> recorder.amend(id) { it.copy(upload = change(checkNotNull(it.upload))) }?.upload ?: throw CancellationException() },
                { sent -> mutableState.update { it.copy(sent = it.sent + (id to sent)) } },
            )
        }
        mutableState.update { it.copy(sent = it.sent - id) }
        if (outcome != null) return settle(id, outcome)
        requeue(id)
        return true
    }

    /** Stops the work, and returns null, as soon as the person, the network or the camera says so. */
    private suspend fun <T : Any> whileAllowed(id: String, work: suspend () -> T): T? = coroutineScope {
        val working = async { work() }
        val watching = async {
            while (true) {
                delay(WATCH_MS)
                readNetwork()
                val recordings = recorder.state.value
                val log = recordings.recordings.firstOrNull { it.id == id }
                val goesOn = log?.state == RecordingState.UPLOADING && mutableState.value.allows(log) &&
                    recordings.running == null && !recordings.starting
                if (!goesOn) break
            }
        }
        val result = select<T?> {
            working.onAwait { it }
            watching.onAwait { null }
        }
        working.cancel()
        watching.cancel()
        result
    }

    private suspend fun requeue(id: String) {
        recorder.amend(id) { if (it.state == RecordingState.UPLOADING) it.to(RecordingState.UPLOAD_QUEUED) else it }
    }

    private suspend fun settle(id: String, outcome: RecordingUploader.Outcome): Boolean {
        when (outcome) {
            RecordingUploader.Outcome.Confirmed -> {
                recorder.amend(id) { null }
                refresh()
            }
            RecordingUploader.Outcome.Waiting -> {
                recorder.amend(id) { if (it.state == RecordingState.UPLOADING) it.to(RecordingState.UPLOADED) else it }
                return false
            }
            is RecordingUploader.Outcome.Mismatch -> recorder.amend(id) {
                if (RecordingState.CHECKSUM_MISMATCH in it.state.next) it.mismatch(outcome.files) else it
            }
            is RecordingUploader.Outcome.Refused -> refuse(id, outcome.problem)
        }
        return true
    }

    /** A reservation that ended while the phone was offline may have been replaced; then that one is used once. */
    private suspend fun refuse(id: String, problem: UploadProblem) {
        val log = recorder.amend(id) { log ->
            if (log.state != RecordingState.UPLOADING && log.state != RecordingState.UPLOADED) return@amend log
            log.to(RecordingState.UPLOAD_FAILED).let { it.copy(upload = it.upload?.copy(problem = problem)) }
        }
        val upload = log?.upload
        if (problem.code != "reservation_expired" || upload == null) return
        val current = currentReservation(log.terms.taskId)
        if (current == null || current == upload.reservationId) return
        recorder.amend(id) { if (it.state == RecordingState.UPLOAD_FAILED) it.retry(current) else it }
        wake.trySend(Unit)
    }

    companion object {
        private val UNFINISHED = setOf(RecordingState.UPLOAD_QUEUED, RecordingState.UPLOADING, RecordingState.UPLOADED)
        private const val NOT_DISCARDABLE = "recording_not_discardable"
        private const val WATCH_MS = 1_000L
        private const val LOOK_MS = 5_000L
        private const val FIRST_RETRY_MS = 5_000L
        private const val LAST_RETRY_MS = 300_000L
    }
}

/** Whether this recording may use the present network. */
fun Uploads.State.allows(log: RecordingLog): Boolean = when (network) {
    Network.NONE -> false
    Network.WIFI -> true
    Network.CELLULAR, Network.OTHER -> overMobile || log.upload?.mobileAllowed == true
}
