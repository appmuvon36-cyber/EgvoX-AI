package ai.egvox.capture.data

import ai.egvox.capture.core.account.AccountApi
import kotlinx.coroutines.flow.Flow

/** Server data with an encrypted offline copy. The copy is display-only: nothing is authorized from it. */
class AccountRepository(
    private val userId: String,
    private val api: AccountApi,
    private val snapshots: AccountSnapshotDao,
    private val nowEpochMillis: () -> Long = System::currentTimeMillis,
) {
    val snapshot: Flow<AccountSnapshot?> = snapshots.observe(userId)

    suspend fun refresh() {
        val account = api.load()
        snapshots.save(
            AccountSnapshot(userId, account.email, account.displayName, account.verification.name, nowEpochMillis()),
        )
    }
}
