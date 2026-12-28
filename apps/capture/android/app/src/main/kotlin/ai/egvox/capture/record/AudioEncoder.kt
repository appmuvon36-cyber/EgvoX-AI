package ai.egvox.capture.record

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import java.io.IOException
import java.nio.ByteBuffer

/**
 * The microphone as AAC, used only when the profile asks for sound. Reading waits for the microphone, so it has its own
 * thread; the callbacks run on [handler], which is also the only caller.
 */
class AudioEncoder(
    private val handler: Handler,
    private val onFormat: (MediaFormat) -> Unit,
    private val onSample: (data: ByteBuffer, elapsedUs: Long) -> Unit,
    private val onError: (Exception) -> Unit,
) {
    private val thread = HandlerThread("microphone").apply { start() }
    private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)

    // The preparation screen asks for the microphone before this class is ever created.
    @SuppressLint("MissingPermission")
    private val microphone = AudioRecord.Builder()
        .setAudioSource(MediaRecorder.AudioSource.CAMCORDER)
        .setAudioFormat(
            AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(EncoderFormats.AUDIO_RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO).build(),
        )
        .setBufferSizeInBytes(BUFFER_BYTES)
        .build()

    private var framesRead = 0L
    @Volatile private var stopping = false
    private var released = false

    init {
        codec.setCallback(Callback(), Handler(thread.looper))
        codec.configure(EncoderFormats.audio(), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        microphone.startRecording()
        codec.start()
    }

    fun stop() {
        stopping = true
    }

    fun release() {
        if (released) return
        released = true
        stopping = true
        thread.quitSafely()
        thread.join()
        try { codec.stop() } catch (_: IllegalStateException) { }
        codec.release()
        microphone.release()
    }

    private inner class Callback : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
            if (stopping) return
            val buffer = codec.getInputBuffer(index)!!
            val size = minOf(buffer.capacity(), READ_BYTES)
            val count = microphone.read(buffer, size)
            if (count < 0) {
                stopping = true
                handler.post { onError(IOException("The microphone stopped: $count")) }
                return
            }
            val timeUs = captureTimeUs(framesRead)
            framesRead += count / 2
            codec.queueInputBuffer(index, 0, count, timeUs, 0)
        }

        override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                val data = codec.getOutputBuffer(index)!!
                val copy = ByteBuffer.allocateDirect(info.size).put(data).apply { flip() }
                val timeUs = info.presentationTimeUs
                handler.post { onSample(copy, timeUs) }
            }
            codec.releaseOutputBuffer(index, false)
        }

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
            handler.post { onFormat(format) }
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
            handler.post { onError(e) }
        }
    }

    /** When the sample at [frame] was in the air, on the clock that also counts sleep. */
    private fun captureTimeUs(frame: Long): Long {
        val anchor = AudioTimestamp()
        val known = microphone.getTimestamp(anchor, AudioTimestamp.TIMEBASE_BOOTTIME) == AudioRecord.SUCCESS
        return if (known) {
            anchor.nanoTime / 1_000 + (frame - anchor.framePosition) * 1_000_000 / EncoderFormats.AUDIO_RATE
        } else {
            SystemClock.elapsedRealtimeNanos() / 1_000
        }
    }

    private companion object {
        /** About 20 ms per read, so the shared thread is never held for long. */
        const val READ_BYTES = 2 * 960
        const val BUFFER_BYTES = 2 * 48_000
    }
}
