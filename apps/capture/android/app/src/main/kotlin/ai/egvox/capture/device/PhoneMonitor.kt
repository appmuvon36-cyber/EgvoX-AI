package ai.egvox.capture.device

import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.ThermalState
import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.PowerManager

/** Current readings for the preparation checklist. Nothing here is stored or sent. */
class PhoneMonitor(private val context: Context) {

    // Space that is free now. Recording must not count on the system clearing other apps' caches.
    @SuppressLint("UsableSpace")
    fun read() = PhoneReadings(
        cameraAllowed = allowed(Manifest.permission.CAMERA),
        microphoneAllowed = allowed(Manifest.permission.RECORD_AUDIO),
        freeStorageBytes = context.filesDir.usableSpace,
        batteryPercent = context.getSystemService(BatteryManager::class.java)
            .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 },
        thermalState = thermalState(context.getSystemService(PowerManager::class.java).currentThermalStatus),
        network = network(),
        batteryLow = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?.getBooleanExtra(BatteryManager.EXTRA_BATTERY_LOW, false) == true,
        inCall = context.getSystemService(AudioManager::class.java).mode in CALL_MODES,
    )

    private fun allowed(permission: String) = context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun network(): PhoneReadings.Network {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val active = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
        return when {
            active == null -> PhoneReadings.Network.NONE
            active.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> PhoneReadings.Network.WIFI
            active.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> PhoneReadings.Network.CELLULAR
            else -> PhoneReadings.Network.OTHER
        }
    }

    companion object {
        private val CALL_MODES = setOf(AudioManager.MODE_RINGTONE, AudioManager.MODE_IN_CALL, AudioManager.MODE_IN_COMMUNICATION)

        /**
         * Android has seven levels and the contract four. Up to MODERATE Android promises that the experience is not
         * largely affected; from SEVERE it is, and from CRITICAL the system starts to switch things off.
         */
        fun thermalState(status: Int): ThermalState? = when (status) {
            PowerManager.THERMAL_STATUS_NONE -> ThermalState.NOMINAL
            PowerManager.THERMAL_STATUS_LIGHT, PowerManager.THERMAL_STATUS_MODERATE -> ThermalState.FAIR
            PowerManager.THERMAL_STATUS_SEVERE -> ThermalState.SERIOUS
            PowerManager.THERMAL_STATUS_CRITICAL, PowerManager.THERMAL_STATUS_EMERGENCY,
            PowerManager.THERMAL_STATUS_SHUTDOWN,
            -> ThermalState.CRITICAL
            else -> null
        }
    }
}
