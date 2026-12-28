package ai.egvox.capture.core.model

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

@Serializable
enum class Accelerator {
    @SerialName("cpu") CPU,
    @SerialName("gpu") GPU,
    @SerialName("npu") NPU,
    @SerialName("neural_engine") NEURAL_ENGINE,
}

/** One on-device model of a signed bundle (`model-bundle-manifest.schema.json`). */
@Serializable
data class DetectionModel(
    @SerialName("model_version_id") val versionId: String,
    val role: Role,
    val platform: Platform,
    val runtime: Runtime,
    val files: List<ModelFile>,
    val input: Input,
    val decoder: String,
    val classes: List<ModelClass>,
    @SerialName("evaluation_report_id") val evaluationReportId: String,
) {
    @Serializable
    enum class Role {
        @SerialName("objects") OBJECTS,
        @SerialName("hands") HANDS,
    }

    @Serializable
    enum class Platform {
        @SerialName("android") ANDROID,
        @SerialName("ios") IOS,
    }

    @Serializable
    data class Runtime(
        val name: String,
        @SerialName("min_version") val minVersion: String,
        /** Android API level or iOS major version. */
        @SerialName("min_os") val minOs: Int,
        /** Those that were evaluated, best first. */
        val accelerators: List<Accelerator>,
    )

    @Serializable
    data class Input(
        val width: Int,
        val height: Int,
        val tensor: String,
        val layout: String,
        val channels: String,
        val resize: Resize,
        @SerialName("pad_value") val padValue: Int,
        @SerialName("mean_micro") val meanMicro: List<Int>,
        @SerialName("std_micro") val stdMicro: List<Int>,
    )

    @Serializable
    enum class Resize {
        @SerialName("stretch") STRETCH,
        @SerialName("letterbox") LETTERBOX,
    }

    @Serializable
    data class ModelClass(val index: Int, val key: String)
}

@Serializable
data class ModelFile(val name: String, val format: String, val sha256: String, @SerialName("size_bytes") val bytes: Long)

/** What this phone and this build of the app can run. */
data class ModelDevice(
    val platform: DetectionModel.Platform,
    val os: Int,
    /** Name to version. Empty until an evaluated runtime is part of the app, which keeps every model unusable. */
    val runtimes: Map<String, String>,
    val decoders: Set<String>,
    val accelerators: Set<Accelerator>,
)

data class UsableModel(val model: DetectionModel, val accelerator: Accelerator)

/** The models of one detection release. Its signature was checked before it is parsed. */
@Serializable
data class ModelBundle(
    @SerialName("schema_version") val schemaVersion: String,
    @SerialName("artifact_type") val artifactType: String,
    @SerialName("bundle_version_id") val versionId: String,
    @SerialName("bundle_key") val key: String,
    val version: Int,
    val models: List<DetectionModel>,
) {
    /** Rules 2 to 5 of MODEL_BUNDLE.md §2. Null means no detection for this [role]; recording is not affected. */
    fun usable(role: DetectionModel.Role, device: ModelDevice, revoked: Set<String>): UsableModel? {
        val model = models.firstOrNull { it.role == role && it.platform == device.platform } ?: return null
        val runtime = device.runtimes[model.runtime.name] ?: return null
        val runs = versionId !in revoked && model.versionId !in revoked && device.os >= model.runtime.minOs &&
            compareVersions(runtime, model.runtime.minVersion) >= 0 && model.decoder in device.decoders
        val accelerator = model.runtime.accelerators.firstOrNull { it in device.accelerators }
        return if (runs && accelerator != null) UsableModel(model, accelerator) else null
    }

    companion object {
        const val MAX_FILE_BYTES = 268_435_456L
        private val strict = Json { ignoreUnknownKeys = false }
        private val SHA256 = Regex("[0-9a-f]{64}")

        /** @throws SerializationException when the document breaks the contract. */
        fun parse(document: JsonObject): ModelBundle {
            val bundle = strict.decodeFromJsonElement(serializer(), document)
            val usable = bundle.schemaVersion == "1.0" && bundle.artifactType == "model_bundle_manifest" &&
                bundle.models.distinctBy { it.platform to it.role }.size == bundle.models.size &&
                bundle.models.all { model ->
                    model.input.width > 0 && model.input.height > 0 && model.classes.isNotEmpty() && model.files.isNotEmpty() &&
                        // The hash becomes a file name.
                        model.files.all { SHA256.matches(it.sha256) && it.bytes in 1..MAX_FILE_BYTES }
                }
            if (!usable) throw SerializationException("the model bundle is not usable")
            return bundle
        }
    }
}

/** Number by number; a missing part is 0. */
internal fun compareVersions(left: String, right: String): Int {
    val (a, b) = listOf(left, right).map { text -> text.split('.').map { it.toIntOrNull() ?: 0 } }
    return (0 until maxOf(a.size, b.size)).firstNotNullOfOrNull { i ->
        a.getOrElse(i) { 0 }.compareTo(b.getOrElse(i) { 0 }).takeIf { it != 0 }
    } ?: 0
}
