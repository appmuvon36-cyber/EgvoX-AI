package ai.egvox.capture.record

import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import androidx.camera.core.SurfaceRequest
import java.io.File
import javax.crypto.SecretKey
import kotlinx.coroutines.flow.StateFlow

/** Where one segment goes. Both files are encrypted with [key] while they are written. */
class SegmentFiles(val video: File, val measurements: File?, val key: SecretKey)

/** Calls may come from any thread. After [stopped] nothing follows. */
interface SegmentListener {
    /** Capture time of the first frame in the file, on the clock that also counts sleep. */
    fun started(firstFrameUs: Long)

    /** Length of the video that the encoder has delivered so far. */
    fun progress(durationMs: Long)

    /** Advice about the picture. A source without a detector never calls it. */
    fun detected(report: DetectorReport) = Unit

    /** Nothing more can be written. [Running.stop] must still be called. A null [reason] is a fault of the encoder. */
    fun failed(reason: Interruption?)
}

/** The camera with its encoder. Replaced in tests. */
interface SegmentSource {
    /** The picture for the screen, while the camera is open. */
    val viewfinder: StateFlow<SurfaceRequest?>

    /** Shows the camera. Reports a camera that cannot be opened, or is taken away, through [onLost]. */
    suspend fun open(settings: CaptureSettings, onLost: () -> Unit)

    suspend fun close()

    /**
     * Records until [Running.stop]. [zeroUs] is the zero of the recording clock, or null when the first frame of this
     * segment defines it.
     */
    fun start(files: SegmentFiles, zeroUs: Long?, settings: CaptureSettings, listener: SegmentListener): Running

    interface Running {
        /** Closes the files. Returns the length of the video in milliseconds, or null when it has to be measured. */
        suspend fun stop(): Long?
    }
}
