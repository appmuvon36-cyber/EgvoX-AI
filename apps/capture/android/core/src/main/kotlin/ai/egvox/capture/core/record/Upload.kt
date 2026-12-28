package ai.egvox.capture.core.record

import java.util.UUID
import kotlinx.serialization.Serializable

/** The two files of a recording. The names are those of the contract. */
enum class UploadKind(val wire: String, val mimeType: String) {
    // The small one goes first, so the server can already refuse it before the video is sent.
    SIDECAR("sidecar", "application/x-ndjson"),
    VIDEO("video", "video/mp4"),
}

/** How far the hand-over to the server has come. Stored with the recording, so it goes on after any interruption. */
@Serializable
data class Upload(
    /** The reservation it is sent for. It may have ended while the phone was offline and been replaced by a new one. */
    val reservationId: String,
    val registerKey: String = newKey(),
    /** The server's ID, once it has registered the recording. */
    val recordingId: String? = null,
    val lastEventSeq: Int = 0,
    val files: Map<UploadKind, UploadFile> = UploadKind.entries.associateWith { UploadFile() },
    /** The person agreed to send this one over a metered network. */
    val mobileAllowed: Boolean = false,
    val problem: UploadProblem? = null,
) {
    val sentBytes: Long get() = files.values.sumOf { it.sent }

    fun with(kind: UploadKind, change: (UploadFile) -> UploadFile) =
        copy(files = files + (kind to change(files.getValue(kind))))

    companion object {
        fun newKey(): String = UUID.randomUUID().toString()
    }
}

@Serializable
data class UploadFile(
    /** Names the upload session. The same key opens the same session again; a new one starts the file over. */
    val sessionKey: String = Upload.newKey(),
    /** Where the storage takes the rest of the file. */
    val location: String? = null,
    val sent: Long = 0,
    /** The server has been told that the file is complete. */
    val completed: Boolean = false,
)

/** Why the server refused. [reasons] are the codes of a task that is not open to this account. */
@Serializable
data class UploadProblem(val code: String?, val requestId: String? = null, val reasons: List<String> = emptyList()) {
    companion object {
        /** Set by the app: the server has ended the recording without checking its files. Nothing can be sent any more. */
        const val ENDED = "recording_ended"

        /** Set by the app: the copy on this phone cannot be read any more. */
        const val FILE_DAMAGED = "local_file_damaged"

        /** The server had it before, although this phone never got the answer. */
        const val REGISTERED = "recording_already_registered"

        /** How the server says that the grace period is over. Only it decides that, never the clock of the phone. */
        val TOO_LATE = setOf("reservation_expired", "task_expired")
    }
}
