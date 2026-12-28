package ai.egvox.capture.data

import androidx.room.AutoMigration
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

/** A server document kept as it was received. [name] says which one, for example `task:<id>`. */
@Entity(tableName = "cached_document")
data class CachedDocument(@PrimaryKey val name: String, val json: String, val savedAtEpochMillis: Long)

@Dao
interface CachedDocumentDao {
    @Query("SELECT * FROM cached_document WHERE name = :name")
    fun observe(name: String): Flow<CachedDocument?>

    @Query("SELECT * FROM cached_document WHERE name = :name")
    suspend fun get(name: String): CachedDocument?

    @Upsert
    suspend fun save(document: CachedDocument)

    @Query("DELETE FROM cached_document WHERE name = :name")
    suspend fun delete(name: String)

    /** Of the documents whose name begins with [prefix], keeps only [names]. */
    @Query("DELETE FROM cached_document WHERE substr(name, 1, length(:prefix)) = :prefix AND name NOT IN (:names)")
    suspend fun deleteOthers(prefix: String, names: List<String>)
}

@Database(
    entities = [AccountSnapshot::class, CachedDocument::class],
    version = 2,
    autoMigrations = [AutoMigration(from = 1, to = 2)],
)
abstract class CaptureDatabase : RoomDatabase() {
    abstract fun accountSnapshots(): AccountSnapshotDao
    abstract fun cachedDocuments(): CachedDocumentDao
}
