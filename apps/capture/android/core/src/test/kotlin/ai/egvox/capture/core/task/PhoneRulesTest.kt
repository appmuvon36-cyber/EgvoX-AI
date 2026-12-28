package ai.egvox.capture.core.task

import ai.egvox.capture.core.device.VideoMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PhoneRulesTest {
    private val profile = CaptureProfile.parse(BundleFixture.profile)

    private class Phone(
        private val modes: List<VideoMode>,
        private val sizes: List<Pair<Int, Int>> = modes.map { it.width to it.height },
        private val motion: Boolean = true,
    ) : CaptureHardware {
        override fun modes(fps: Int) = modes.filter { it.fps == fps }
        override fun cameraSizes() = sizes
        override fun cameraClockAligned() = true
        override fun hasMotionSensors() = motion
    }

    private val good = Phone(listOf(VideoMode(1920, 1080, 30, "h264")))

    @Test
    fun `each requirement is judged on its own`() {
        assertTrue(PhoneCheck.run(profile, good).passed)
        assertNull(PhoneCheck.run(profile, good).motionSensor)

        assertFalse(PhoneCheck.run(profile, Phone(listOf(VideoMode(1280, 720, 30, "h264")))).resolution)

        val slow = PhoneCheck.run(profile, Phone(listOf(VideoMode(3840, 2160, 24, "hevc"))))
        assertTrue(slow.resolution)
        assertFalse(slow.frameRate)

        val hevcOnly = profile.copy(video = profile.video.copy(codec = listOf(CaptureProfile.Codec.HEVC)))
        val format = PhoneCheck.run(hevcOnly, good)
        assertTrue(format.frameRate)
        assertFalse(format.format)
        val movOnly = profile.copy(video = profile.video.copy(container = listOf(CaptureProfile.Container.MOV)))
        assertFalse(PhoneCheck.run(movOnly, good).format)

        val imu = profile.copy(sensors = CaptureProfile.Sensors(imu = true))
        assertFalse(PhoneCheck.run(imu, Phone(listOf(VideoMode(1920, 1080, 30, "h264")), motion = false)).passed)
    }

    @Test
    fun `portrait profiles compare edges, because sensors report landscape sizes`() {
        val portrait = profile.copy(
            video = profile.video.copy(minWidth = 1080, minHeight = 1920, orientation = CaptureProfile.Orientation.PORTRAIT),
        )
        assertTrue(PhoneCheck.run(portrait, good).passed)
    }

    private val phone = PhoneReadings(
        cameraAllowed = true, microphoneAllowed = false, freeStorageBytes = 10, batteryPercent = 1,
        thermalState = ThermalState.CRITICAL, network = PhoneReadings.Network.NONE,
    )

    @Test
    fun `a limit that the profile leaves out never holds a recording back`() {
        val preflight = Preflight.evaluate(profile, phone, mountingConfirmed = true)
        assertEquals(Preflight.Item.INFORMATION, preflight.storage)
        assertEquals(Preflight.Item.INFORMATION, preflight.battery)
        assertEquals(Preflight.Item.INFORMATION, preflight.temperature)
        assertNull(preflight.microphone)
        assertTrue(preflight.ready)
        assertFalse(Preflight.evaluate(profile, phone, mountingConfirmed = false).ready)
    }

    @Test
    fun `stated limits block, also when the phone gives no reading`() {
        val limited = profile.copy(
            video = profile.video.copy(audio = CaptureProfile.Audio.ON),
            preflight = CaptureProfile.Preflight(minFreeStorageBytes = 10, minBatteryPercent = 2, maxThermalState = ThermalState.FAIR),
        )
        val preflight = Preflight.evaluate(limited, phone, mountingConfirmed = true)
        assertEquals(false, preflight.microphone)
        assertEquals(Preflight.Item.READY, preflight.storage)
        assertEquals(Preflight.Item.BLOCKED, preflight.battery)
        assertEquals(Preflight.Item.BLOCKED, preflight.temperature)
        assertFalse(preflight.ready)
        val unknown = Preflight.evaluate(limited, phone.copy(batteryPercent = null, thermalState = null), true)
        assertEquals(Preflight.Item.BLOCKED, unknown.battery)
        assertEquals(Preflight.Item.BLOCKED, unknown.temperature)
    }
}
