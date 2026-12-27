package ai.egvox.capture.core.auth

import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import ai.egvox.capture.core.session
import javax.crypto.KeyGenerator
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SealedSessionStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private fun file() = SealedFile(folder.root.resolve("session.bin"), AesGcmSealer("session") { key })

    @Test
    fun `session survives a new process and is gone after clear`() = runTest {
        SealedSessionStore(file()).save(session())
        assertEquals(session(), SealedSessionStore(file()).load())
        SealedSessionStore(file()).clear()
        assertNull(SealedSessionStore(file()).load())
    }

    @Test
    fun `content of another format is discarded`() = runTest {
        file().write("{}".toByteArray())
        assertNull(SealedSessionStore(file()).load())
        assertNull(file().read())
    }
}
