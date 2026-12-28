package ai.egvox.capture.core.device

import ai.egvox.capture.core.task.LocalizedText
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** A phone of the server's list. The list is advice; what decides about recording is the phone check of a task. */
@Serializable
data class PhoneModel(
    val id: String,
    val platform: String,
    val brand: String,
    val name: String,
    val recommendation: String,
    @SerialName("camera_note") val cameraNote: LocalizedText? = null,
    val verification: String,
) {
    val recommended: Boolean get() = recommendation == "recommended"

    /** Only a phone with a test report of the team may be called tested. */
    val teamTested: Boolean get() = verification == "team_tested"

    val fullName: String get() = if (name.startsWith(brand, ignoreCase = true)) name else "$brand $name"
}

/** What the server says about the kind of a phone. */
@Serializable(with = PhoneMatchSerializer::class)
sealed interface PhoneMatch {
    /** A server from before the list. Nothing about it is shown. */
    data object NotSent : PhoneMatch
    data object NotListed : PhoneMatch
    data class Listed(val model: PhoneModel) : PhoneMatch
}

/** A missing field keeps its default [PhoneMatch.NotSent]; null means that the phone is not on the list. */
internal object PhoneMatchSerializer : KSerializer<PhoneMatch> {
    private val model = PhoneModel.serializer().nullable
    override val descriptor = model.descriptor
    override fun serialize(encoder: Encoder, value: PhoneMatch) = model.serialize(encoder, (value as? PhoneMatch.Listed)?.model)
    override fun deserialize(decoder: Decoder): PhoneMatch =
        model.deserialize(decoder)?.let(PhoneMatch::Listed) ?: PhoneMatch.NotListed
}
