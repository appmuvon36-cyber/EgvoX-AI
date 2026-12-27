package ai.egvox.capture.data

import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.RoomDatabase
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

/** The last account data confirmed by the server, so the home screen is usable offline. */
@Entity(tableName = "account_snapshot")
data class AccountSnapshot(
    @PrimaryKey val userId: String,
    val email: String,
    val displayName: String?,
    val verification: String,
    val savedAtEpochMillis: Long,
)

@Dao
interface AccountSnapshotDao {
    @Query("SELECT * FROM account_snapshot WHERE userId = :userId")
    fun observe(userId: String): Flow<AccountSnapshot?>

    @Upsert
    suspend fun save(snapshot: AccountSnapshot)
}

@Database(entities = [AccountSnapshot::class], version = 1)
abstract class CaptureDatabase : RoomDatabase() {
    abstract fun accountSnapshots(): AccountSnapshotDao
}
