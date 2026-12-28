package ai.egvox.capture.core.device

import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import ai.egvox.capture.core.net.wireJson
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class DeviceInput(
    @SerialName("install_id") val installId: String,
    val platform: String,
    val model: String,
    @SerialName("os_version") val osVersion: String,
    @SerialName("app_version") val appVersion: String,
    val capabilities: DeviceCapabilities,
)

@Serializable
data class DeviceCapabilities(
    @SerialName("video_modes") val videoModes: List<VideoMode>,
    val imu: Boolean,
    val accelerators: List<String>,
)

@Serializable
data class VideoMode(val width: Int, val height: Int, val fps: Int, val codec: String)

@Serializable
data class Device(
    val id: String,
    @SerialName("install_id") val installId: String,
    val model: String,
    @SerialName("last_seen_at") val lastSeenAt: String,
    @SerialName("revoked_at") val revokedAt: String? = null,
    @SerialName("phone_model") val phone: PhoneMatch = PhoneMatch.NotSent,
) {
    /** The name that people know, or what the phone calls itself. */
    val name: String get() = (phone as? PhoneMatch.Listed)?.model?.fullName ?: model
}

/** Contract: `packages/api-contracts/capture/openapi-c2-c5.draft.yaml`, `/capture/devices`. */
class DeviceApi(private val api: ApiClient) {
    suspend fun register(input: DeviceInput): Device = api.call(
        HttpMethod.POST,
        "capture/devices",
        Device.serializer(),
        body = wireJson.encodeToJsonElement(DeviceInput.serializer(), input),
    )

    /** Active devices of the signed-in person, across all pages. */
    suspend fun listActive(): List<Device> {
        val devices = mutableListOf<Device>()
        val seen = mutableSetOf<String>()
        var cursor: String? = null
        do {
            val query = cursor?.let { mapOf("cursor" to it) }.orEmpty()
            val page = api.call(HttpMethod.GET, "capture/devices", DevicePage.serializer(), query = query)
            devices += page.items.filter { it.revokedAt == null }
            cursor = page.nextCursor
        } while (cursor != null && seen.add(cursor))
        return devices
    }

    suspend fun revoke(id: String) {
        api.call(HttpMethod.DELETE, "capture/devices/$id", kotlinx.serialization.serializer<Unit>())
    }

    /** Recommended phones of both platforms, in the order of the server. */
    suspend fun recommendedPhones(): List<PhoneModel> = api.call(HttpMethod.GET, "capture/phone-models", PhoneList.serializer()).items

    @Serializable
    private data class PhoneList(val items: List<PhoneModel>)

    @Serializable
    private data class DevicePage(val items: List<Device>, @SerialName("next_cursor") val nextCursor: String? = null)
}
