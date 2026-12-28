package ai.egvox.capture.core.record

import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.CaptureProfile
import kotlinx.serialization.Serializable

/** How the camera and encoder are set for one recording. Every segment uses the same, because they share one file. */
@Serializable
data class CaptureSettings(
    /** As the sensor delivers it, before rotation. */
    val width: Int,
    val height: Int,
    val fps: Int,
    val codec: String,
    val audio: Boolean,
    val imu: Boolean,
    /** How the screen was turned at the start, as `Surface.ROTATION_*`. */
    val displayRotation: Int,
    /** False when the camera stamps its frames with a clock of its own. */
    val clockAligned: Boolean,
) {
    companion object {
        /**
         * The smallest format of this phone that meets the profile, in the first codec the profile prefers. Null when
         * there is none, which the phone check has already said.
         */
        fun choose(profile: CaptureProfile, hardware: CaptureHardware, displayRotation: Int): CaptureSettings? {
            val video = profile.video
            val long = maxOf(video.minWidth, video.minHeight)
            val short = minOf(video.minWidth, video.minHeight)
            val modes = hardware.modes(video.fps)
                .filter { maxOf(it.width, it.height) >= long && minOf(it.width, it.height) >= short }
            val mode = video.codec.firstNotNullOfOrNull { codec ->
                modes.filter { it.codec == codec.wire }.minByOrNull { it.width.toLong() * it.height }
            } ?: return null
            return CaptureSettings(
                mode.width, mode.height, video.fps, mode.codec, video.audio == CaptureProfile.Audio.ON, profile.sensors.imu,
                displayRotation, hardware.cameraClockAligned(),
            )
        }
    }
}
