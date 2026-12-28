package ai.egvox.capture.record

import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.SidecarLine.DropReason
import android.content.Context
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.hardware.display.DisplayManager
import android.os.SystemClock
import android.util.Log
import android.util.Range
import android.util.Size
import android.view.Surface
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.camera2.interop.Camera2Interop
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import java.util.concurrent.Executor
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The back camera through CameraX. One output feeds the screen; a second one feeds the encoder directly and exists only
 * while a segment is recorded. CameraX has no recorder that writes to an encrypted file, hence the second output.
 *
 * There is never a third output, because Android guarantees none beside these two. What looks at the picture gets copies of the
 * output for the screen. Tests see each of them through [onCopy].
 */
class PhoneCamera(private val context: Context, private val onCopy: (PictureCopy) -> Unit = {}) : SegmentSource {
    private val main = CoroutineScope(Dispatchers.Main.immediate)
    private val pictures = MutableStateFlow<ScreenPicture?>(null)
    override val viewfinder: StateFlow<ScreenPicture?> = pictures.asStateFlow()

    @Volatile private var session: Session? = null

    private class Session(val settings: CaptureSettings) : LifecycleOwner {
        val registry = LifecycleRegistry(this)
        override val lifecycle: Lifecycle get() = registry
        val camera = CompletableDeferred<Pair<ProcessCameraProvider, Camera>?>()
        var opening: Job? = null
        var feed: ScreenFeed? = null
        var showing: Job? = null
    }

    override suspend fun open(settings: CaptureSettings, quality: QualityRules?, onLost: () -> Unit) {
        withContext(Dispatchers.Main) {
            end()
            val next = Session(settings)
            session = next
            next.opening = main.launch {
                try {
                    val provider = ProcessCameraProvider.awaitInstance(context)
                    val feed = quality?.takeIf { it.needsPicture }?.let { ScreenFeed.create(settings, it.sampleHz) }
                    next.feed = feed
                    val screen = Preview.Builder()
                        .setTargetRotation(settings.displayRotation)
                        .setTargetFrameRate(Range(settings.fps, settings.fps))
                        .apply { if (feed != null) setResolutionSelector(sameShape(settings)) }
                        .build()
                    if (feed == null) {
                        screen.setSurfaceProvider { pictures.value = ScreenPicture.Direct(it) }
                    } else {
                        next.showing = main.launch { feed.picture.collect { pictures.value = it } }
                        screen.setSurfaceProvider(DIRECT, feed::take)
                    }
                    val camera = provider.bindToLifecycle(next, CameraSelector.DEFAULT_BACK_CAMERA, screen)
                    camera.cameraInfo.cameraState.observe(next) { if (it.error != null) onLost() }
                    next.registry.currentState = Lifecycle.State.RESUMED
                    next.camera.complete(provider to camera)
                } catch (_: Exception) {
                    // CameraX throws several types when a phone has no usable camera; all mean the same here.
                    next.camera.complete(null)
                    onLost()
                }
            }
        }
    }

    override fun bytesPerSecond(settings: CaptureSettings): Long = EncoderFormats.bytesPerSecond(settings)

    override suspend fun close() = withContext(Dispatchers.Main) { end() }

    private suspend fun end() {
        val ending = session ?: return
        session = null
        ending.opening?.join()
        ending.showing?.cancel()
        pictures.value = null
        ending.camera.await()?.let { (provider, _) ->
            ending.registry.currentState = Lifecycle.State.DESTROYED
            provider.unbindAll()
        }
        ending.feed?.close()
    }

    override fun start(
        files: SegmentFiles,
        zeroUs: Long?,
        settings: CaptureSettings,
        quality: QualityRules?,
        listener: SegmentListener,
    ): SegmentSource.Running {
        val used = checkNotNull(session) { "The camera is closed" }
        val recorder = SegmentRecorder(context, settings, files, zeroUs, quality, listener)
        return Segment(used, recorder, quality?.let { LightMeter(it, listener) }, listener)
    }

    private inner class Segment(
        private val session: Session,
        private val recorder: SegmentRecorder,
        private val light: LightMeter?,
        private val listener: SegmentListener,
    ) : SegmentSource.Running {
        private val released = CompletableDeferred<Unit>()
        private var output: Preview? = null

        private val binding = main.launch {
            val (provider, _) = session.camera.await() ?: return@launch listener.failed(Interruption.CAMERA_UNAVAILABLE)
            try {
                val preview = encoderOutput(session.settings, recorder)
                preview.setSurfaceProvider(DIRECT) { provide(it) }
                provider.bindToLifecycle(session, CameraSelector.DEFAULT_BACK_CAMERA, preview)
                output = preview
                session.feed?.consumer = light?.let { { copy -> onCopy(copy); it.measure(copy) } }
            } catch (_: Exception) {
                listener.failed(Interruption.CAMERA_UNAVAILABLE)
            }
        }

        /**
         * The rotation is known a moment after the request, and always before the first frame may be written.
         *
         * A phone that cannot deliver both outputs makes CameraX lead them through one stream and the GPU, in another size.
         * That would change the recorded data, so such a video is not made.
         */
        private fun provide(request: SurfaceRequest) {
            var provided = false
            request.setTransformationInfoListener(DIRECT) { info ->
                if (!provided) {
                    provided = true
                    val asked = Size(session.settings.width, session.settings.height)
                    if (!info.hasCameraTransform() || request.resolution != asked) {
                        Log.w(TAG, "No direct video output: ${request.resolution} for $asked")
                        released.complete(Unit)
                        request.willNotProvideSurface()
                        listener.failed(Interruption.CAMERA_UNAVAILABLE)
                        return@setTransformationInfoListener
                    }
                    request.provideSurface(recorder.input(info.rotationDegrees), DIRECT) { released.complete(Unit) }
                }
            }
        }

        override suspend fun stop(): Long? {
            withContext(Dispatchers.Main) {
                binding.join()
                val provider = session.camera.await()?.first
                session.feed?.consumer = null
                val bound = output
                if (bound != null && provider != null) {
                    provider.unbind(bound)
                    // The encoder's surface may be closed only when the camera no longer draws on it.
                    withTimeoutOrNull(RELEASE_TIMEOUT_MS) { released.await() }
                }
            }
            return recorder.stop()
        }
    }

    /**
     * The same shape as the video, so that the copies show the same part of the scene, and no larger than what Android
     * guarantees beside a video: the display or 1080p. A larger one is accepted alone, but then keeps the encoder out.
     */
    private fun sameShape(settings: CaptureSettings): ResolutionSelector {
        val display = context.getSystemService(DisplayManager::class.java).displays.maxOf { it.mode.physicalWidth * it.mode.physicalHeight }
        val limit = minOf(display, FULL_HD)
        return ResolutionSelector.Builder().setResolutionFilter { sizes, _ ->
            sizes.filter { it.width.toLong() * settings.height == it.height.toLong() * settings.width && it.width * it.height <= limit }
                .sortedByDescending { it.width * it.height }
                .ifEmpty { sizes }
        }.build()
    }

    @OptIn(ExperimentalCamera2Interop::class)
    private fun encoderOutput(settings: CaptureSettings, recorder: SegmentRecorder): Preview {
        val builder = Preview.Builder()
            .setTargetRotation(settings.displayRotation)
            .setTargetFrameRate(Range(settings.fps, settings.fps))
            .setResolutionSelector(
                ResolutionSelector.Builder().setResolutionStrategy(
                    ResolutionStrategy(Size(settings.width, settings.height), ResolutionStrategy.FALLBACK_RULE_NONE),
                ).build(),
            )
        val results = object : CameraCaptureSession.CaptureCallback() {
            override fun onCaptureCompleted(session: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
                val sensorUs = (result[CaptureResult.SENSOR_TIMESTAMP] ?: return) / 1_000
                val exposureUs = (result[CaptureResult.SENSOR_EXPOSURE_TIME] ?: return) / 1_000
                recorder.exposure(settings.elapsedUs(sensorUs), exposureUs)
            }

            override fun onCaptureBufferLost(session: CameraCaptureSession, request: CaptureRequest, target: Surface, frameNumber: Long) =
                recorder.dropped(DropReason.OUT_OF_BUFFERS)

            override fun onCaptureFailed(session: CameraCaptureSession, request: CaptureRequest, failure: CaptureFailure) =
                recorder.dropped(DropReason.CAPTURE_FAILED)
        }
        // The newer interop function offers this callback only for a whole session, not for one output.
        @Suppress("DEPRECATION") Camera2Interop.Extender(builder).setSessionCaptureCallback(results)
        return builder.build()
    }

    private companion object {
        const val TAG = "egvox.camera"
        val DIRECT = Executor(Runnable::run)
        const val FULL_HD = 1920 * 1080
        const val RELEASE_TIMEOUT_MS = 2_000L
    }
}

/** The time of a frame on the clock that also counts sleep. The camera of some phones uses the one that does not. */
fun CaptureSettings.elapsedUs(sensorUs: Long): Long =
    if (clockAligned) sensorUs else sensorUs + (SystemClock.elapsedRealtimeNanos() - System.nanoTime()) / 1_000
