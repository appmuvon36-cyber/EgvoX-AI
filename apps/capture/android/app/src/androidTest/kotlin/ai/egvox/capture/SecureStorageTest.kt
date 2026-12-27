package ai.egvox.capture

import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import ai.egvox.capture.data.AccountSnapshot
import ai.egvox.capture.data.CachedDocument
import ai.egvox.capture.data.DatabaseProvider
import ai.egvox.capture.security.KeystoreKey
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteException
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Needs a real Android Keystore and the native SQLCipher library, so it runs on an emulator or phone. */
@RunWith(AndroidJUnit4::class)
class SecureStorageTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val key = KeystoreKey(context, "egvox.capture.test")
    private val databases = DatabaseProvider(context, key::getOrCreate)

    @After
    fun clean() {
        databases.deleteExcept(null)
        key.delete()
    }

    private fun snapshot(user: String) = AccountSnapshot(user, "$user@example.com", "Marker $user", "APPROVED", 1)

    @Test
    fun keystoreKeyIsNotExportableAndSealsAcrossInstances() {
        assertNull(key.getOrCreate().encoded)
        val file = File(context.noBackupFilesDir, "sealed-test")
        SealedFile(file, AesGcmSealer("test", key::getOrCreate)).write("token".toByteArray())
        assertFalse(file.readBytes().decodeToString().contains("token"))
        val again = KeystoreKey(context, "egvox.capture.test")
        assertArrayEquals("token".toByteArray(), SealedFile(file, AesGcmSealer("test", again::getOrCreate)).read())
        key.delete()
        assertNull(SealedFile(file, AesGcmSealer("test", again::getOrCreate)).read())
        file.delete()
    }

    @Test
    fun databaseIsEncryptedAndReopensWithItsKey() = runBlocking {
        databases.open("a").run { accountSnapshots().save(snapshot("a")); close() }
        val file = context.getDatabasePath(databases.databaseName("a"))
        val files = file.parentFile!!.listFiles().orEmpty().filter { it.name.startsWith(file.name) }
        assertTrue(files.none { it.readBytes().toString(Charsets.ISO_8859_1).contains("Marker") })
        assertThrows(SQLiteException::class.java) {
            SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY) { }
                .use { it.rawQuery("SELECT * FROM sqlite_master", null).use { rows -> rows.moveToFirst() } }
        }
        val again = databases.open("a")
        assertEquals("Marker a", again.accountSnapshots().observe("a").first()?.displayName)
        again.close()
    }

    /** An installed C2 app keeps its data when the C3 tables arrive. */
    @Test
    fun versionOneDatabaseIsUpgradedInPlace() = runBlocking {
        databases.open("a").run {
            accountSnapshots().save(snapshot("a"))
            openHelper.writableDatabase.apply { execSQL("DROP TABLE cached_document"); version = 1 }
            close()
        }
        val upgraded = databases.open("a")
        assertEquals("Marker a", upgraded.accountSnapshots().observe("a").first()?.displayName)
        upgraded.cachedDocuments().save(CachedDocument("tasks", "[]", 1))
        assertEquals("[]", upgraded.cachedDocuments().get("tasks")?.json)
        upgraded.close()
    }

    @Test
    fun accountsAreSeparateAndOnlyTheActiveOneSurvives() = runBlocking {
        for (user in listOf("a", "b")) databases.open(user).run { accountSnapshots().save(snapshot(user)); close() }
        databases.deleteExcept("b")
        assertFalse(context.getDatabasePath(databases.databaseName("a")).exists())
        val b = databases.open("b")
        assertNull(b.accountSnapshots().observe("a").first())
        assertEquals("Marker b", b.accountSnapshots().observe("b").first()?.displayName)
        b.close()
    }
}
