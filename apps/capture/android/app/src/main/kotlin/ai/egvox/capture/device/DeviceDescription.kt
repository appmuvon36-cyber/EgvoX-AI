package ai.egvox.capture.device

import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import android.os.Build
import android.util.Size

/** What this phone reports about itself. The server treats all of it as untrusted. */
class DeviceDescription(private val hardware: PhoneHardware, private val appVersion: String) {

    fun describe(installId: String) = DeviceInput(
        installId = installId,
        platform = "android",
        model = "${Build.MANUFACTURER} ${Build.MODEL}".trim().take(120).ifEmpty { "unknown" },
        osVersion = Build.VERSION.RELEASE.take(40).ifEmpty { "unknown" },
        appVersion = appVersion.take(40),
        capabilities = DeviceCapabilities(
            hardware.modes(CANDIDATE_SIZES, CANDIDATE_FPS), hardware.hasMotionSensors(), accelerators = emptyList(),
        ),
    )

    private companion object {
        val CANDIDATE_SIZES = listOf(Size(1280, 720), Size(1920, 1080), Size(3840, 2160))
        val CANDIDATE_FPS = listOf(30, 60)
    }
}
