package ai.egvox.capture.core.task

import ai.egvox.capture.core.device.VideoMode

/** What this phone can record, asked for exactly the format a profile needs. */
interface CaptureHardware {
    /** Every size, at [fps], that both the back camera and a hardware encoder support. */
    fun modes(fps: Int): List<VideoMode>

    /** Sizes the back camera can record at any frame rate, whatever the encoder. */
    fun cameraSizes(): List<Pair<Int, Int>>
    fun hasMotionSensors(): Boolean

    /** Whether the back camera stamps its frames with the clock that also counts sleep. */
    fun cameraClockAligned(): Boolean
}

/** FR-C-14: one result per requirement. A null [motionSensor] means that the profile does not ask for it. */
data class PhoneCheck(val resolution: Boolean, val frameRate: Boolean, val format: Boolean, val motionSensor: Boolean?) {
    val passed: Boolean get() = resolution && frameRate && format && motionSensor != false

    companion object {
        fun run(profile: CaptureProfile, hardware: CaptureHardware): PhoneCheck {
            val video = profile.video
            // Sensors report sizes in landscape whichever way the phone is held, so edges are compared, not axes.
            val long = maxOf(video.minWidth, video.minHeight)
            val short = minOf(video.minWidth, video.minHeight)
            fun fits(width: Int, height: Int) = maxOf(width, height) >= long && minOf(width, height) >= short
            val modes = hardware.modes(video.fps).filter { fits(it.width, it.height) }
            return PhoneCheck(
                resolution = hardware.cameraSizes().any { (width, height) -> fits(width, height) },
                frameRate = modes.isNotEmpty(),
                // Android's recorder writes MP4 only.
                format = CaptureProfile.Container.MP4 in video.container &&
                    modes.any { mode -> video.codec.any { it.wire == mode.codec } },
                motionSensor = hardware.hasMotionSensors().takeIf { profile.sensors.imu },
            )
        }
    }
}
