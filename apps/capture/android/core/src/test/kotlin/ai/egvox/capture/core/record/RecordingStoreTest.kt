package ai.egvox.capture.core.record

import java.time.Instant
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class RecordingStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val wrapping = SecretKeySpec(ByteArray(32) { 1 }, "AES")
    private val id = "00000000-0000-4000-8000-000000000004"

    private fun store(account: String = "a") = RecordingStore(folder.root, account) { wrapping }

    private val log = RecordingLog(id, TERMS, SETTINGS, RecordingState.PREFLIGHT_PASSED).begin(
        5_000_000,
        object : Clock {
            override fun elapsedUs() = 5_000_000L
            override fun bootCount() = 1
            override fun now(): Instant = Instant.parse("2027-01-01T00:00:00Z")
        },
    )

    @Test
    fun `a recording comes back after the app was closed`() {
        store().create(log)
        assertEquals(listOf(log), store().all())
        assertArrayEquals(store().key(id)!!.encoded, store().key(id)!!.encoded)
        val files = folder.root.walk().filter { it.isFile }.map { it.readBytes().decodeToString() }
        assertFalse(files.any { "recording_started" in it })
    }

    @Test
    fun `another account cannot see or open it, even if the files are moved`() {
        store().create(log)
        assertEquals(emptyList<RecordingLog>(), store("b").all())
        folder.root.resolve("a").copyRecursively(folder.root.resolve("b"))
        assertNull(store("b").key(id))
        assertEquals(emptyList<RecordingLog>(), store("b").all())
    }

    @Test
    fun `deleting leaves nothing behind`() {
        store().create(log)
        store().video(id).writeText("x")
        store().deleteAll()
        assertEquals(0, folder.root.walk().count { it.isFile })
        assertThrows(IllegalArgumentException::class.java) { store().load("../a") }
    }
}
