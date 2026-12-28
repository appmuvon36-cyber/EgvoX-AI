package ai.egvox.capture.record

import ai.egvox.capture.core.record.CaptureSettings
import android.media.CamcorderProfile
import android.media.MediaCodecInfo
import android.media.MediaFormat
import kotlin.math.abs

object EncoderFormats {
    const val AUDIO_RATE = 48_000
    private const val AUDIO_BIT_RATE = 128_000

    /** Only for phones that publish no recording profile at all. */
    private const val FALLBACK_BITS_PER_PIXEL = 0.1

    fun mime(codec: String): String = if (codec == "hevc") MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC

    fun video(settings: CaptureSettings, encoder: MediaCodecInfo): MediaFormat {
        val mime = mime(settings.codec)
        val limits = encoder.getCapabilitiesForType(mime).videoCapabilities!!.bitrateRange
        return MediaFormat.createVideoFormat(mime, settings.width, settings.height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, limits.clamp(bitRate(settings)))
            setInteger(MediaFormat.KEY_FRAME_RATE, settings.fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            // The file format cannot store frames out of order.
            setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
        }
    }

    fun audio(): MediaFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, AUDIO_RATE, 1).apply {
        setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BIT_RATE)
    }

    /** What the phone maker chose for its own camera at the nearest size, scaled to this size and frame rate. */
    @Suppress("DEPRECATION") // The replacement needs a camera ID and does not exist before API 31.
    fun bitRate(settings: CaptureSettings): Int {
        val pixels = settings.width.toLong() * settings.height
        val nearest = QUALITIES.filter { CamcorderProfile.hasProfile(it) }.map { CamcorderProfile.get(it) }
            .filter { it.videoFrameRate > 0 && it.videoBitRate > 0 }
            .minByOrNull { abs(it.videoFrameWidth.toLong() * it.videoFrameHeight - pixels) }
        val bitsPerPixel = nearest?.let {
            it.videoBitRate / (it.videoFrameWidth.toDouble() * it.videoFrameHeight * it.videoFrameRate)
        } ?: FALLBACK_BITS_PER_PIXEL
        return (bitsPerPixel * pixels * settings.fps).toInt()
    }

    fun bytesPerSecond(settings: CaptureSettings): Long =
        (bitRate(settings).toLong() + if (settings.audio) AUDIO_BIT_RATE else 0) / 8

    private val QUALITIES = listOf(
        CamcorderProfile.QUALITY_480P, CamcorderProfile.QUALITY_720P, CamcorderProfile.QUALITY_1080P, CamcorderProfile.QUALITY_2160P,
    )
}
