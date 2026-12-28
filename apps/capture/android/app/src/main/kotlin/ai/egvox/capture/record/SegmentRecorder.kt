package ai.egvox.capture.record

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.model.FrameSampler
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.model.QualityResult
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.model.TurningWindow
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.ExposureMatcher
import ai.egvox.capture.core.record.FrameTimebase
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.SidecarLine
import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.system.ErrnoException
import android.system.OsConstants
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.util.MediaFormatUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.container.Mp4OrientationData
import androidx.media3.muxer.BufferInfo
import androidx.media3.muxer.FragmentedMp4Muxer
import androidx.media3.muxer.MuxerException
import java.io.IOException
import java.nio.ByteBuffer
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/**
 * One stretch of video from the encoder's input surface to an encrypted file. The file is written front to back in
 * fragments of about a second, so a phone that dies loses that much and no more.
 *
 * Everything runs on one thread of its own.
 */
@OptIn(UnstableApi::class)
class SegmentRecorder(
    context: Context,
    private val settings: CaptureSettings,
    private val files: SegmentFiles,
    private val zeroUs: Long?,
    quality: QualityRules?,
    private val listener: SegmentListener,
) {
    private val thread = HandlerThread("segment").apply { start() }
    private val handler = Handler(thread.looper)
    private val finished = CompletableDeferred<Long?>()

    private val video = MediaCodec.createEncoderByType(EncoderFormats.mime(settings.codec))
    private val audio = if (settings.audio) AudioEncoder(handler, ::audioFormat, ::audioSample, ::fail) else null
    private val turning = quality?.unstable?.let(::TurningWindow)
    private val sampler = FrameSampler(quality?.sampleHz ?: 1)
    private val motion = if (settings.imu) {
        MotionRecorder(context, handler, turned = { at, x, y, z -> turning?.add(at, x, y, z) }) { measure(it) }
    } else {
        null
    }
    private val measurements = files.measurements?.let { StagedFile.Writer(it.outputStream(), files.key) }
    private val frameUs = 1_000_000L / settings.fps
    private val matcher = ExposureMatcher(frameUs) { measure(it) }

    private val surface: Surface
    private var muxer: FragmentedMp4Muxer? = null
    private var stored: StagedFile.Writer? = null
    private var storedBytes = 0L
    private var rotationDegrees = 0
    private var videoTrack: MediaFormat? = null
    private var audioTrack: MediaFormat? = null
    private var videoTrackId = -1
    private var audioTrackId = -1

    /** Samples that arrive before the format of every track is known. */
    private val waiting = mutableListOf<Sample>()

    private var timebase: FrameTimebase? = null
    private var firstFrameUs = 0L
    private var lastPtsUs = -1L
    private var lastKeyFrameUs = 0L
    private var keyFrameWanted = false
    private var frames = 0
    private var bytes = 0L
    private var failed = false
    private var closed = false

    private class Sample(val audio: Boolean, val data: ByteBuffer, val info: BufferInfo)

    init {
        try {
            video.setCallback(VideoOutput(), handler)
            video.configure(EncoderFormats.video(settings, video.codecInfo), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            surface = video.createInputSurface()
            video.start()
        } catch (e: Exception) {
            video.release()
            measurements?.close()
            thread.quit()
            throw e
        }
    }

    /** Where the camera draws. [rotationDegrees] turns the picture upright when it is played. */
    fun input(rotationDegrees: Int): Surface {
        handler.post { this.rotationDegrees = rotationDegrees }
        return surface
    }

    /** Exposure of one captured frame, with its time on the clock that also counts sleep. */
    fun exposure(elapsedUs: Long, exposureUs: Long) = handler.post {
        if (frames > 0) matcher.exposure(elapsedUs - zero(), exposureUs)
    }

    fun dropped(reason: SidecarLine.DropReason) {
        val at = SystemClock.elapsedRealtimeNanos() / 1_000
        handler.post { if (frames > 0) measure(SidecarLine.Drop(at - zero(), 1, reason)) }
    }

    /** Ends the video and closes both files. The camera may already be gone. Null when writing failed. */
    suspend fun stop(): Long? {
        handler.post { if (failed) close() else endInput() }
        return withTimeoutOrNull(STOP_TIMEOUT_MS) { finished.await() } ?: run {
            handler.post { close() }
            finished.await()
        }
    }

    private fun zero() = zeroUs ?: firstFrameUs

    private fun endInput() {
        try {
            audio?.stop()
            video.signalEndOfInputStream()
        } catch (_: IllegalStateException) {
            close()
        }
    }

    private inner class VideoOutput : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) = Unit

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
            videoTrack = format
            openMuxer()
        }

        override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
            if (closed) return
            try {
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && !config && !failed) frame(codec.getOutputBuffer(index)!!, info)
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) close()
            } catch (e: Exception) {
                fail(e)
            }
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) = fail(e)
    }

    private fun frame(data: ByteBuffer, info: MediaCodec.BufferInfo) {
        val base = timebase ?: FrameTimebase.detect(
            info.presentationTimeUs, SystemClock.elapsedRealtimeNanos() / 1_000, System.nanoTime() / 1_000,
        ).also { timebase = it }
        val timeUs = base.toElapsedUs(info.presentationTimeUs)
        if (frames == 0) {
            firstFrameUs = timeUs
            motion?.start(zero())
            listener.started(timeUs)
        }
        val ptsUs = timeUs - firstFrameUs
        if (ptsUs <= lastPtsUs) return
        lastPtsUs = ptsUs
        wantKeyFrame(info.keyFrame(), ptsUs)
        write(Sample(false, data, BufferInfo(ptsUs, info.size, if (info.keyFrame()) BUFFER_KEY_FRAME else 0)))
        matcher.frame(SidecarLine.Frame(frames++, timeUs - zero(), ptsUs, null))
        listener.progress(durationMs(), bytes)
        if (turning != null && sampler.take(timeUs)) {
            listener.checked(QualityResult(QualityCheck.CAMERA_UNSTABLE, turning.unstable(timeUs - zero()), timeUs))
        }
    }

    /**
     * A fragment can only end at a key frame. Some encoders count frames instead of time, so on a slow camera the next key
     * frame would be late, and with it the moment from which the video outlives the app.
     */
    private fun wantKeyFrame(isKeyFrame: Boolean, ptsUs: Long) {
        if (isKeyFrame) {
            lastKeyFrameUs = ptsUs
            keyFrameWanted = false
        } else if (!keyFrameWanted && ptsUs - lastKeyFrameUs >= FRAGMENT_MS * 1_000) {
            keyFrameWanted = true
            video.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) })
        }
    }

    private fun MediaCodec.BufferInfo.keyFrame() = flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0

    private fun durationMs() = if (frames == 0) 0 else (lastPtsUs + frameUs) / 1_000

    private fun audioFormat(format: MediaFormat) {
        audioTrack = format
        openMuxer()
    }

    private fun audioSample(data: ByteBuffer, elapsedUs: Long) {
        if (closed || failed || frames == 0 || elapsedUs < firstFrameUs) return
        write(Sample(true, data, BufferInfo(elapsedUs - firstFrameUs, data.remaining(), BUFFER_KEY_FRAME)))
    }

    private fun openMuxer() {
        val videoFormat = videoTrack ?: return
        if (muxer != null || audio != null && audioTrack == null) return
        try {
            val target = StagedFile.Writer(files.video.outputStream(), files.key)
            stored = target
            val opened = FragmentedMp4Muxer.Builder(target)
                .setFragmentDurationMs(FRAGMENT_MS)
                .build()
            muxer = opened
            opened.addMetadataEntry(Mp4OrientationData(rotationDegrees))
            videoTrackId = opened.addTrack(MediaFormatUtil.createFormatFromMediaFormat(videoFormat))
            audioTrack?.let { audioTrackId = opened.addTrack(MediaFormatUtil.createFormatFromMediaFormat(it)) }
            waiting.forEach(::write)
            waiting.clear()
        } catch (e: Exception) {
            fail(e)
        }
    }

    private fun write(sample: Sample) {
        val open = muxer
        if (open != null) {
            bytes += sample.info.size + SAMPLE_OVERHEAD
            open.writeSampleData(if (sample.audio) audioTrackId else videoTrackId, sample.data, sample.info)
            keep()
        } else {
            val copy = ByteBuffer.allocateDirect(sample.data.remaining()).put(sample.data).apply { flip() }
            waiting += Sample(sample.audio, copy, sample.info)
        }
    }

    /** The muxer writes a whole fragment at once. From then on it must outlive the app, however few bytes it has. */
    private fun keep() {
        val target = stored ?: return
        if (target.size == storedBytes) return
        target.flush()
        measurements?.flush()
        storedBytes = target.size
    }

    private fun measure(line: SidecarLine) {
        if (closed || failed) return
        try {
            measurements?.write(ByteBuffer.wrap(SidecarLine.encode(line).toByteArray()))
        } catch (e: IOException) {
            fail(e)
        }
    }

    private fun fail(cause: Exception) {
        if (failed || closed) return
        failed = true
        listener.failed(if (cause.isStorageFull()) Interruption.STORAGE_FULL else null)
    }

    private fun close() {
        if (closed) return
        motion?.stop()
        matcher.close()
        closed = true
        audio?.release()
        // A full storage cannot take the end of the files. They stay readable up to the last whole part.
        try { muxer?.close() } catch (_: MuxerException) { failed = true }
        try { measurements?.close() } catch (_: IOException) { failed = true }
        try { video.stop() } catch (_: IllegalStateException) { }
        video.release()
        surface.release()
        finished.complete(if (failed) null else if (muxer == null) 0 else durationMs())
        thread.quitSafely()
    }

    companion object {
        private const val FRAGMENT_MS = 1_000L
        /** More than the container needs for one sample, so that its other parts are covered too. */
        private const val SAMPLE_OVERHEAD = 32
        private const val STOP_TIMEOUT_MS = 3_000L
        private const val BUFFER_KEY_FRAME = androidx.media3.common.C.BUFFER_FLAG_KEY_FRAME

        private fun Throwable.isStorageFull(): Boolean =
            generateSequence(this) { it.cause }.any { it is ErrnoException && it.errno == OsConstants.ENOSPC }
    }
}
