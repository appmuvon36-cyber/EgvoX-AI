package ai.egvox.capture.data

import ai.egvox.capture.core.earnings.EarningPage
import ai.egvox.capture.core.earnings.Earnings
import ai.egvox.capture.core.earnings.EarningsApi
import java.time.Instant
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

/** Earnings with an encrypted offline copy for reading. Nothing is ever decided or withdrawn from the copy. */
class EarningsRepository(
    private val api: EarningsApi,
    private val documents: CachedDocumentDao,
    private val now: () -> Instant = Instant::now,
) {
    val saved: Flow<Saved<Earnings>?> = documents.observe(NAME).map { it?.read(Earnings.serializer()) }

    suspend fun refresh(): Saved<Earnings> {
        val earnings = Earnings(api.balances(), api.page())
        return Saved(earnings, now()).also { documents.save(NAME, Earnings.serializer(), earnings, it.at) }
    }

    suspend fun more(cursor: String): EarningPage = api.page(cursor)

    private companion object {
        const val NAME = "earnings"
    }
}
