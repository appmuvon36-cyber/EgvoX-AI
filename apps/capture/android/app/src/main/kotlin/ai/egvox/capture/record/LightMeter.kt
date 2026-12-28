package ai.egvox.capture.record

import ai.egvox.capture.core.model.FrameSampler
import ai.egvox.capture.core.model.LumaCount
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.record.CaptureSettings
import android.annotation.SuppressLint
import android.graphics.ImageFormat
import android.hardware.DataSpace
import android.os.Build
import android.os.SystemClock
import android.util.Log
import android.util.Size
import androidx.annotation.OptIn
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import java.util.concurrent.Executors

/**
 * Measures how dark and how bright the picture is, on small copies of the frames that are recorded. It never holds the
 * camera up: a frame that arrives while the last one is measured is dropped.
 */
class LightMeter(private val rules: QualityRules, private val settings: CaptureSettings, private val listener: SegmentListener) {
    private val executor = Executors.newSingleThreadExecutor()
    private val sampler = FrameSampler(rules.sampleHz)

    private var seen = false

    val useCase: ImageAnalysis = ImageAnalysis.Builder()
        .setTargetRotation(settings.displayRotation)
        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
        .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
        .setResolutionSelector(
            // The same shape as the video, so that the same part of the scene is measured.
            ResolutionSelector.Builder()
                .setAspectRatioStrategy(if (settings.isWide()) AspectRatioStrategy.RATIO_16_9_FALLBACK_AUTO_STRATEGY else AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
                .setResolutionStrategy(ResolutionStrategy(SMALL, ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER))
                .build(),
        )
        .build()
        .apply { setAnalyzer(executor) { image -> image.use(::measure) } }

    /** After the camera has let go of [useCase]. */
    fun close() {
        useCase.clearAnalyzer()
        executor.shutdown()
    }

    private fun measure(image: ImageProxy) {
        if (!seen) {
            seen = true
            Log.i(TAG, "First picture: ${image.width}x${image.height}, format ${image.format}")
        }
        val frameUs = settings.elapsedUs(image.imageInfo.timestamp / 1_000)
        if (!sampler.take(frameUs)) return
        val count = videoRange(image)?.let { videoRange ->
            val plane = image.planes[0]
            LumaCount.of(plane.buffer, image.width, image.height, plane.rowStride, videoRange)
        }
        rules.tooDark?.let { listener.checked(QualityResult(QualityCheck.TOO_DARK, count?.tooDark(it), frameUs)) }
        rules.tooBright?.let { listener.checked(QualityResult(QualityCheck.TOO_BRIGHT, count?.tooBright(it), frameUs)) }
    }

    /** Null when the frame is not 8-bit SDR. Before Android 13 a frame does not say its range; full is the camera's default. */
    @SuppressLint("WrongConstant") // The two platform classes annotate the same value with different lists.
    @OptIn(ExperimentalGetImage::class)
    private fun videoRange(image: ImageProxy): Boolean? {
        if (image.format != ImageFormat.YUV_420_888) return null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        val space = image.image?.dataSpace ?: return null
        return when (DataSpace.getTransfer(space)) {
            DataSpace.TRANSFER_HLG, DataSpace.TRANSFER_ST2084 -> null
            else -> DataSpace.getRange(space) == DataSpace.RANGE_LIMITED
        }
    }

    companion object {
        const val TAG = "egvox.light"
        private val SMALL = Size(640, 360)

        private fun CaptureSettings.isWide() = maxOf(width, height) * 3 > minOf(width, height) * 4
    }
}

/** The time of a frame on the clock that also counts sleep. The camera of some phones uses the one that does not. */
fun CaptureSettings.elapsedUs(sensorUs: Long): Long =
    if (clockAligned) sensorUs else sensorUs + (SystemClock.elapsedRealtimeNanos() - System.nanoTime()) / 1_000
