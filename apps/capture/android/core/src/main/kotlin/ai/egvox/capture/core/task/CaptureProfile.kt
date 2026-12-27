package ai.egvox.capture.core.task

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/**
 * The published Capture Profile (`capture-profile.published.schema.json`). It is parsed strictly: an unknown field, a
 * missing field or an undecided audio policy makes the whole profile unusable instead of being filled with a default.
 */
@Serializable
data class CaptureProfile(
    @SerialName("schema_version") val schemaVersion: String,
    @SerialName("artifact_type") val artifactType: String,
    @SerialName("profile_version_id") val versionId: String,
    @SerialName("profile_key") val key: String,
    val version: Int,
    val video: Video,
    val sensors: Sensors,
    val mounting: List<Mounting>,
    val preflight: Preflight,
    val detection: Detection,
    val guidance: Guidance,
    val upload: Upload,
) {
    @Serializable
    data class Video(
        @SerialName("min_width") val minWidth: Int,
        @SerialName("min_height") val minHeight: Int,
        val orientation: Orientation,
        val fps: Int,
        val codec: List<Codec>,
        val container: List<Container>,
        @SerialName("min_duration_ms") val minDurationMs: Long,
        @SerialName("max_duration_ms") val maxDurationMs: Long,
        val audio: Audio,
    )

    @Serializable
    enum class Orientation {
        @SerialName("landscape") LANDSCAPE,
        @SerialName("portrait") PORTRAIT,
    }

    /** In the order the profile prefers. */
    @Serializable
    enum class Codec(val wire: String) {
        @SerialName("hevc") HEVC("hevc"),
        @SerialName("h264") H264("h264"),
    }

    @Serializable
    enum class Container {
        @SerialName("mp4") MP4,
        @SerialName("mov") MOV,
    }

    @Serializable
    enum class Audio {
        @SerialName("off") OFF,
        @SerialName("on") ON,
    }

    @Serializable
    enum class Mounting {
        @SerialName("head") HEAD,
        @SerialName("chest") CHEST,
        @SerialName("glasses") GLASSES,
        @SerialName("handheld") HANDHELD,
        @SerialName("other") OTHER,
    }

    @Serializable
    data class Sensors(val imu: Boolean)

    /** Limits that stop a recording from starting. A missing limit is only shown as information. */
    @Serializable
    data class Preflight(
        @SerialName("min_free_storage_bytes") val minFreeStorageBytes: Long? = null,
        @SerialName("min_battery_percent") val minBatteryPercent: Int? = null,
        @SerialName("max_thermal_state") val maxThermalState: ThermalState? = null,
    )

    /** Values stay raw until C6, because they may be undecided while the feature is off. */
    @Serializable
    data class Detection(
        val enabled: Boolean,
        @SerialName("model_version_id") val modelVersionId: String?,
        @SerialName("evaluation_report_id") val evaluationReportId: String?,
        @SerialName("sample_hz") val sampleHz: JsonElement,
        @SerialName("required_objects") val requiredObjects: List<JsonObject>,
    )

    /** Values stay raw until C7, because they may be undecided while the feature is off. */
    @Serializable
    data class Guidance(
        @SerialName("voice_enabled") val voiceEnabled: Boolean,
        @SerialName("prompt_catalog_version_id") val promptCatalogVersionId: String?,
        @SerialName("evaluation_report_id") val evaluationReportId: String?,
        @SerialName("prompts_in_audio_track") val promptsInAudioTrack: Boolean,
        @SerialName("global_cooldown_ms") val globalCooldownMs: JsonElement,
        @SerialName("cooldowns_ms") val cooldownsMs: JsonObject,
    )

    @Serializable
    data class Upload(val network: Network, @SerialName("chunk_bytes") val chunkBytes: Long)

    @Serializable
    enum class Network {
        @SerialName("wifi_only") WIFI_ONLY,
        @SerialName("any_with_consent") ANY_WITH_CONSENT,
    }

    companion object {
        private val strict = Json { ignoreUnknownKeys = false }

        /** @throws SerializationException when the document is not a usable published profile. */
        fun parse(document: JsonObject): CaptureProfile {
            val profile = strict.decodeFromJsonElement(serializer(), document)
            val video = profile.video
            val preflight = profile.preflight
            val usable = profile.schemaVersion == "1.0" && profile.artifactType == "capture_profile" &&
                video.minWidth > 0 && video.minHeight > 0 && video.fps in 1..240 &&
                video.codec.isNotEmpty() && video.container.isNotEmpty() && profile.mounting.isNotEmpty() &&
                video.minDurationMs > 0 && video.maxDurationMs >= video.minDurationMs &&
                preflight.minFreeStorageBytes.let { it == null || it > 0 } &&
                preflight.minBatteryPercent.let { it == null || it in 1..100 } &&
                profile.upload.chunkBytes > 0
            if (!usable) throw SerializationException("the capture profile is not usable")
            return profile
        }
    }
}

/** Ordered from cool to hot. A profile can name only the first three as its limit. */
@Serializable
enum class ThermalState {
    @SerialName("nominal") NOMINAL,
    @SerialName("fair") FAIR,
    @SerialName("serious") SERIOUS,
    @SerialName("critical") CRITICAL,
}
