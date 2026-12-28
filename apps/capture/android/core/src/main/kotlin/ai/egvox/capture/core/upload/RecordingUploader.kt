package ai.egvox.capture.core.upload

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.record.RecordingEvent
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.StagedResult
import ai.egvox.capture.core.record.Upload
import ai.egvox.capture.core.record.UploadFile
import ai.egvox.capture.core.record.UploadKind
import ai.egvox.capture.core.record.UploadProblem
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/** Stores how far an upload has come and returns the stored value. */
fun interface UploadSteps {
    @IgnorableReturnValue
    suspend fun save(change: (Upload) -> Upload): Upload
}

/**
 * Takes one recording from the phone to the server: register, event log, both files, confirmation (FR-C-26, FR-C-30 to
 * FR-C-35). Each finished step is stored before the next one, so it can be stopped anywhere and called again.
 */
class RecordingUploader(
    private val api: RecordingApi,
    private val tus: TusClient,
    private val open: (RecordingLog, UploadKind) -> StagedFile.Reader?,
) {
    sealed interface Outcome {
        /** The server has checked both files; the copy on this phone may go (FR-C-35). */
        data object Confirmed : Outcome

        /** Everything was sent and the server has not finished checking. */
        data object Waiting : Outcome

        /** These files arrived different from the ones on the phone and have to be sent again. */
        data class Mismatch(val files: Set<UploadKind>) : Outcome

        /** Only the person can go on. */
        data class Refused(val problem: UploadProblem) : Outcome
    }

    private class Refusal(val problem: UploadProblem) : Exception()

    /**
     * Throws [ApiException] when it should be tried again later. [onProgress] reports all bytes of the recording that have left the phone.
     */
    suspend fun run(log: RecordingLog, steps: UploadSteps, onProgress: (Long) -> Unit): Outcome = try {
        send(log, steps, onProgress)
    } catch (e: Refusal) {
        Outcome.Refused(e.problem)
    } catch (e: ApiException.Rejected) {
        if (passesByItself(e.status)) throw e
        val ended = if (e.code == ALREADY_REGISTERED) check(log) as? Outcome.Refused else null
        ended ?: Outcome.Refused(problem(e))
    }

    private fun passesByItself(status: Int) = status in setOf(401, 408, 425, 429) || status >= 500

    private suspend fun send(log: RecordingLog, steps: UploadSteps, onProgress: (Long) -> Unit): Outcome {
        val result = checkNotNull(log.result)
        val id = checkNotNull(log.upload).recordingId ?: register(log, steps)
        sendEvents(id, log, steps)
        var server: ServerRecording? = null
        for (kind in UploadKind.entries) {
            server = try {
                sendFile(id, kind, log, result, steps, onProgress) ?: server
            } catch (e: ApiException.Rejected) {
                if (e.code != "checksum_mismatch") throw e
                return Outcome.Mismatch(setOf(kind))
            }
        }
        return judge(server ?: api.list().firstOrNull { it.id == id } ?: return Outcome.Waiting)
    }

    /** What the server says about a recording that has been sent. */
    suspend fun check(log: RecordingLog): Outcome =
        api.list().firstOrNull { it.id == log.upload?.recordingId }?.let(::judge) ?: Outcome.Waiting

    private fun judge(server: ServerRecording) = when {
        server.verified -> Outcome.Confirmed
        server.state in ENDED_STATES -> Outcome.Refused(UploadProblem(UploadProblem.ENDED))
        server.state == "CHECKSUM_MISMATCH" ->
            Outcome.Mismatch(UploadKind.entries.filter { it.wire in server.pendingUploads }.toSet().ifEmpty { UploadKind.entries.toSet() })
        else -> Outcome.Waiting
    }

    private suspend fun register(log: RecordingLog, steps: UploadSteps): String {
        val upload = checkNotNull(log.upload)
        val server = try {
            api.register(log, upload.reservationId, upload.registerKey)
        } catch (e: ApiException.Rejected) {
            if (e.code != KEY_CONFLICT) throw e
            val key = steps.save { it.copy(registerKey = Upload.newKey()) }.registerKey
            api.register(log, upload.reservationId, key)
        }
        steps.save { it.copy(recordingId = server.id, lastEventSeq = server.lastEventSeq) }
        return server.id
    }

    private suspend fun sendEvents(id: String, log: RecordingLog, steps: UploadSteps) {
        var last = steps.save { it }.lastEventSeq
        var corrected = false
        while (true) {
            val batch = batch(log.events.filter { it.seq > last }).ifEmpty { return }
            val next = try {
                api.appendEvents(id, log.id, batch)
            } catch (e: ApiException.Rejected) {
                val known = (e.details["last_seq"] as? JsonPrimitive)?.intOrNull
                if (e.code != "event_sequence_conflict" || known == null || corrected) throw e
                corrected = true
                known
            }
            if (next == last) throw ApiException.MalformedResponse(null)
            last = next
            steps.save { it.copy(lastEventSeq = last) }
        }
    }

    /** Stays below the limits of the contract: 500 events and 256 KiB in one request. */
    private fun batch(events: List<RecordingEvent>): List<RecordingEvent> {
        var bytes = 0
        return events.take(MAX_EVENTS).takeWhile {
            bytes += it.toString().length + EVENT_OVERHEAD_BYTES
            bytes <= MAX_BATCH_BYTES
        }.ifEmpty { events.take(1) }
    }

    /** Null when the file had been completed before. */
    private suspend fun sendFile(
        id: String,
        kind: UploadKind,
        log: RecordingLog,
        result: StagedResult,
        steps: UploadSteps,
        onProgress: (Long) -> Unit,
    ): ServerRecording? {
        val bytes = if (kind == UploadKind.VIDEO) result.videoBytes else result.sidecarBytes
        val sha256 = if (kind == UploadKind.VIDEO) result.videoSha256 else result.sidecarSha256
        suspend fun renew() = steps.save { it.with(kind) { UploadFile() } }
        var renewals = 0
        while (true) {
            val upload = steps.save { it }
            val file = upload.files.getValue(kind)
            if (file.completed) return null
            val before = upload.sentBytes - file.sent
            try {
                val session = api.openSession(id, kind, sha256, bytes, file.sessionKey)
                transfer(session.upload, kind, file, log, bytes, steps) { onProgress(before + it) }
                val server = api.complete(id, session.id, sha256, bytes)
                steps.save { it.with(kind) { file -> file.copy(sent = bytes, completed = true) } }
                return server
            } catch (e: UploadGoneException) {
                if (renewals++ == MAX_RENEWALS) throw ApiException.Rejected(503, null, null, null)
                renew()
            } catch (e: ApiException.Rejected) {
                when (e.code) {
                    ALREADY_REGISTERED -> return null
                    // An ended session answers its old key with one of these.
                    "upload_session_expired", KEY_CONFLICT -> {
                        if (renewals++ == MAX_RENEWALS) throw e
                        renew()
                    }
                    "upload_incomplete" -> if (renewals++ == MAX_RENEWALS) throw e
                    else -> throw e
                }
            } catch (_: UploadRefusedException) {
                throw Refusal(UploadProblem(code = null))
            } catch (_: StagedFileException) {
                throw Refusal(UploadProblem(FILE_DAMAGED))
            }
        }
    }

    private suspend fun transfer(
        target: UploadTarget,
        kind: UploadKind,
        file: UploadFile,
        log: RecordingLog,
        bytes: Long,
        steps: UploadSteps,
        onProgress: (Long) -> Unit,
    ) {
        if (target.protocol != "tus" || target.chunkSize <= 0) throw ApiException.MalformedResponse(null)
        val reader = open(log, kind)?.takeIf { it.complete && it.size == bytes } ?: throw Refusal(UploadProblem(FILE_DAMAGED))
        reader.use {
            var offset = 0L
            val location = file.location?.also { offset = tus.offset(target, it) } ?: tus.create(target, bytes)
            while (true) {
                steps.save { it.with(kind) { stored -> stored.copy(location = location, sent = offset) } }
                onProgress(offset)
                if (offset >= bytes) return
                val next = tus.append(target, location, reader, offset, onProgress)
                // Nothing was taken: better to wait than to send the same chunk over and over.
                if (next == offset) throw ApiException.Offline()
                offset = next
            }
        }
    }

    private fun problem(e: ApiException.Rejected) = UploadProblem(
        e.code, e.requestId,
        (e.details["reasons"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull },
    )

    companion object {
        /** Set by the app, not by the server: the copy on this phone cannot be read any more. */
        const val FILE_DAMAGED = "local_file_damaged"
        private val ENDED_STATES = setOf("REJECTED", "POLICY_BLOCKED", "PROCESSING_FAILED", "DISCARDED_BY_USER")
        private const val KEY_CONFLICT = "idempotency_key_conflict"
        private const val ALREADY_REGISTERED = "recording_already_registered"
        private const val MAX_EVENTS = 500
        private const val MAX_BATCH_BYTES = 200 * 1024
        private const val EVENT_OVERHEAD_BYTES = 64
        private const val MAX_RENEWALS = 2
    }
}

/** Sent by the person: from here on the queue takes it. */
fun RecordingLog.send(reservationId: String): RecordingLog = to(RecordingState.UPLOAD_QUEUED).copy(upload = Upload(reservationId))

/** The damaged [files] start over. The person decides when, because it costs data. */
fun RecordingLog.mismatch(files: Set<UploadKind>): RecordingLog = to(RecordingState.CHECKSUM_MISMATCH)
    .copy(upload = files.fold(checkNotNull(upload)) { upload, kind -> upload.with(kind) { UploadFile() } })

/** After a refusal or a mismatch. A recording the server has not registered yet may get a new [reservationId]. */
fun RecordingLog.retry(reservationId: String?): RecordingLog {
    val before = checkNotNull(upload)
    val moved = if (before.recordingId == null && reservationId != null && reservationId != before.reservationId) {
        before.copy(reservationId = reservationId, registerKey = Upload.newKey())
    } else {
        before
    }
    return to(RecordingState.UPLOAD_QUEUED).copy(upload = moved.copy(problem = null))
}
