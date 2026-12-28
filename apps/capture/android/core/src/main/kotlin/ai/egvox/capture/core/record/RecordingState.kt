package ai.egvox.capture.core.record

/** The states of a recording that live on this phone (PRD 6.1). The server owns everything after [UPLOADED]. */
enum class RecordingState {
    CREATED,
    PREFLIGHT_FAILED,
    PREFLIGHT_PASSED,
    RECORDING,
    PAUSED_INTERRUPTED,
    RECORDING_FAILED,
    FINALIZING,
    FINALIZE_FAILED,
    STAGED_ENCRYPTED,
    UPLOAD_QUEUED,
    UPLOADING,
    UPLOAD_PAUSED,

    /** Refused, and only the person can do something about it. Anything that passes by itself stays queued. */
    UPLOAD_FAILED,

    /** Everything has arrived. The files stay until the server has checked them (FR-C-35). */
    UPLOADED,
    CHECKSUM_MISMATCH,
    TASK_EXPIRED,
    DISCARDED_BY_USER,
    ;

    /** Where a recording may go from here. Everything else is a programming error, never a silent correction. */
    val next: Set<RecordingState>
        get() = when (this) {
            CREATED, PREFLIGHT_FAILED -> setOf(PREFLIGHT_PASSED, PREFLIGHT_FAILED, TASK_EXPIRED, DISCARDED_BY_USER)
            PREFLIGHT_PASSED -> setOf(RECORDING, PREFLIGHT_FAILED, RECORDING_FAILED, TASK_EXPIRED, DISCARDED_BY_USER)
            RECORDING -> setOf(PAUSED_INTERRUPTED, FINALIZING, RECORDING_FAILED)
            PAUSED_INTERRUPTED -> setOf(RECORDING, FINALIZING, RECORDING_FAILED, DISCARDED_BY_USER)
            RECORDING_FAILED, FINALIZE_FAILED -> setOf(FINALIZING, DISCARDED_BY_USER)
            FINALIZING -> setOf(STAGED_ENCRYPTED, FINALIZE_FAILED)
            STAGED_ENCRYPTED -> setOf(UPLOAD_QUEUED, DISCARDED_BY_USER)
            UPLOAD_QUEUED -> setOf(UPLOADING, UPLOAD_PAUSED, UPLOAD_FAILED)
            UPLOADING -> setOf(UPLOAD_QUEUED, UPLOAD_PAUSED, UPLOAD_FAILED, UPLOADED, CHECKSUM_MISMATCH)
            UPLOAD_PAUSED -> setOf(UPLOAD_QUEUED)
            // Only while the server knows nothing of it; see RecordingLog.canDiscard.
            UPLOAD_FAILED -> setOf(UPLOAD_QUEUED, DISCARDED_BY_USER)
            UPLOADED -> setOf(CHECKSUM_MISMATCH, UPLOAD_FAILED)
            CHECKSUM_MISMATCH -> setOf(UPLOAD_QUEUED)
            TASK_EXPIRED, DISCARDED_BY_USER -> emptySet()
        }

    /** Handed over by the person. Before that a recording can still be continued, reviewed or thrown away. */
    val sent: Boolean
        get() = this in setOf(UPLOAD_QUEUED, UPLOADING, UPLOAD_PAUSED, UPLOAD_FAILED, UPLOADED, CHECKSUM_MISMATCH)
}
