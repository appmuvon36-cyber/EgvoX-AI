package ai.egvox.capture.core.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Always from the signed profile. */
@Serializable
data class CoverageThresholds(
    @SerialName("grace_ms") val graceMs: Long,
    @SerialName("missing_threshold_ms") val missingMs: Long,
    @SerialName("recovery_ms") val recoveryMs: Long,
) {
    val usable: Boolean get() = graceMs in 1..missingMs && recoveryMs > 0
}

/**
 * Whether one required thing is in view (FR-C-42, MODEL_BUNDLE.md §6). Pure: it knows no camera, model or clock. The
 * shared vectors hold it equal to the iOS app. [maxGapMs] is the longest interval between two results that still counts.
 */
class Coverage(private val thresholds: CoverageThresholds, private val maxGapMs: Long) {
    enum class State { UNKNOWN, VISIBLE, GRACE, MISSING, RECOVERING }

    sealed interface Event {
        /** Not [seenBefore] means never since the segment began. */
        data class Missing(val seenBefore: Boolean) : Event
        data class Recovered(val missingMs: Long) : Event
    }

    var state = State.UNKNOWN
        private set

    /** Absent for longer than the grace time. Changes only what the screen shows. */
    val searching: Boolean get() = state == State.GRACE && counted >= thresholds.graceMs

    /** Time in results of the same kind that follow each other. An outage adds nothing and takes nothing away. */
    private var counted = 0L
    private var wasThere: Boolean? = null
    private var lastMs = 0L
    private var outage = false
    private var missingSinceMs = 0L

    /** A new recording, or one that goes on after a pause. */
    fun start(atMs: Long) {
        state = State.UNKNOWN
        counted = 0
        wasThere = null
        lastMs = atMs
        outage = false
    }

    /** The detector has stopped or is late. The interval that contains this moment does not count. */
    fun unavailable() {
        outage = true
    }

    /** [atMs] is the capture time of the frame on the recording clock. One that is out of order is dropped. */
    fun result(there: Boolean, atMs: Long): Event? {
        if (atMs < lastMs) return null
        val interval = atMs - lastMs
        if (there != wasThere) counted = 0 else if (!outage && interval <= maxGapMs) counted += interval
        wasThere = there
        lastMs = atMs
        outage = false
        return if (there) seen() else absent()
    }

    private fun seen(): Event? {
        when (state) {
            State.UNKNOWN, State.GRACE -> state = State.VISIBLE
            State.MISSING -> state = State.RECOVERING
            State.VISIBLE, State.RECOVERING -> Unit
        }
        if (state != State.RECOVERING || counted < thresholds.recoveryMs) return null
        state = State.VISIBLE
        return Event.Recovered(lastMs - missingSinceMs)
    }

    private fun absent(): Event? {
        when (state) {
            State.VISIBLE -> state = State.GRACE
            State.RECOVERING -> state = State.MISSING
            State.UNKNOWN, State.GRACE, State.MISSING -> Unit
        }
        if (state == State.MISSING || counted < thresholds.missingMs) return null
        val seenBefore = state == State.GRACE
        state = State.MISSING
        missingSinceMs = lastMs
        return Event.Missing(seenBefore)
    }
}
