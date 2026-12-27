package ai.egvox.capture.device

import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.VideoMode
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaRecorder
import android.os.Build
import android.util.Size

/** What this phone reports about itself. The server treats all of it as untrusted. */
class DeviceDescription(private val context: Context, private val appVersion: String) {

    fun describe(installId: String) = DeviceInput(
        installId = installId,
        platform = "android",
        model = "${Build.MANUFACTURER} ${Build.MODEL}".trim().take(120).ifEmpty { "unknown" },
        osVersion = Build.VERSION.RELEASE.take(40).ifEmpty { "unknown" },
        appVersion = appVersion.take(40),
        capabilities = DeviceCapabilities(videoModes(), hasImu(), accelerators = emptyList()),
    )

    private fun hasImu(): Boolean {
        val sensors = context.getSystemService(SensorManager::class.java)
        return sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null &&
            sensors.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null
    }

    /** Modes that both the back camera can deliver and a hardware encoder can keep up with. No camera is opened. */
    private fun videoModes(): List<VideoMode> {
        val streams = backCameraStreams() ?: return emptyList()
        val sizes = streams.getOutputSizes(MediaRecorder::class.java)?.toSet().orEmpty()
        val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder && it.isHardwareAccelerated }
        return buildList {
            for (size in CANDIDATE_SIZES.filter { it in sizes }) {
                val frameNanos = streams.getOutputMinFrameDuration(MediaRecorder::class.java, size)
                for (fps in CANDIDATE_FPS.filter { frameNanos <= NANOS_PER_SECOND / it }) {
                    for ((codec, mime) in CODECS) {
                        if (encoders.any { it.supports(mime, size, fps) }) add(VideoMode(size.width, size.height, fps, codec))
                    }
                }
            }
        }
    }

    private fun backCameraStreams() = try {
        val cameras = context.getSystemService(CameraManager::class.java)
        cameras.cameraIdList.map(cameras::getCameraCharacteristics)
            .firstOrNull { it[CameraCharacteristics.LENS_FACING] == CameraCharacteristics.LENS_FACING_BACK }
            ?.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
    } catch (_: CameraAccessException) {
        null
    }

    private fun MediaCodecInfo.supports(mime: String, size: Size, fps: Int): Boolean =
        mime in supportedTypes &&
            getCapabilitiesForType(mime).videoCapabilities?.areSizeAndRateSupported(size.width, size.height, fps.toDouble()) == true

    private companion object {
        const val NANOS_PER_SECOND = 1_000_000_000L
        val CANDIDATE_SIZES = listOf(Size(1280, 720), Size(1920, 1080), Size(3840, 2160))
        val CANDIDATE_FPS = listOf(30, 60)
        val CODECS = mapOf("hevc" to MediaFormat.MIMETYPE_VIDEO_HEVC, "h264" to MediaFormat.MIMETYPE_VIDEO_AVC)
    }
}
