package ai.egvox.capture.device

import ai.egvox.capture.core.device.VideoMode
import ai.egvox.capture.core.task.CaptureHardware
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaRecorder
import android.util.Size

/** Asks the back camera and the hardware encoders what they support. No camera is opened and no permission is needed. */
class PhoneHardware(private val context: Context) : CaptureHardware {

    override fun hasMotionSensors(): Boolean {
        val sensors = context.getSystemService(SensorManager::class.java)
        return sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null &&
            sensors.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null
    }

    override fun cameraSizes(): List<Pair<Int, Int>> = sizes().map { it.width to it.height }

    override fun modes(fps: Int): List<VideoMode> = modes(sizes(), listOf(fps))

    fun modes(among: Collection<Size>, rates: List<Int>): List<VideoMode> {
        val streams = backCameraStreams() ?: return emptyList()
        val supported = sizes().toSet()
        val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { it.isEncoder && it.isHardwareAccelerated }
        return buildList {
            for (size in among.filter { it in supported }) {
                val frameNanos = streams.getOutputMinFrameDuration(MediaRecorder::class.java, size)
                for (fps in rates.filter { frameNanos <= NANOS_PER_SECOND / it }) {
                    for ((codec, mime) in CODECS) {
                        if (encoders.any { it.supports(mime, size, fps) }) add(VideoMode(size.width, size.height, fps, codec))
                    }
                }
            }
        }
    }

    override fun cameraClockAligned(): Boolean = backCamera()?.get(CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE) ==
        CameraMetadata.SENSOR_INFO_TIMESTAMP_SOURCE_REALTIME

    private fun sizes(): List<Size> =
        backCameraStreams()?.getOutputSizes(MediaRecorder::class.java)?.toList().orEmpty()

    private fun backCameraStreams() = backCamera()?.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)

    private fun backCamera(): CameraCharacteristics? = try {
        val cameras = context.getSystemService(CameraManager::class.java)
        cameras.cameraIdList.map(cameras::getCameraCharacteristics)
            .firstOrNull { it[CameraCharacteristics.LENS_FACING] == CameraCharacteristics.LENS_FACING_BACK }
    } catch (_: CameraAccessException) {
        null
    }

    private fun MediaCodecInfo.supports(mime: String, size: Size, fps: Int): Boolean =
        mime in supportedTypes &&
            getCapabilitiesForType(mime).videoCapabilities?.areSizeAndRateSupported(size.width, size.height, fps.toDouble()) == true

    private companion object {
        const val NANOS_PER_SECOND = 1_000_000_000L
        val CODECS = mapOf("hevc" to MediaFormat.MIMETYPE_VIDEO_HEVC, "h264" to MediaFormat.MIMETYPE_VIDEO_AVC)
    }
}
