package ai.egvox.capture.core.earnings

import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.HttpMethod
import ai.egvox.capture.core.task.UtcTime
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** What one region of the wallet holds. Every amount is the server's; the app adds nothing up. */
@Serializable
data class Balance(
    /** Also the name of the region in the payment routes. */
    val region: String,
    val currency: String,
    /** Capture only, and an estimate: recordings without a decision. */
    val pending: Estimate,
    /** Capture only, and an estimate: accepted, but not credited yet. */
    val approved: Estimate,
    /** The whole EgvoX account from here on. Below zero after a correction. */
    @SerialName("available_minor") val availableMinor: Long,
    @SerialName("payout_in_progress_minor") val payoutInProgressMinor: Long,
    @SerialName("paid_minor") val paidMinor: Long,
) {
    @Serializable
    data class Estimate(
        val recordings: Int,
        @SerialName("net_minor") val netMinor: Long,
        @SerialName("recordings_without_amount") val withoutAmount: Int,
    )
}

/** One acceptance record: one QA batch and at most one entry in the ledger, however many recordings it has. */
@Serializable
data class Earning(
    val id: String,
    val kind: String,
    @SerialName("created_at") val createdAt: UtcTime,
    @SerialName("price_basis") val priceBasis: String,
    @SerialName("units_milli") val unitsMilli: Long,
    val direction: String,
    val currency: String,
    @SerialName("gross_minor") val grossMinor: Long,
    @SerialName("deductions_minor") val deductionsMinor: Long,
    @SerialName("net_minor") val netMinor: Long,
    val status: String,
    val reason: String? = null,
    @SerialName("batch_files") val batchFiles: Int,
    val recordings: List<Recording>,
) {
    @Serializable
    data class Recording(val id: String, @SerialName("task_title") val taskTitle: String, val state: String)

    /** The outcome of a dispute. */
    val adjustment: Boolean get() = kind == "adjustment"

    /** Amounts are never negative; this says that they were taken back. */
    val reversal: Boolean get() = direction == "reversal"
    val hasAmount: Boolean get() = direction != "none"
}

@Serializable
data class EarningPage(val items: List<Earning>, @SerialName("next_cursor") val nextCursor: String? = null)

/** The balances and the newest entries, received together. */
@Serializable
data class Earnings(val balances: List<Balance>, val page: EarningPage)

/** Read only. Money moves through the existing QA, ledger and payout routes (C11). */
class EarningsApi(private val api: ApiClient, private val device: DeviceSession) {
    suspend fun balances(): List<Balance> = device.command {
        api.call(HttpMethod.GET, "capture/earnings/summary", Summary.serializer()).balances
    }

    suspend fun page(cursor: String? = null): EarningPage = device.command {
        api.call(HttpMethod.GET, "capture/earnings", EarningPage.serializer(), query = cursor?.let { mapOf("cursor" to it) }.orEmpty())
    }

    @Serializable
    private data class Summary(val balances: List<Balance>)
}
