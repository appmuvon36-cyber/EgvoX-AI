package ai.egvox.capture.data

import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import android.content.Context
import androidx.room.Room
import java.io.File
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKey
import net.zetetic.database.sqlcipher.SupportOpenHelperFactory

/**
 * Opens one SQLCipher database per account. Each has its own random key, sealed by a Keystore key, so a second account
 * on the same phone can neither see nor decrypt the first one's data.
 */
class DatabaseProvider(private val context: Context, private val wrappingKey: () -> SecretKey) {

    fun open(userId: String): CaptureDatabase {
        System.loadLibrary("sqlcipher")
        val keyFile = keyFile(userId)
        val key = keyFile.read() ?: run {
            // Without its key an existing file is unreadable for good; start again instead of failing on every launch.
            context.deleteDatabase(databaseName(userId))
            ByteArray(KEY_BYTES).also { SecureRandom().nextBytes(it); keyFile.write(it) }
        }
        return Room.databaseBuilder(context, CaptureDatabase::class.java, databaseName(userId))
            .openHelperFactory(SupportOpenHelperFactory(key))
            .build()
    }

    /** Deleting the keys first makes the data unreadable even if removing a database file fails. */
    fun deleteExcept(userId: String?) {
        val keptKey = userId?.let { keyFileName(accountTag(it)) }
        val keptDatabase = userId?.let(::databaseName)
        context.noBackupFilesDir.listFiles().orEmpty()
            .filter { it.name.startsWith(KEY_PREFIX) && it.name != keptKey }
            .forEach { it.delete() }
        context.databaseList()
            .filter { it.startsWith(DATABASE_PREFIX) && it.endsWith(DATABASE_SUFFIX) && it != keptDatabase }
            .forEach(context::deleteDatabase)
    }

    fun databaseName(userId: String) = DATABASE_PREFIX + accountTag(userId) + DATABASE_SUFFIX

    private fun keyFileName(tag: String) = "$KEY_PREFIX$tag.key"

    private fun keyFile(userId: String): SealedFile {
        val tag = accountTag(userId)
        return SealedFile(File(context.noBackupFilesDir, keyFileName(tag)), AesGcmSealer("database:$tag", wrappingKey))
    }

    private fun accountTag(userId: String): String =
        MessageDigest.getInstance("SHA-256").digest(userId.toByteArray()).take(8).joinToString("") { "%02x".format(it) }

    private companion object {
        const val KEY_BYTES = 32
        const val KEY_PREFIX = "database-"
        const val DATABASE_PREFIX = "capture-"
        const val DATABASE_SUFFIX = ".db"
    }
}
