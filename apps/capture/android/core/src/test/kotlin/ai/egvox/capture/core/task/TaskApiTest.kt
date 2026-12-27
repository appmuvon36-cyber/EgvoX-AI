package ai.egvox.capture.core.task

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.json
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.net.wireJson
import java.time.Instant
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.SerializationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class TaskApiTest {
    @get:Rule val fixture = ApiFixture()

    private val registrar by lazy {
        DeviceRegistrar(DeviceApi(fixture.api)) {
            DeviceInput("i", "android", "m", "16", "0.1.0", DeviceCapabilities(emptyList(), false, emptyList()))
        }
    }
    private val tasks by lazy { TaskApi(fixture.api, DeviceSession(registrar)) { "id" } }

    private fun reply(status: Int, body: String) = fixture.server.enqueue(json(status, body))
    private fun registered() = reply(200, """{"id":"d1","install_id":"i","model":"m","last_seen_at":"x"}""")
    private fun next() = fixture.server.takeRequest()

    private val refused = """{"error":{"code":"HTTP_ERROR","message":"Forbidden","details":{}},"request_id":"r"}"""
    private val reservation = """{"id":"r1","task_id":"t1","work_order_id":"w1","device_id":"d1","state":"HELD",
        "expires_at":"2027-01-01T00:00:00.000Z"}"""

    private fun summary(id: String) = """{"id":"$id","title":"Task","category":null,"work_order_id":"w1","mounting":["head"],
        "min_duration_ms":1000,"max_duration_ms":2000,"allowed_countries":["ID"],"window_start":"2026-12-01T00:00:00.000Z",
        "window_end":"2027-01-01T00:00:00.000Z","slots_remaining":2,
        "reward":{"price_basis":"clip","currency":"IDR","gross_minor":100,"volume_milli":1000,"terms_version":1}}"""

    @Test
    fun `the list registers the phone first and follows every page`() = runTest {
        fixture.sessions.restore()
        registered()
        reply(200, """{"items":[${summary("t1")}],"next_cursor":"n"}""")
        reply(200, """{"items":[${summary("t2")}],"next_cursor":null}""")

        val list = tasks.list()

        assertEquals(listOf("t1", "t2"), list.map { it.id })
        assertEquals(Instant.parse("2027-01-01T00:00:00Z"), list[0].windowEnd)
        assertEquals("/api/v1/capture/devices", next().target)
        assertEquals("/api/v1/capture/tasks", next().target)
        assertEquals("/api/v1/capture/tasks?cursor=n", next().target)
    }

    @Test
    fun `a refused session registers once more, then the refusal is believed`() = runTest {
        fixture.sessions.restore()
        registered(); reply(403, refused); registered(); reply(201, reservation)
        assertEquals("r1", tasks.reserve("t1", "key-12345").id)
        next()
        val first = next()
        next()
        val second = next()
        assertEquals("key-12345", first.headers["Idempotency-Key"])
        assertEquals("key-12345", second.headers["Idempotency-Key"])

        reply(403, refused); registered(); reply(403, refused)
        val error = runCatching { tasks.reserve("t1", "key-12345") }.exceptionOrNull()
        assertEquals(403, (error as ApiException.Rejected).status)
        assertEquals(7, fixture.server.requestCount)
    }

    @Test
    fun `a specific refusal does not register again`() = runTest {
        fixture.sessions.restore()
        registered()
        reply(403, """{"error":{"code":"HTTP_ERROR","details":{"code":"task_not_eligible"}}}""")
        val error = runCatching { tasks.reserve("t1", "key-12345") }.exceptionOrNull()
        assertEquals("task_not_eligible", (error as ApiException.Rejected).code)
        assertEquals(2, fixture.server.requestCount)
    }

    @Test
    fun `an unpublished legal text differs from a failed request`() = runTest {
        fixture.sessions.restore()
        val reference = LegalReference("doc-1", "capture_consent", "ID", "id", "1", "Title")
        reply(200, """{"id":"doc-1","title":"Title","body":"Text"}""")
        reply(404, "{}")
        reply(500, "{}")
        assertEquals("Text", tasks.legalDocument(reference)?.body)
        assertEquals("/api/v1/global/legal/capture_consent?country=ID&locale=id", next().target)
        assertNull(tasks.legalDocument(reference))
        assertTrue(runCatching { tasks.legalDocument(reference) }.exceptionOrNull() is ApiException.Rejected)
    }

    @Test
    fun `a reservation holds its slot only while the server state and time allow it`() {
        val held = BundleFixture.reservation
        assertTrue(held.holdsSlot(BundleFixture.now))
        assertTrue(held.copy(state = "ACTIVE").holdsSlot(BundleFixture.now))
        assertFalse(held.holdsSlot(held.expiresAt))
        for (state in listOf("SUBMITTED", "CLOSED", "EXPIRED", "RELEASED_BY_USER", "REVOKED_BY_OPS", "NEW_STATE")) {
            assertFalse(state, held.copy(state = state).holdsSlot(BundleFixture.now))
        }
        val badTime = reservation.replace("2027-01-01", "soon")
        assertTrue(runCatching { wireJson.decodeFromString<Reservation>(badTime) }.exceptionOrNull() is SerializationException)
    }
}
