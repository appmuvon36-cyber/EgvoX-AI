package ai.egvox.capture

import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.UploadProblem
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.PhoneReadings.Network
import ai.egvox.capture.core.upload.RecordingUploader
import ai.egvox.capture.core.upload.send
import android.app.Application
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The queue with real encrypted files, against answers with the shapes of the C5 contract. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
class UploadsTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val tasks = FakeTasks(backend)
    private val server = FakeUploads(backend)
    private val platform = FakePlatform()
    private val container = testContainer(backend, platform, scope)

    @After fun stop() = scope.cancel()

    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(60_000) { block() } }

    private suspend fun open(user: String = "user-a"): AccountScope {
        container.start()
        container.sessions.state.first { it is AuthState.SignedOut }
        container.sessions.signIn("$user@example.com", "password")
        return container.account.first { it?.userId == user }!!.also { it.recorder.state.first { state -> state.loaded } }
    }

    private suspend fun AccountScope.reach(id: String, wanted: (RecordingLog?) -> Boolean): RecordingLog? =
        recorder.state.first { state -> state.loaded && wanted(state.recordings.firstOrNull { it.id == id }) }
            .recordings.firstOrNull { it.id == id }

    private suspend fun AccountScope.reach(id: String, state: RecordingState) = reach(id) { it?.state == state }!!

    private suspend fun until(condition: () -> Boolean) {
        while (!condition()) delay(10)
    }

    @Test
    fun `a recording leaves the phone only after it is sent, and its copy only after the server has checked it`() = test {
        server.checks = false
        val id = platform.staged("user-a", "task")
        val account = open()
        delay(300)
        assertTrue(server.recordings.isEmpty())
        account.uploads.send(id)
        val log = account.reach(id, RecordingState.UPLOADED)
        assertFalse(log.canDiscard)
        assertEquals(1, platform.stored("user-a").size)
        account.recorder.discard(id)
        server.confirm(server.recordings.single(), "sidecar", "video")
        account.reach(id) { it == null }
        assertTrue(platform.stored("user-a").isEmpty())
        account.uploads.awaitIdle()
        account.uploads.state.first { it.history?.singleOrNull()?.verified == true }
        assertEquals(1, server.recordings.size)
    }

    @Test
    fun `mobile data is used only with consent for all or for one recording`() = test {
        platform.phone = platform.phone.copy(network = Network.CELLULAR)
        val one = platform.staged("user-a", "task", 1) { it.send("res") }
        val two = platform.staged("user-a", "task", 2) { it.send("res") }
        val account = open()
        account.uploads.awaitIdle()
        delay(300)
        assertTrue(server.recordings.isEmpty())
        assertEquals(false, platform.schedules.last())
        account.uploads.allowMobile(two)
        account.reach(two) { it == null }
        assertEquals(RecordingState.UPLOAD_QUEUED, account.reach(one) { it != null }!!.state)
        account.uploads.setOverMobile(true)
        account.reach(one) { it == null }
        assertTrue(platform.uploadOverMobile)
    }

    @Test
    fun `pausing, a lost Wi-Fi and the camera stop a running upload, which then goes on`() = test {
        server.stalled = true
        val id = platform.staged("user-a", "task") { it.send("res") }
        val account = open()
        account.reach(id) { (it?.upload?.sentBytes ?: 0) >= 1_000_000 }
        account.uploads.pause(id)
        account.reach(id, RecordingState.UPLOAD_PAUSED)
        account.uploads.awaitIdle()

        account.uploads.resume(id)
        account.reach(id, RecordingState.UPLOADING)
        platform.phone = platform.phone.copy(network = Network.CELLULAR)
        account.reach(id, RecordingState.UPLOAD_QUEUED)
        server.stalled = false
        platform.phone = platform.phone.copy(network = Network.WIFI)
        account.reach(id) { it == null }
        assertEquals("The first chunk was not sent again", 1, server.recordings.size)
        assertEquals(2, backend.requests.count { it == "POST /storage/v1/upload/resumable/sign" })
    }

    @Test
    fun `a refused recording stays, can be thrown away or tried again, and is never repeated by itself`() = test {
        server.refusals += 409 to """"code":"slot_already_recorded""""
        server.refusals += 409 to """"code":"slot_already_recorded""""
        val id = platform.staged("user-a", "task") { it.send("res") }
        val account = open()
        val refused = account.reach(id, RecordingState.UPLOAD_FAILED)
        assertEquals("slot_already_recorded", refused.upload?.problem?.code)
        assertEquals("r-1", refused.upload?.problem?.requestId)
        assertTrue(refused.canDiscard)
        account.uploads.awaitIdle()
        delay(300)
        assertEquals(1, server.refusals.size)
        account.uploads.retry(id)
        until { server.refusals.isEmpty() }
        account.reach(id, RecordingState.UPLOAD_FAILED)
        account.recorder.discard(id)
        account.reach(id) { it == null }
    }

    private suspend fun AccountScope.registered(id: String) {
        reach(id) { (it?.upload?.sentBytes ?: 0) > 1_000_000 }
        uploads.pause(id)
        reach(id, RecordingState.UPLOAD_PAUSED)
    }

    @Test
    fun `a recording that the server knows is deleted here only after the server has given it up`() = test {
        server.stalled = true
        val id = platform.staged("user-a", "task") { it.send("res") }
        val account = open()
        account.registered(id)
        server.offline = true
        account.recorder.discard(id)
        account.uploads.giveUp(id)
        account.uploads.state.first { it.givingUp[id] != null }
        assertEquals(1, platform.stored("user-a").size)
        assertEquals("UPLOADING", server.recordings.single().state)
        server.offline = false
        account.uploads.giveUp(id)
        account.reach(id) { it == null }
        assertEquals("DISCARDED_BY_USER", server.recordings.single().state)
        assertEquals(listOf("not_wanted"), server.discards)
        assertTrue(platform.stored("user-a").isEmpty())
    }

    @Test
    fun `a recording that arrived completely cannot be given up, and its state is read again`() = test {
        server.stalled = true
        val id = platform.staged("user-a", "task") { it.send("res") }
        val account = open()
        account.registered(id)
        server.confirm(server.recordings.single(), "sidecar", "video")
        account.uploads.giveUp(id)
        account.reach(id) { it == null }
        assertEquals("SERVER_REGISTERED", server.recordings.single().state)
    }

    @Test
    fun `a registration whose answer was lost is found and given up`() = test {
        platform.phone = platform.phone.copy(network = Network.CELLULAR)
        val id = platform.staged("user-a", "task") { it.send("res") }
        val other = platform.staged("user-a", "task", 2) { it.send("res") }
        val account = open()
        server.register(id)
        account.uploads.giveUp(id)
        account.reach(id) { it == null }
        assertEquals("DISCARDED_BY_USER", server.recordings.single().state)
        account.uploads.giveUp(other)
        account.reach(other) { it == null }
        assertEquals(1, server.discards.size)
    }

    @Test
    fun `a damaged file is given up with its own reason`() = test {
        server.register("00000000-0000-4000-8000-0000000000a1")
        val id = platform.staged("user-a", "task") {
            val sent = it.send("res").to(RecordingState.UPLOAD_FAILED)
            sent.copy(upload = sent.upload!!.copy(
                recordingId = server.recordings.single().id, problem = UploadProblem(RecordingUploader.FILE_DAMAGED)))
        }
        val account = open()
        account.uploads.giveUp(id)
        account.reach(id) { it == null }
        assertEquals(listOf("local_file_damaged"), server.discards)
    }

    @Test
    fun `an ended reservation is replaced by the one that now holds the slot`() = test {
        tasks.reserve()
        server.refusals += 409 to """"code":"reservation_expired""""
        val id = platform.staged("user-a", FakeTasks.ID, reservationId = "ended") { it.send("ended") }
        val account = open()
        account.reach(id) { it == null }
        assertEquals(BundleFixture.reservation.id, server.recordings.single().body["reservation_id"]!!.jsonPrimitive.content)
    }

    @Test
    fun `an upload that was running when the app was closed goes on by itself`() = test {
        val id = platform.staged("user-a", "task") { it.send("res").to(RecordingState.UPLOADING) }
        open().reach(id) { it == null }
        assertTrue(server.recordings.single().verified)
        until { platform.schedules.lastOrNull { it != null } == false }
    }

    @Test
    fun `an ended session keeps recordings for their owner only, a confirmed sign-out deletes them`() = test {
        platform.phone = platform.phone.copy(network = Network.CELLULAR)
        val id = platform.staged("user-a", "task") { it.send("res") }
        open()
        container.signOut(deleteRecordings = false)
        container.account.first { it == null }
        assertEquals(id, platform.stored("user-a").single().id)

        backend.signInAs("user-b")
        container.sessions.signIn("user-b@example.com", "password")
        val other = container.account.first { it?.userId == "user-b" }!!
        assertTrue(other.recorder.state.first { it.loaded }.recordings.isEmpty())
        assertEquals(0, other.recorder.usedBytes())
        container.signOut(deleteRecordings = false)
        container.account.first { it == null }

        backend.signInAs("user-a")
        container.sessions.signIn("user-a@example.com", "password")
        val again = container.account.first { it?.userId == "user-a" }!!
        assertTrue(again.justSignedIn)
        again.reach(id, RecordingState.UPLOAD_QUEUED)
        container.signOut(deleteRecordings = true)
        container.account.first { it == null }
        assertTrue(platform.stored("user-a").isEmpty())
        until { platform.schedules.last() == null }
        assertTrue(server.recordings.isEmpty())
    }
}
