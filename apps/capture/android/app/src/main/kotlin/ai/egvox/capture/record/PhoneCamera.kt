package ai.egvox.capture.record

import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.SidecarLine.DropReason
import android.content.Context
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.os.SystemClock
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
 */
class PhoneCamera(private val context: Context) : SegmentSource {
    private val main = CoroutineScope(Dispatchers.Main.immediate)
    private val surfaces = MutableStateFlow<SurfaceRequest?>(null)
    override val viewfinder: StateFlow<SurfaceRequest?> = surfaces.asStateFlow()

    @Volatile private var session: Session? = null

    private class Session(val settings: CaptureSettings) : LifecycleOwner {
        val registry = LifecycleRegistry(this)
        override val lifecycle: Lifecycle get() = registry
        val camera = CompletableDeferred<Pair<ProcessCameraProvider, Camera>?>()
        var opening: Job? = null
    }

    override suspend fun open(settings: CaptureSettings, onLost: () -> Unit) {
        withContext(Dispatchers.Main) {
            end()
            val next = Session(settings)
            session = next
            next.opening = main.launch {
                try {
                    val provider = ProcessCameraProvider.awaitInstance(context)
                    val screen = Preview.Builder()
                        .setTargetRotation(settings.displayRotation)
                        .setTargetFrameRate(Range(settings.fps, settings.fps))
                        .build()
                    screen.setSurfaceProvider { surfaces.value = it }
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

    override suspend fun close() = withContext(Dispatchers.Main) { end() }

    private suspend fun end() {
        val ending = session ?: return
        session = null
        surfaces.value = null
        ending.opening?.join()
        ending.camera.await()?.let { (provider, _) ->
            ending.registry.currentState = Lifecycle.State.DESTROYED
            provider.unbindAll()
        }
    }

    override fun start(
        files: SegmentFiles,
        zeroUs: Long?,
        settings: CaptureSettings,
        listener: SegmentListener,
    ): SegmentSource.Running {
        val used = checkNotNull(session) { "The camera is closed" }
        val recorder = SegmentRecorder(context, settings, files, zeroUs, listener)
        return Segment(used, recorder, listener)
    }

    private inner class Segment(
        private val session: Session,
        private val recorder: SegmentRecorder,
        listener: SegmentListener,
    ) : SegmentSource.Running {
        private val released = CompletableDeferred<Unit>()
        private var output: Preview? = null

        private val binding = main.launch {
            val (provider, _) = session.camera.await() ?: return@launch listener.failed(Interruption.CAMERA_UNAVAILABLE)
            try {
                val preview = encoderOutput(session.settings, recorder)
                preview.setSurfaceProvider(DIRECT) { provide(it) }
                output = preview
                provider.bindToLifecycle(session, CameraSelector.DEFAULT_BACK_CAMERA, preview)
            } catch (_: Exception) {
                output = null
                listener.failed(Interruption.CAMERA_UNAVAILABLE)
            }
        }

        /** The rotation is known a moment after the request, and always before the first frame may be written. */
        private fun provide(request: SurfaceRequest) {
            var provided = false
            request.setTransformationInfoListener(DIRECT) { info ->
                if (!provided) {
                    provided = true
                    request.provideSurface(recorder.input(info.rotationDegrees), DIRECT) { released.complete(Unit) }
                }
            }
        }

        override suspend fun stop(): Long? {
            withContext(Dispatchers.Main) {
                binding.join()
                val preview = output
                val provider = session.camera.await()?.first
                if (preview != null && provider != null) {
                    provider.unbind(preview)
                    // The encoder's surface may be closed only when the camera no longer draws on it.
                    withTimeoutOrNull(RELEASE_TIMEOUT_MS) { released.await() }
                }
            }
            return recorder.stop()
        }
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
                val sleptUs = if (settings.clockAligned) 0 else (SystemClock.elapsedRealtimeNanos() - System.nanoTime()) / 1_000
                recorder.exposure(sensorUs + sleptUs, exposureUs)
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
        val DIRECT = Executor(Runnable::run)
        const val RELEASE_TIMEOUT_MS = 2_000L
    }
}
