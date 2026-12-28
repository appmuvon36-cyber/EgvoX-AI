package ai.egvox.capture.core.task

/** Current readings of the phone, taken while the preparation screen is open. */
data class PhoneReadings(
    val cameraAllowed: Boolean,
    val microphoneAllowed: Boolean,
    val freeStorageBytes: Long,
    val batteryPercent: Int?,
    val thermalState: ThermalState?,
    /** Shown only as information. */
    val network: Network,
    /** The system's own warning, not a limit of this app. */
    val batteryLow: Boolean = false,
    val inCall: Boolean = false,
) {
    enum class Network { WIFI, CELLULAR, OTHER, NONE }
}

/**
 * FR-C-15. Only limits that the profile states can hold a recording back; everything else is information. The profile
 * is signed by the server, so the app adds no limit of its own.
 */
data class Preflight(
    val camera: Boolean,
    /** Null when the task records no audio. */
    val microphone: Boolean?,
    val storage: Item,
    val battery: Item,
    val temperature: Item,
    val mountingConfirmed: Boolean,
) {
    enum class Item { READY, BLOCKED, INFORMATION }

    val ready: Boolean
        get() = camera && microphone != false && mountingConfirmed &&
            listOf(storage, battery, temperature).none { it == Item.BLOCKED }

    companion object {
        fun evaluate(profile: CaptureProfile, phone: PhoneReadings, mountingConfirmed: Boolean): Preflight {
            val limits = profile.preflight
            return Preflight(
                camera = phone.cameraAllowed,
                microphone = phone.microphoneAllowed.takeIf { profile.video.audio == CaptureProfile.Audio.ON },
                storage = compare(limits.minFreeStorageBytes, phone.freeStorageBytes) { limit, value -> value >= limit },
                battery = compare(limits.minBatteryPercent, phone.batteryPercent) { limit, value -> value >= limit },
                temperature = compare(limits.maxThermalState, phone.thermalState) { limit, value -> value <= limit },
                mountingConfirmed = mountingConfirmed,
            )
        }

        /** A reading the phone cannot give does not meet a stated limit. */
        private fun <T : Any> compare(limit: T?, value: T?, meets: (T, T) -> Boolean): Item = when {
            limit == null -> Item.INFORMATION
            value != null && meets(limit, value) -> Item.READY
            else -> Item.BLOCKED
        }
    }
}
