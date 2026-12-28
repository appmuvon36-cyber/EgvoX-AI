package ai.egvox.capture.core.earnings

import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import java.time.DateTimeException
import java.time.Instant
import java.time.OffsetDateTime
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Whether money can be withdrawn now, and if not, why. */
@Serializable
data class Eligibility(
    val currency: String,
    @SerialName("payable_minor") val payableMinor: Long,
    @SerialName("min_amount_minor") val minAmountMinor: Long? = null,
    @SerialName("payout_hold_until") val holdUntil: OffsetTime? = null,
    val eligible: Boolean,
    @SerialName("reason_code") val reasonCode: String? = null,
) {
    /** IDR is kept in hundredths but only paid in whole rupiah. */
    val stepMinor: Long get() = if (currency == "IDR") 100 else 1
    val lowestMinor: Long get() = maxOf(minAmountMinor ?: 0, stepMinor)
    val highestMinor: Long get() = payableMinor - payableMinor.mod(stepMinor)
}

@Serializable
data class PayoutAccount(val id: String, val status: String, @SerialName("display_hint") val displayHint: String? = null) {
    val active: Boolean get() = status == "active"
}

@Serializable
data class Payout(
    val id: String,
    val currency: String,
    @SerialName("amount_minor") val amountMinor: Long,
    val status: String,
    /** Written by a person of EgvoX finance. */
    @SerialName("decided_reason") val decidedReason: String? = null,
    @SerialName("created_at") val createdAt: OffsetTime,
    @SerialName("paid_at") val paidAt: OffsetTime? = null,
) {
    val canCancel: Boolean get() = status == "queued"

    /** The ledger gave the amount back. */
    val returned: Boolean get() = status in setOf("rejected", "failed", "cancelled", "reversed")
}

/** The payout routes of the Marketplace. Capture has no second way to move money. */
class PayoutApi(private val api: ApiClient) {
    suspend fun eligibility(region: String): Eligibility =
        api.call(HttpMethod.GET, "payments/$region/payouts/eligibility", Eligibility.serializer())

    suspend fun accounts(region: String): List<PayoutAccount> =
        api.call(HttpMethod.GET, "payments/$region/payout-accounts", Accounts.serializer()).items

    /** The latest hundred, newest first. */
    suspend fun payouts(region: String): List<Payout> =
        api.call(HttpMethod.GET, "payments/$region/payouts", Payouts.serializer()).items

    suspend fun request(region: String, amountMinor: Long, key: String) {
        api.call(
            HttpMethod.POST, "payments/$region/payouts", Changed.serializer(), buildJsonObject { put("amount_minor", amountMinor) },
            idempotencyKey = key,
        )
    }

    suspend fun cancel(region: String, id: String) {
        api.call(HttpMethod.POST, "payments/$region/payouts/$id/cancel", Changed.serializer())
    }

    @Serializable private data class Accounts(val items: List<PayoutAccount>)
    @Serializable private data class Payouts(val items: List<Payout>)
    @Serializable private class Changed
}

/** These older routes write the offset of UTC as `+00:00`, which [Instant.parse] refuses on older Android versions. */
typealias OffsetTime = @Serializable(OffsetTimeSerializer::class) Instant

object OffsetTimeSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("OffsetTime", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = try {
        OffsetDateTime.parse(decoder.decodeString()).toInstant()
    } catch (e: DateTimeException) {
        throw SerializationException("not a time with an offset", e)
    }
}
