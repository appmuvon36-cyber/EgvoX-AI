package ai.egvox.capture.core.earnings

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.json
import java.time.Instant
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class EarningsApiTest {
    @get:Rule val fixture = ApiFixture()
    private val payouts by lazy { PayoutApi(fixture.api) }

    private fun reply(status: Int, body: String) = fixture.server.enqueue(json(status, body))
    private fun next() = fixture.server.takeRequest()

    @Test
    fun `balances and history are read as the contract writes them`() = runTest {
        fixture.sessions.restore()
        reply(200, """{"id":"d1","install_id":"i","model":"m","last_seen_at":"x"}""")
        reply(200, """{"balances":[{"region":"indonesia","currency":"IDR","pending":{"recordings":2,"net_minor":100,"recordings_without_amount":1},
            "approved":{"recordings":0,"net_minor":0,"recordings_without_amount":0},"available_minor":-500,"payout_in_progress_minor":0,"paid_minor":7}]}""")
        reply(200, """{"items":[{"id":"e1","kind":"adjustment","created_at":"2026-12-28T00:00:00.000Z","work_order_id":"w","review_id":"v",
            "dispute_id":"p","price_basis":"clip","units_milli":1000,"direction":"reversal","currency":"IDR","gross_minor":200,"deductions_minor":20,
            "net_minor":180,"status":"reversed","reason":"adjustment_by_finance","batch_files":2,
            "recordings":[{"id":"r1","task_title":"Task","state":"REJECTED"}]}],"next_cursor":"n"}""")
        reply(200, """{"items":[],"next_cursor":null}""")
        val earnings = EarningsApi(fixture.api, DeviceSession(DeviceRegistrar(DeviceApi(fixture.api)) {
            DeviceInput("i", "android", "m", "16", "0.1.0", DeviceCapabilities(emptyList(), false, emptyList()))
        }))

        val balance = earnings.balances().single()
        assertEquals(-500, balance.availableMinor)
        assertEquals(1, balance.pending.withoutAmount)
        val page = earnings.page()
        val entry = page.items.single()
        assertTrue(entry.adjustment && entry.reversal && entry.hasAmount)
        assertNull(earnings.page(page.nextCursor).nextCursor)

        next()
        assertEquals("/api/v1/capture/earnings/summary", next().target)
        assertEquals("/api/v1/capture/earnings", next().target)
        assertEquals("/api/v1/capture/earnings?cursor=n", next().target)
    }

    @Test
    fun `payouts use the routes of the region`() = runTest {
        fixture.sessions.restore()
        reply(200, """{"region":"indonesia","currency":"IDR","payable_minor":1050050,"payout_pending_minor":0,"min_amount_minor":1000000,
            "payout_hold_until":"2027-01-02T03:04:05.123456+00:00","open_payout_id":null,"eligible":false,"reason":"R","reason_code":"destination_cooling_off"}""")
        reply(200, """{"items":[{"id":"a","region":"indonesia","provider":"midtrans","status":"pending","display_hint":"BCA ••••1234"}],"provider":"midtrans"}""")
        reply(200, """{"items":[{"id":"p","currency":"IDR","amount_minor":1000000,"status":"queued","decided_reason":null,
            "created_at":"2026-12-28T01:00:00Z","paid_at":null},{"id":"q","currency":"IDR","amount_minor":1,"status":"reversed","created_at":"2026-12-28T01:00:00+00:00"}]}""")
        reply(201, """{"id":"p","status":"queued","replayed":true}""")
        reply(200, """{"id":"p","status":"cancelled"}""")

        val eligibility = payouts.eligibility("indonesia")
        assertEquals(Instant.parse("2027-01-02T03:04:05.123456Z"), eligibility.holdUntil)
        assertEquals("whole rupiah", 1_050_000, eligibility.highestMinor)
        assertEquals(1_000_000, eligibility.lowestMinor)
        assertFalse(payouts.accounts("indonesia").single().active)
        val (open, returned) = payouts.payouts("indonesia")
        assertTrue(open.canCancel && !open.returned && returned.returned)
        payouts.request("indonesia", 1_000_000, "key-12345")
        payouts.cancel("indonesia", "p")

        repeat(3) { next() }
        val request = next()
        assertEquals("POST /api/v1/payments/indonesia/payouts", "${request.method} ${request.target}")
        assertEquals("key-12345", request.headers["Idempotency-Key"])
        assertEquals("""{"amount_minor":1000000}""", request.body!!.utf8())
        assertEquals("/api/v1/payments/indonesia/payouts/p/cancel", next().target)
    }
}
