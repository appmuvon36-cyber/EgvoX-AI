package ai.egvox.capture.record

import ai.egvox.capture.core.model.DetectorReport
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import android.view.Surface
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

    /** Length of the video that the encoder has delivered so far, and the size it has in a file. */
    fun progress(durationMs: Long, bytes: Long)

    /** Advice about the picture. A source without a detector never calls it. */
    fun detected(report: DetectorReport) = Unit

    /** Advice about light and movement, only for the checks that were asked for. */
    fun checked(result: QualityResult) = Unit

    /** Nothing more can be written. [Running.stop] must still be called. A null [reason] is a fault of the encoder. */
    fun failed(reason: Interruption?)
}

/** How the camera's picture gets to the screen. */
sealed interface ScreenPicture {
    /** The camera draws on the screen itself. */
    class Direct(val request: SurfaceRequest) : ScreenPicture

    /** The app draws, because it also looks at the picture. [aspect] is width by height, upright. */
    interface Drawn : ScreenPicture {
        val aspect: Float

        /** Also called when the size of [surface] changes. */
        fun show(surface: Surface, width: Int, height: Int)

        /** After this returns, nothing draws on [surface]. */
        fun hide(surface: Surface)
    }
}

/** The camera with its encoder. Replaced in tests. */
interface SegmentSource {
    /** The picture for the screen, while the camera is open. */
    val viewfinder: StateFlow<ScreenPicture?>

    /**
     * Shows the camera. Reports a camera that cannot be opened, or is taken away, through [onLost]. Segments that check the
     * picture need the same [quality] here, because the way to the screen never changes while something is recorded.
     */
    suspend fun open(settings: CaptureSettings, quality: QualityRules?, onLost: () -> Unit)

    suspend fun close()

    /**
     * Records until [Running.stop]. [zeroUs] is the zero of the recording clock, or null when the first frame of this
     * segment defines it. Without [quality] the picture is not looked at.
     */
    fun start(files: SegmentFiles, zeroUs: Long?, settings: CaptureSettings, quality: QualityRules?, listener: SegmentListener): Running

    /** What the encoder is told to use for a video in this format, sound included. */
    fun bytesPerSecond(settings: CaptureSettings): Long

    interface Running {
        /** Closes the files. Returns the length of the video in milliseconds, or null when it has to be measured. */
        suspend fun stop(): Long?
    }
}
