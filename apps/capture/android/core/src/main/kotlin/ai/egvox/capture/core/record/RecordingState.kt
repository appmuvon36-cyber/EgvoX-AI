package ai.egvox.capture.core.record

/** The states of a recording that live on this phone (PRD 6.1), up to the encrypted file. Uploading follows in C5. */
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
            STAGED_ENCRYPTED -> setOf(DISCARDED_BY_USER)
            TASK_EXPIRED, DISCARDED_BY_USER -> emptySet()
        }
}
