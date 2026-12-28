package ai.egvox.capture.core.prompt

import ai.egvox.capture.core.task.CaptureProfile
import ai.egvox.capture.core.task.LocalizedText
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

/** What a prompt is about. */
@Serializable
enum class PromptTrigger {
    @SerialName("object_missing") OBJECT_MISSING,
    @SerialName("hands_not_visible") HANDS_NOT_VISIBLE,
    @SerialName("framing_off") FRAMING_OFF,
    @SerialName("too_dark") TOO_DARK,
    @SerialName("too_bright") TOO_BRIGHT,
    @SerialName("camera_unstable") CAMERA_UNSTABLE,
    @SerialName("storage_low") STORAGE_LOW,
    @SerialName("thermal_warning") THERMAL_WARNING,
    @SerialName("recording_stopped") RECORDING_STOPPED,
}

/** The most urgent first. */
@Serializable
enum class PromptPriority {
    @SerialName("critical") CRITICAL,
    @SerialName("high") HIGH,
    @SerialName("medium") MEDIUM,
    @SerialName("low") LOW,
}

enum class PromptChannel {
    VOICE, VISUAL, HAPTIC,
    ;

    val wire: String get() = name.lowercase()
}

/** A sentence that staff approved in both languages. The app never changes or adds to it (FR-C-50). */
@Serializable
data class Prompt(
    val key: String,
    val trigger: PromptTrigger,
    val priority: PromptPriority,
    @SerialName("cooldown_key") val cooldownKey: String,
    val channels: Channels,
    val text: LocalizedText,
) {
    @Serializable
    data class Channels(val voice: Boolean, val visual: Boolean, val haptic: Boolean)

    /** What the event log says about it once it was shown. */
    fun used(spoken: Boolean): List<PromptChannel> = listOfNotNull(
        PromptChannel.VOICE.takeIf { spoken }, PromptChannel.VISUAL, PromptChannel.HAPTIC.takeIf { channels.haptic },
    )
}

/** The published catalog (`prompt-catalog.schema.json`). */
@Serializable
data class PromptCatalog(
    @SerialName("schema_version") val schemaVersion: String,
    @SerialName("artifact_type") val artifactType: String,
    @SerialName("catalog_version_id") val versionId: String,
    val version: Int,
    val prompts: List<Prompt>,
) {
    companion object {
        private val strict = Json { ignoreUnknownKeys = false }

        /** @throws SerializationException when the document is not a usable catalog. */
        fun parse(document: JsonObject): PromptCatalog {
            val catalog = strict.decodeFromJsonElement(serializer(), document)
            val usable = catalog.schemaVersion == "1.0" && catalog.artifactType == "prompt_catalog" &&
                catalog.prompts.isNotEmpty() && catalog.prompts.distinctBy { it.key }.size == catalog.prompts.size &&
                catalog.prompts.all { it.channels.visual && it.text.en.isNotBlank() && it.text.id.isNotBlank() }
            if (!usable) throw SerializationException("the prompt catalog is not usable")
            return catalog
        }
    }
}

/** The prompts and rules a recording runs with. They are fixed when it starts. */
@Serializable
data class PromptTerms(
    val catalogVersionId: String,
    val prompts: List<Prompt>,
    val globalCooldownMs: Long,
    /** By cooldown key. */
    val cooldownsMs: Map<String, Long>,
    /** Whether the task lets the phone speak. The person can still switch it off. */
    val voice: Boolean,
) {
    fun cooldownMs(prompt: Prompt): Long = cooldownsMs.getValue(prompt.cooldownKey)

    /** Whether [prompt] should be spoken, if the phone has a voice for it. */
    fun speaks(prompt: Prompt, voiceOn: Boolean): Boolean = voice && voiceOn && prompt.channels.voice

    companion object {
        /** Whatever plays the sound, the microphone may hear it (FR-C-52). */
        fun mayUseVoice(enabled: Boolean, recordsAudio: Boolean, inAudioTrack: Boolean): Boolean =
            enabled && (!recordsAudio || inAudioTrack)

        /** Null when the task has no catalog, or one of its cooldowns is undecided. */
        fun of(profile: CaptureProfile, catalog: PromptCatalog?): PromptTerms? {
            if (catalog == null) return null
            val global = profile.guidance.globalCooldown() ?: return null
            val cooldowns = profile.guidance.cooldowns()
            if (!cooldowns.keys.containsAll(catalog.prompts.map { it.cooldownKey })) return null
            val voice = mayUseVoice(
                profile.guidance.voiceEnabled, profile.video.audio == CaptureProfile.Audio.ON, profile.guidance.promptsInAudioTrack,
            )
            return PromptTerms(catalog.versionId, catalog.prompts, global, cooldowns, voice)
        }
    }
}
