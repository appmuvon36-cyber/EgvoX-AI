package ai.egvox.capture.core.task

import ai.egvox.capture.core.model.CoverageThresholds
import ai.egvox.capture.core.model.HandRules
import ai.egvox.capture.core.model.LumaLimit
import ai.egvox.capture.core.model.QualityRules
import ai.egvox.capture.core.model.TurningLimit
import ai.egvox.capture.core.model.WarningTimes
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.longOrNull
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
    /** Left out or null means no checks of the picture. */
    val quality: Quality? = null,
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

    /** Values stay raw, because they may be undecided while the feature is off. [rules] reads them once it is on. */
    @Serializable
    data class Detection(
        val enabled: Boolean,
        @SerialName("model_version_id") val modelVersionId: String?,
        @SerialName("evaluation_report_id") val evaluationReportId: String?,
        @SerialName("sample_hz") val sampleHz: JsonElement,
        @SerialName("required_objects") val requiredObjects: List<JsonObject>,
        @SerialName("max_result_gap_ms") val maxResultGapMs: JsonElement? = null,
        val hands: JsonObject? = null,
    ) {
        /** Null while detection is off. @throws SerializationException when it is on with something undecided or impossible. */
        fun rules(): DetectionRules? {
            if (!enabled) return null
            val rules = DetectionRules(
                modelVersionId.orEmpty(),
                decided(sampleHz).toInt(),
                decided(maxResultGapMs),
                requiredObjects.map { strict.decodeFromJsonElement(RawObject.serializer(), it).rule() },
                hands?.let { strict.decodeFromJsonElement(HandRules.serializer(), it) },
            )
            if (evaluationReportId == null || !rules.usable) throw SerializationException("the detection rules are not usable")
            return rules
        }
    }

    @Serializable
    private data class RawObject(
        val key: String,
        @SerialName("grace_ms") val graceMs: Long,
        @SerialName("missing_threshold_ms") val missingMs: Long,
        @SerialName("recovery_ms") val recoveryMs: Long,
        @SerialName("min_confidence_permille") val minConfidencePermille: Int,
    ) {
        fun rule() = ObjectRule(key, minConfidencePermille, CoverageThresholds(graceMs, missingMs, recoveryMs))
    }

    /** Cooldowns stay raw, because they may be undecided while the phone does not speak. */
    @Serializable
    data class Guidance(
        @SerialName("voice_enabled") val voiceEnabled: Boolean,
        @SerialName("prompt_catalog_version_id") val promptCatalogVersionId: String?,
        @SerialName("evaluation_report_id") val evaluationReportId: String?,
        @SerialName("prompts_in_audio_track") val promptsInAudioTrack: Boolean,
        @SerialName("global_cooldown_ms") val globalCooldownMs: JsonElement,
        @SerialName("cooldowns_ms") val cooldownsMs: JsonObject,
    ) {
        /** Null while it is undecided. */
        fun globalCooldown(): Long? = globalCooldownMs.positive()

        /** Only the decided ones. */
        fun cooldowns(): Map<String, Long> = buildMap { for ((key, value) in cooldownsMs) value.positive()?.let { put(key, it) } }

        internal val usable: Boolean
            get() = !voiceEnabled || promptCatalogVersionId != null && evaluationReportId != null && globalCooldown() != null &&
                cooldownsMs.isNotEmpty() && cooldowns().size == cooldownsMs.size
    }

    /** Raw for the same reason as [Detection]. The rules are those of IMAGE_QUALITY.md. */
    @Serializable
    data class Quality(
        val enabled: Boolean,
        @SerialName("evaluation_report_id") val evaluationReportId: String?,
        @SerialName("sample_hz") val sampleHz: JsonElement,
        @SerialName("max_result_gap_ms") val maxResultGapMs: JsonElement,
        @SerialName("too_dark") val tooDark: JsonObject?,
        @SerialName("too_bright") val tooBright: JsonObject?,
        @SerialName("camera_unstable") val cameraUnstable: JsonObject?,
    ) {
        /** Null while the checks are off. @throws SerializationException when they are on with something undecided or impossible. */
        fun rules(): QualityRules? {
            if (!enabled) return null
            val rules = QualityRules(
                decided(sampleHz).toInt(),
                decided(maxResultGapMs),
                tooDark?.let { strict.decodeFromJsonElement(RawDark.serializer(), it).limit() },
                tooBright?.let { strict.decodeFromJsonElement(RawBright.serializer(), it).limit() },
                cameraUnstable?.let { strict.decodeFromJsonElement(RawUnstable.serializer(), it).limit() },
            )
            if (evaluationReportId == null || !rules.usable) throw SerializationException("the quality rules are not usable")
            return rules
        }
    }

    @Serializable
    private data class RawDark(
        @SerialName("luma_max") val lumaMax: Int,
        @SerialName("pixels_permille") val pixelsPermille: Int,
        @SerialName("onset_ms") val onsetMs: Long,
        @SerialName("clear_ms") val clearMs: Long,
    ) {
        fun limit() = LumaLimit(lumaMax, pixelsPermille, WarningTimes(onsetMs, clearMs))
    }

    @Serializable
    private data class RawBright(
        @SerialName("luma_min") val lumaMin: Int,
        @SerialName("pixels_permille") val pixelsPermille: Int,
        @SerialName("onset_ms") val onsetMs: Long,
        @SerialName("clear_ms") val clearMs: Long,
    ) {
        fun limit() = LumaLimit(lumaMin, pixelsPermille, WarningTimes(onsetMs, clearMs))
    }

    @Serializable
    private data class RawUnstable(
        @SerialName("speed_mrad_s") val speedMradS: Int,
        @SerialName("window_ms") val windowMs: Int,
        @SerialName("onset_ms") val onsetMs: Long,
        @SerialName("clear_ms") val clearMs: Long,
    ) {
        fun limit() = TurningLimit(speedMradS, windowMs, WarningTimes(onsetMs, clearMs))
    }

    @Serializable
    data class Upload(val network: Network, @SerialName("chunk_bytes") val chunkBytes: Long)

    @Serializable
    enum class Network {
        @SerialName("wifi_only") WIFI_ONLY,
        @SerialName("any_with_consent") ANY_WITH_CONSENT,
    }

    companion object {
        private val strict = Json { ignoreUnknownKeys = false }

        /** An undecided value is an object that names the open decision. */
        private fun JsonElement?.positive(): Long? =
            (this as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull?.takeIf { it in 1..Int.MAX_VALUE }

        private fun decided(value: JsonElement?): Long =
            value.positive() ?: throw SerializationException("a value is undecided")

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
                profile.upload.chunkBytes > 0 && profile.guidance.usable
            if (!usable) throw SerializationException("the capture profile is not usable")
            profile.detection.rules()
            val quality = profile.quality?.rules()
            if (quality?.unstable != null && !profile.sensors.imu) throw SerializationException("stability needs the motion sensors")
            return profile
        }
    }
}

/** The decided detection values of a profile that has detection switched on. */
data class DetectionRules(
    val bundleVersionId: String,
    val sampleHz: Int,
    val maxGapMs: Long,
    val objects: List<ObjectRule>,
    val hands: HandRules?,
) {
    val usable: Boolean
        get() = bundleVersionId.isNotEmpty() && sampleHz > 0 && maxGapMs > 0 && (objects.isNotEmpty() || hands != null) &&
            objects.all { it.thresholds.usable && it.minConfidencePermille in 0..1_000 } && hands?.usable != false
}

@Serializable
data class ObjectRule(val key: String, val minConfidencePermille: Int, val thresholds: CoverageThresholds)

/** Ordered from cool to hot. A profile can name only the first three as its limit. */
@Serializable
enum class ThermalState {
    @SerialName("nominal") NOMINAL,
    @SerialName("fair") FAIR,
    @SerialName("serious") SERIOUS,
    @SerialName("critical") CRITICAL,
}
