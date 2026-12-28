package ai.egvox.capture.record

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.Guidance
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.model.QualityWarnings
import ai.egvox.capture.core.prompt.Need
import ai.egvox.capture.core.prompt.PromptResolver
import ai.egvox.capture.core.prompt.PromptTerms
import ai.egvox.capture.core.prompt.PromptTrigger
import ai.egvox.capture.core.record.AudioRoute
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Clock
import ai.egvox.capture.core.record.EventContent
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.RecordingStore
import ai.egvox.capture.core.record.VideoSize
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.record.UploadKind
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.ThermalState
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * All recordings of one account on this phone, and the camera while one is being made (FR-C-20 to FR-C-27). It lives
 * with the account, not with a screen, so a turned or recreated screen changes nothing.
 *
 * Commands and camera reports run one after another. Each change of a recording is stored before the next step.
 */
class Recorder(
    private val store: RecordingStore,
    private val source: SegmentSource,
    private val finalizer: RecordingFinalizer,
    private val clock: Clock,
    private val readPhone: () -> PhoneReadings,
    private val prompter: Prompter,
    private val testFile: File,
    scope: CoroutineScope,
    io: CoroutineDispatcher,
) {
    enum class Test { NONE, RECORDING, READY }

    /** Only the most urgent one is shown: temperature, storage, battery. */
    sealed interface Alert {
        data object Temperature : Alert
        data class Storage(val remainingMs: Long) : Alert
        data object Battery : Alert
    }

    data class State(
        /** False until the recordings from before were read. */
        val loaded: Boolean = false,
        val recordings: List<RecordingLog> = emptyList(),
        /** Length of the running recording, all parts together, in whole seconds. */
        val runningMs: Long = 0,
        val alert: Alert? = null,
        val phone: PhoneReadings? = null,
        /** The camera cannot be used, or was taken away. */
        val cameraLost: Boolean = false,
        /** The camera has been told to record and has not delivered the first frame yet. */
        val starting: Boolean = false,
        val test: Test = Test.NONE,
        /** Null when the running recording has no detection. */
        val guidance: Guidance.View? = null,
        /** What the person is asked to do now. The warnings of [alert] have a banner of their own. */
        val prompt: PromptResolver.Outcome.Shown? = null,
        /** Whether the phone may speak during the running recording. Null when the task does not provide for it. */
        val voice: Boolean? = null,
    ) {
        val running: RecordingLog? get() = recordings.firstOrNull { it.state == RecordingState.RECORDING }

        /** The recording of one reservation; there is never more than one. */
        fun of(reservationId: String): RecordingLog? = recordings.lastOrNull { it.terms.reservationId == reservationId }
    }

    private class Segment(
        val id: String,
        val index: Int,
        val running: SegmentSource.Running,
        val before: Long,
        val file: File,
        /** Size of the parts before this one. */
        val bytesBefore: Long,
        val bytesPerSecond: Long,
    ) {
        val startedAtUs = CompletableDeferred<Long>()
        @Volatile var ms = 0L
        var guidance: Guidance? = null
        var quality: QualityWarnings? = null
    }

    /** The prompts of one recording. They outlive a pause, because their cooldowns do. */
    private inner class Prompts(val id: String, val terms: PromptTerms) {
        /** The end of an utterance that was cut off must not end the next one. */
        private var utterance = 0
        private var voiceMissing = false
        var route: AudioRoute? = null

        val resolver = PromptResolver(terms) { prompt ->
            if (!terms.speaks(prompt, prompter.voiceOn)) return@PromptResolver false
            val number = ++utterance
            val speech = prompter.speak(prompt.text) { enqueue { if (number == utterance) consider(speechFinished = true) } }
            if (speech == Prompter.Speech.NO_VOICE) voiceMissing = true
            speech == Prompter.Speech.STARTED
        }

        /** What belongs in the event log. */
        fun update(needs: List<Need>, atMs: Long, speechFinished: Boolean): List<EventContent> {
            val outcomes = resolver.update(needs, atMs, speechFinished)
            val events = outcomes.map { outcome ->
                val prompt = outcome.prompt
                when (outcome) {
                    is PromptResolver.Outcome.Shown -> {
                        if (prompt.channels.haptic) prompter.vibrate()
                        EventContent.PromptShown(prompt.key, terms.catalogVersionId, prompt.used(outcome.spoken))
                    }
                    is PromptResolver.Outcome.Suppressed ->
                        EventContent.PromptSuppressed(prompt.key, terms.catalogVersionId, outcome.cause)
                }
            }
            return if (voiceMissing && !missingLogged) {
                missingLogged = true
                listOf(EventContent.VoiceUnavailable) + events
            } else {
                events
            }
        }

        private var missingLogged = find(id)?.events.orEmpty().any { it.data == EventContent.VoiceUnavailable.data }
    }

    private val mutableState = MutableStateFlow(State())
    val state: StateFlow<State> = mutableState.asStateFlow()
    val viewfinder: StateFlow<ScreenPicture?> get() = source.viewfinder

    private val commands = Channel<suspend () -> Unit>(Channel.UNLIMITED)
    private var segment: Segment? = null
    private var prompts: Prompts? = null
    private var cameraFor: CaptureSettings? = null
    private var cameraChecks: QualityRules? = null
    private var testKey: SecretKey? = null
    private var testRun: SegmentSource.Running? = null

    init {
        scope.launch(io) {
            recover()
            for (command in commands) command()
        }
        scope.launch(io) {
            while (true) {
                if (segment != null) enqueue(::watchPhone)
                delay(WATCH_INTERVAL_MS)
            }
        }
    }

    private fun enqueue(command: suspend () -> Unit) {
        commands.trySend(command)
    }

    // Commands from the screens

    /** Shows the camera for a task that is being prepared. [quality] is that of the terms it will be recorded with. */
    fun openCamera(settings: CaptureSettings, quality: QualityRules? = null) = enqueue {
        if (segment == null && testRun == null) open(settings, quality)
    }

    /** The screen went away, or the app did. A running recording is saved and paused. */
    fun leave() {
        val now = moment()
        enqueue {
            interrupt(if (readPhone().inCall) Interruption.INCOMING_CALL else Interruption.APP_BACKGROUNDED, now)
            stopTest(keep = false)
            source.close()
            cameraFor = null
            mutableState.update { it.copy(cameraLost = false) }
        }
    }

    /** Five seconds that show what the camera sees. They are never registered and never uploaded. */
    fun test() = enqueue {
        val settings = cameraFor ?: return@enqueue
        if (segment != null || testRun != null) return@enqueue
        stopTest(keep = false)
        val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        testKey = key
        testFile.parentFile?.mkdirs()
        mutableState.update { it.copy(test = Test.RECORDING) }
        val listener = object : SegmentListener {
            @Volatile private var done = false
            override fun started(firstFrameUs: Long) = Unit
            override fun progress(durationMs: Long, bytes: Long) = end(durationMs >= TEST_MS, keep = true)
            override fun failed(reason: Interruption?) = end(true, keep = false)
            private fun end(now: Boolean, keep: Boolean) {
                if (now && !done) {
                    done = true
                    enqueue { stopTest(keep) }
                }
            }
        }
        testRun = startOrNull(SegmentFiles(testFile, null, key), null, settings.copy(imu = false), null, listener)
        if (testRun == null) stopTest(keep = false)
    }

    /** The finished test, while it exists. */
    fun openTest(): StagedMedia? = testKey?.takeIf { state.value.test == Test.READY }?.let { mediaOrNull(testFile, it) }

    fun discardTest() = enqueue { stopTest(keep = false) }

    fun start(terms: RecordingTerms, settings: CaptureSettings) = enqueue {
        if (segment != null || state.value.of(terms.reservationId) != null) return@enqueue
        stopTest(keep = false)
        if (cameraFor != settings || cameraChecks != terms.quality) open(settings, terms.quality)
        val log = RecordingLog(
            id = UUID.randomUUID().toString(),
            terms = terms,
            settings = settings,
            state = RecordingState.PREFLIGHT_PASSED,
            timezoneOffsetMinutes = ZoneId.systemDefault().rules.getOffset(clock.now()).totalSeconds / 60,
        )
        try {
            store.create(log)
        } catch (_: IOException) {
            store.delete(log.id)
            return@enqueue mutableState.update { it.copy(cameraLost = true) }
        }
        put(log)
        begin(log)
    }

    fun resume(id: String) = enqueue {
        val log = find(id) ?: return@enqueue
        if (segment != null || !log.canResume(clock)) return@enqueue
        open(log.settings, log.terms.quality)
        begin(log)
    }

    fun canResume(log: RecordingLog): Boolean = log.canResume(clock)

    /** Ends the recording, or completes one that is paused or could not be completed before. */
    fun finish(id: String) = finish(id, bySize = false)

    private fun finish(id: String, bySize: Boolean) {
        val now = moment()
        enqueue { complete(id, now, bySize) }
    }

    /** How long a recording can get on this phone before the video is too large to send, or the longest duration of the task. */
    fun longestMs(terms: RecordingTerms, settings: CaptureSettings): Long =
        minOf(terms.maxDurationMs, VideoSize.longestMs(terms.maxVideoBytes, source.bytesPerSecond(settings)))

    fun discard(id: String) = enqueue {
        find(id)?.let { if (it.canDiscard) remove(it) }
    }

    /**
     * Changes one recording in the same order as everything else here, so nothing is overwritten. Null from [change]
     * deletes it. Returns what is stored now, or null when the recording is gone.
     */
    @IgnorableReturnValue
    suspend fun amend(id: String, change: (RecordingLog) -> RecordingLog?): RecordingLog? {
        val done = CompletableDeferred<RecordingLog?>()
        val taken = commands.trySend {
            val log = find(id)
            val changed = log?.let(change)
            if (log != null && changed == null) remove(log) else if (changed != null && changed !== log) put(changed)
            done.complete(changed)
        }
        if (taken.isFailure) throw CancellationException("The account was closed")
        return done.await()
    }

    /** Everything of this account, whatever its state. Only after the person has confirmed it (SEC-APP-9). */
    suspend fun deleteAll() {
        val done = CompletableDeferred<Unit>()
        enqueue {
            stopTest(keep = false)
            segment?.running?.stop()
            segment = null
            source.close()
            store.deleteAll()
            mutableState.update { it.copy(recordings = emptyList(), starting = false, alert = null, guidance = null, prompt = null, voice = null) }
            done.complete(Unit)
        }
        done.await()
    }

    /** One of the finished files, decrypted while it is read. */
    fun reader(log: RecordingLog, kind: UploadKind): StagedFile.Reader? {
        val key = store.key(log.id) ?: return null
        return try {
            StagedFile.Reader(if (kind == UploadKind.VIDEO) store.video(log.id) else store.sidecar(log.id), key)
        } catch (_: IOException) {
            null
        }
    }

    /** What the recordings of this account take up on the phone. */
    fun usedBytes(): Long = store.usedBytes()

    fun open(log: RecordingLog): StagedMedia? = store.key(log.id)?.let { mediaOrNull(store.video(log.id), it) }

    /** Closes the camera and the files of a running recording. The next start finds it as one the app was closed in. */
    suspend fun close() {
        commands.close()
        testRun?.stop()
        segment?.running?.stop()
        source.close()
        prompter.close()
        testFile.delete()
    }

    // One command at a time from here on

    private suspend fun open(settings: CaptureSettings, quality: QualityRules?) {
        cameraFor = settings
        cameraChecks = quality
        mutableState.update { it.copy(cameraLost = false) }
        source.open(settings, quality) {
            val now = moment()
            enqueue {
                interrupt(Interruption.CAMERA_UNAVAILABLE, now)
                stopTest(keep = false)
                mutableState.update { it.copy(cameraLost = true) }
            }
        }
    }

    private suspend fun begin(log: RecordingLog) {
        mutableState.update { it.copy(starting = true, runningMs = log.savedMs, cameraLost = false) }
        val index = log.segments.size
        val files = SegmentFiles(store.segmentVideo(log.id, index), store.segmentMeasurements(log.id, index), store.key(log.id)!!)
        val started = CompletableDeferred<Segment>()
        val running = startOrNull(files, log.zeroUs, log.settings, log.terms.quality, object : SegmentListener {
            @Volatile private var ended = false

            override fun started(firstFrameUs: Long) = enqueue {
                val current = started.await()
                if (segment !== current) return@enqueue
                current.startedAtUs.complete(firstFrameUs)
                val begun = find(log.id)!!.let { if (it.zeroUs == null) it.begin(firstFrameUs, clock) else it.resume(firstFrameUs, clock) }
                put(begun)
                val from = begun.segments.last().startOffsetMs
                current.guidance = begun.terms.guidance?.let { Guidance(it, from) }
                current.quality = begun.terms.quality?.let { QualityWarnings(it, from) }
                val rules = begun.terms.prompts
                if (prompts?.id != log.id) prompts = rules?.let { Prompts(log.id, it) }
                if (rules?.voice == true) prompter.open()
                mutableState.update {
                    it.copy(starting = false, guidance = current.guidance?.view, voice = prompter.voiceOn.takeIf { rules?.voice == true })
                }
                // What the last segment ended with is over.
                consider()
            }

            override fun detected(report: DetectorReport) = enqueue {
                if (segment?.id == log.id && segment?.index == index) advise(report)
            }

            override fun checked(result: QualityResult) = enqueue {
                if (segment?.id == log.id && segment?.index == index) warn(result)
            }

            override fun progress(durationMs: Long, bytes: Long) {
                if (!started.isCompleted) return
                @Suppress("OPT_IN_USAGE") val current = started.getCompleted()
                val shownBefore = (current.before + current.ms) / 1_000
                current.ms = durationMs
                val total = current.before + durationMs
                if (total / 1_000 != shownBefore) mutableState.update { it.copy(runningMs = total) }
                if (ended) return
                val full = VideoSize.reached(log.terms.maxVideoBytes, current.bytesPerSecond, current.bytesBefore, bytes, durationMs)
                if (full || total >= log.terms.maxDurationMs) {
                    ended = true
                    finish(log.id, bySize = total < log.terms.maxDurationMs)
                }
            }

            override fun failed(reason: Interruption?) {
                val now = moment()
                enqueue { if (reason == null) encoderFailed() else interrupt(reason, now) }
            }
        })
        if (running == null) {
            notStarted(log.id)
        } else {
            val earlier = log.segments.sumOf { store.segmentVideo(log.id, it.index).length() }
            segment = Segment(log.id, index, running, log.savedMs, files.video, earlier, source.bytesPerSecond(log.settings))
                .also(started::complete)
        }
    }

    private fun startOrNull(
        files: SegmentFiles,
        zeroUs: Long?,
        settings: CaptureSettings,
        quality: QualityRules?,
        listener: SegmentListener,
    ) = try {
        source.start(files, zeroUs, settings, quality, listener)
    } catch (_: IOException) {
        null
    } catch (_: IllegalStateException) {
        // Includes MediaCodec.CodecException: another app holds the encoder or the camera is closed.
        null
    }

    /** The camera delivered nothing. A new recording leaves no trace; a paused one stays as it was. */
    private fun notStarted(id: String) {
        find(id)?.let { if (it.zeroUs == null) remove(it) }
        mutableState.update { it.copy(starting = false, cameraLost = true) }
    }

    /** Stops the camera part. Returns the length of the segment, or null when no recording was running. */
    private suspend fun stopSegment(): Pair<RecordingLog, Long>? {
        val ending = segment ?: return null
        val measured = ending.running.stop()
        segment = null
        mutableState.update { it.copy(starting = false, alert = null, guidance = null, prompt = null, voice = null) }
        val log = find(ending.id) ?: return null
        if (log.state != RecordingState.RECORDING) {
            if (log.zeroUs == null) remove(log)
            return null
        }
        return log to (measured ?: finalizer.measure(log, ending.index))
    }

    private suspend fun interrupt(reason: Interruption, now: Clock) {
        val (log, ms) = stopSegment() ?: return
        source.close()
        cameraFor = null
        put(log.interrupt(reason, ms, now))
        // Leaving the app is the person's own doing, and during a call nothing should speak.
        val failure = reason != Interruption.APP_BACKGROUNDED && reason != Interruption.INCOMING_CALL
        endPrompts(log.id, if (failure) listOf(Need(PromptTrigger.RECORDING_STOPPED)) else emptyList())
    }

    private suspend fun encoderFailed() {
        val starting = state.value.starting
        val (log, ms) = stopSegment() ?: run {
            if (starting) mutableState.update { it.copy(cameraLost = true) }
            return
        }
        put(log.fail(ms))
        endPrompts(log.id, listOf(Need(PromptTrigger.RECORDING_STOPPED)))
        source.close()
        cameraFor = null
    }

    private suspend fun complete(id: String, now: Clock, bySize: Boolean) {
        val stopped = stopSegment()
        source.close()
        cameraFor = null
        // A prompt that still waits gets its event before the last one.
        endPrompts(id, emptyList())
        prompts = null
        val log = find(id) ?: return
        val finalizing = when (log.state) {
            RecordingState.RECORDING -> log.finish(stopped!!.second, now).copy(endedBySize = bySize)
            RecordingState.PAUSED_INTERRUPTED, RecordingState.RECORDING_FAILED -> log.finish(null, now)
            RecordingState.FINALIZE_FAILED -> log.to(RecordingState.FINALIZING)
            else -> return
        }
        put(finalizing)
        assemble(finalizing)
    }

    private fun assemble(log: RecordingLog) {
        val done = try {
            log.to(RecordingState.STAGED_ENCRYPTED).copy(result = finalizer.finish(log))
        } catch (_: IOException) {
            log.to(RecordingState.FINALIZE_FAILED)
        }
        put(done)
        if (done.result != null) finalizer.clean(done)
    }

    private fun advise(report: DetectorReport) {
        val current = segment ?: return
        val guidance = current.guidance ?: return
        val log = find(current.id)?.takeIf { it.state == RecordingState.RECORDING } ?: return
        val events = guidance.next(report, log.zeroUs ?: return)
        if (events.isNotEmpty()) put(events.fold(log) { updated, event -> updated.record(event, clock) })
        mutableState.update { it.copy(guidance = guidance.view) }
        consider()
    }

    private fun warn(result: QualityResult) {
        val current = segment ?: return
        val log = find(current.id)?.takeIf { it.state == RecordingState.RECORDING } ?: return
        current.quality?.next(result, log.zeroUs ?: return)?.let { put(log.record(it, clock)) }
        consider()
    }

    /** Lets the prompts of the running recording follow what is known now. */
    private fun consider(speechFinished: Boolean = false) {
        val current = prompts ?: return
        val log = find(current.id) ?: return
        val running = segment?.takeIf { it.id == current.id && log.state == RecordingState.RECORDING }
        val alert = when (state.value.alert) {
            Alert.Temperature -> PromptTrigger.THERMAL_WARNING
            is Alert.Storage -> PromptTrigger.STORAGE_LOW
            Alert.Battery, null -> null
        }
        val needs = if (running == null) {
            ended
        } else {
            running.guidance?.needs().orEmpty() + running.quality?.needs(log.offset(clock)).orEmpty() + listOfNotNull(alert?.let { Need(it) })
        }
        if (running != null) ended = emptyList()
        tell(current, log, needs, speechFinished)
        val shown = current.resolver.current?.takeIf { it.prompt.trigger !in WITH_OWN_BANNER && running != null }
        mutableState.update { it.copy(prompt = shown) }
    }

    /** What is still open while the recording does not run. */
    private var ended = emptyList<Need>()

    private fun endPrompts(id: String, needs: List<Need>) {
        ended = needs
        if (prompts?.id == id) consider()
    }

    private fun tell(prompts: Prompts, log: RecordingLog, needs: List<Need>, speechFinished: Boolean) {
        val events = prompts.update(needs, log.offset(clock), speechFinished)
        if (events.isNotEmpty()) put(events.fold(log) { updated, event -> updated.record(event, clock) })
    }

    private suspend fun watchPhone() {
        val phone = readPhone()
        val current = segment ?: return
        val log = find(current.id)?.takeIf { it.state == RecordingState.RECORDING } ?: return
        val before = state.value.phone?.thermalState
        val thermal = phone.thermalState
        val storage = storageAlert(log, current, phone.freeStorageBytes)
        var updated = log
        if (thermal != null && thermal != before) updated = updated.record(EventContent.Thermal(thermal), clock)
        if (storage != null && updated.events.none { it.type == EventContent.StorageLow(0).type }) {
            updated = updated.record(EventContent.StorageLow(phone.freeStorageBytes), clock)
        }
        prompts?.takeIf { it.terms.voice }?.let { prompts ->
            val route = prompter.route
            if (prompts.route != null && prompts.route != route) updated = updated.record(EventContent.AudioRouteChanged(route), clock)
            prompts.route = route
        }
        if (updated !== log) put(updated)
        mutableState.update {
            it.copy(
                phone = phone,
                alert = when {
                    thermal == ThermalState.SERIOUS -> Alert.Temperature
                    storage != null -> storage
                    phone.batteryLow -> Alert.Battery
                    else -> null
                },
            )
        }
        consider()
        if (thermal == ThermalState.CRITICAL) interrupt(Interruption.THERMAL_CRITICAL, moment())
    }

    /**
     * Warns when the space, at the rate this recording really uses it, does not last until the longest duration of the
     * task. A recording in several parts needs its size once more while the parts are joined.
     */
    private fun storageAlert(log: RecordingLog, current: Segment, freeBytes: Long): Alert.Storage? {
        val ms = current.ms
        if (ms < RATE_AFTER_MS) return null
        val bytesPerSecond = maxOf(current.file.length() * 1_000 / ms, 1)
        val joining = if (current.index == 0) 0 else bytesPerSecond * (current.before + ms) / 1_000
        val share = if (current.index == 0) 1 else 2
        val lastsMs = maxOf(freeBytes - joining, 0) * 1_000 / bytesPerSecond / share
        return if (lastsMs < longestMs(log.terms, log.settings) - current.before - ms) Alert.Storage(lastsMs) else null
    }

    private suspend fun stopTest(keep: Boolean) {
        val complete = testRun?.stop() != null
        testRun = null
        val ready = keep && complete
        if (!ready) {
            testKey = null
            testFile.delete()
        }
        mutableState.update { it.copy(test = if (ready) Test.READY else Test.NONE) }
    }

    /** What the previous process left behind. Its test clip has lost its key, and a recording without a frame is nothing. */
    private fun recover() {
        testFile.delete()
        val found = store.all()
        for (log in found) {
            // Every state is named: a new one must never end up being deleted here.
            when (log.state) {
                RecordingState.RECORDING ->
                    put(log.afterProcessDeath(finalizer.measure(log, log.segments.last().index), clock))
                RecordingState.FINALIZING -> assemble(log)
                RecordingState.STAGED_ENCRYPTED -> {
                    finalizer.clean(log)
                    put(log)
                }
                RecordingState.UPLOADING -> put(log.to(RecordingState.UPLOAD_QUEUED))
                RecordingState.UPLOAD_QUEUED, RecordingState.UPLOAD_PAUSED, RecordingState.UPLOAD_FAILED,
                RecordingState.UPLOADED, RecordingState.CHECKSUM_MISMATCH,
                -> put(log)
                RecordingState.PAUSED_INTERRUPTED, RecordingState.RECORDING_FAILED, RecordingState.FINALIZE_FAILED -> put(log)
                RecordingState.CREATED, RecordingState.PREFLIGHT_FAILED, RecordingState.PREFLIGHT_PASSED,
                RecordingState.TASK_EXPIRED, RecordingState.DISCARDED_BY_USER,
                -> store.delete(log.id)
            }
        }
        mutableState.update { it.copy(loaded = true) }
    }

    private fun find(id: String) = state.value.recordings.firstOrNull { it.id == id }

    private fun put(log: RecordingLog) {
        try {
            store.save(log)
        } catch (_: IOException) {
            // Not even a few hundred bytes are free. The recording goes on in memory and is stored with the next change.
        }
        mutableState.update { state -> state.copy(recordings = state.recordings.filter { it.id != log.id } + log) }
    }

    private fun remove(log: RecordingLog) {
        store.delete(log.id)
        mutableState.update { state -> state.copy(recordings = state.recordings.filter { it.id != log.id }) }
    }

    private fun mediaOrNull(file: File, key: SecretKey) = try {
        StagedMedia(file, key)
    } catch (_: IOException) {
        null
    }

    /** The clocks at the moment something happened. Closing the files takes a while and must not move it. */
    private fun moment(): Clock {
        val elapsed = clock.elapsedUs()
        val now = clock.now()
        return object : Clock {
            override fun elapsedUs() = elapsed
            override fun bootCount() = clock.bootCount()
            override fun now(): Instant = now
        }
    }

    companion object {
        const val TEST_MS = 5_000L
        private const val WATCH_INTERVAL_MS = 1_000L
        private val WITH_OWN_BANNER = setOf(PromptTrigger.THERMAL_WARNING, PromptTrigger.STORAGE_LOW, PromptTrigger.RECORDING_STOPPED)

        /** Before that the size of the file says little about the rate. */
        private const val RATE_AFTER_MS = 5_000L
    }
}
