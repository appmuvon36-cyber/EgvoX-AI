package ai.egvox.capture.core.task

import java.time.Instant
import java.time.format.DateTimeParseException
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** Contract: `packages/api-contracts/capture/openapi-c2-c5.draft.yaml`, schemas `TaskSummary`, `Task`, `Reservation`. */
@Serializable
data class TaskSummary(
    val id: String,
    val title: String,
    val category: Category?,
    val mounting: List<String>,
    @SerialName("min_duration_ms") val minDurationMs: Long,
    @SerialName("max_duration_ms") val maxDurationMs: Long,
    @SerialName("allowed_countries") val allowedCountries: List<String>,
    @SerialName("window_end") val windowEnd: UtcTime,
    @SerialName("slots_remaining") val slotsRemaining: Int,
    val reward: Reward,
    val reservation: Reservation? = null,
)

@Serializable
data class Category(
    val slug: String,
    @SerialName("label_en") val labelEn: String,
    @SerialName("label_id") val labelId: String,
)

/** The gross value of the whole agreed volume. The app never derives a unit price or an earning from it. */
@Serializable
data class Reward(
    @SerialName("price_basis") val priceBasis: String,
    val currency: String,
    @SerialName("gross_minor") val grossMinor: Long,
    @SerialName("volume_milli") val volumeMilli: Long,
)

@Serializable
data class LocalizedText(val en: String, val id: String)

@Serializable
data class RequiredObject(val key: String, val label: LocalizedText)

@Serializable
data class Task(
    val id: String,
    val title: String,
    val category: Category?,
    @SerialName("work_order_id") val workOrderId: String,
    val mounting: List<String>,
    @SerialName("min_duration_ms") val minDurationMs: Long,
    @SerialName("max_duration_ms") val maxDurationMs: Long,
    @SerialName("allowed_countries") val allowedCountries: List<String>,
    @SerialName("window_start") val windowStart: UtcTime,
    @SerialName("window_end") val windowEnd: UtcTime,
    @SerialName("slots_remaining") val slotsRemaining: Int,
    val reward: Reward,
    val purpose: LocalizedText,
    val steps: List<LocalizedText>,
    @SerialName("required_objects") val requiredObjects: List<RequiredObject>,
    val sop: Procedure?,
    val consent: Consent,
    val audio: String,
    @SerialName("acceptance_criteria") val acceptanceCriteria: List<LocalizedText>,
    @SerialName("binding_version") val bindingVersion: Int,
    val reservation: Reservation?,
    @SerialName("ineligible_reasons") val ineligibleReasons: List<String>,
)

/** The bound procedure. Written by people, so it is only ever shown as plain text. */
@Serializable
data class Procedure(val version: Int, val title: String, val body: String)

@Serializable
data class Consent(
    val accepted: Boolean,
    @SerialName("consent_document") val consentDocument: LegalReference?,
    @SerialName("prohibited_scenes_document") val prohibitedScenesDocument: LegalReference?,
    @SerialName("minimum_age") val minimumAge: Int?,
)

@Serializable
data class LegalReference(
    val id: String,
    val kind: String,
    @SerialName("country_code") val countryCode: String,
    val locale: String,
    val version: String,
    val title: String,
)

@Serializable
data class LegalDocument(val id: String, val title: String, val body: String)

@Serializable
data class Reservation(
    val id: String,
    @SerialName("task_id") val taskId: String,
    @SerialName("work_order_id") val workOrderId: String,
    @SerialName("device_id") val deviceId: String,
    val state: String,
    @SerialName("expires_at") val expiresAt: UtcTime,
    /** Until when a recording that began in time can still be registered. Only shown: the server decides. */
    @SerialName("recording_accept_until") val recordingAcceptUntil: UtcTime? = null,
) {
    /** The server decides; the clock only stops the app from offering what the server would refuse (FR-C-17). */
    fun holdsSlot(now: Instant): Boolean = state in HOLDING && now < expiresAt
}

private val HOLDING = setOf("HELD", "ACTIVE")

typealias UtcTime = @Serializable(UtcTimeSerializer::class) Instant

object UtcTimeSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("UtcTime", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = try {
        Instant.parse(decoder.decodeString())
    } catch (e: DateTimeParseException) {
        throw SerializationException("not a UTC time", e)
    }
}
