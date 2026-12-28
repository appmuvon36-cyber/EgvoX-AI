package ai.egvox.capture

/** Earnings and payouts as the C11 contract and the existing payout routes describe them. Exists only in tests. */
class FakeEarnings(private val backend: FakeBackend) {
    var available = 125_000_000L
    var withoutAmount = 0
    var eligible = true
    var reasonCode: String? = null
    var payoutStatus: String? = null

    /** The next answers to commands instead of carrying them out. */
    val answers = ArrayDeque<Pair<Int, String>>()

    init {
        backend.dynamic["GET /api/v1/capture/earnings/summary"] = {
            200 to """{"balances":[{"region":"indonesia","currency":"IDR",
                "pending":{"recordings":2,"net_minor":4500000,"recordings_without_amount":$withoutAmount},
                "approved":{"recordings":1,"net_minor":2250000,"recordings_without_amount":0},
                "available_minor":$available,"payout_in_progress_minor":10000000,"paid_minor":50000000}]}"""
        }
        backend.dynamic["GET /api/v1/capture/earnings"] = {
            200 to """{"items":[
                ${entry("e1", "released", "earning", null)},
                ${entry("e2", "reversed", "reversal", "adjustment_by_finance", kind = "adjustment")},
                ${entry("e3", "release_waiting", "earning", "release_waiting", recordings = 2)},
                ${entry("e4", "not_payable", "none", "nothing_accepted", units = 0)}],"next_cursor":null}"""
        }
        backend.dynamic["GET $PAYOUTS/eligibility"] = {
            200 to """{"currency":"IDR","payable_minor":125000050,"min_amount_minor":5000000,"eligible":$eligible,
                "reason":"Server sentence","payout_hold_until":"2027-01-02T03:04:05+00:00","reason_code":${reasonCode?.let { "\"$it\"" }}}"""
        }
        backend.replies["GET /api/v1/payments/indonesia/payout-accounts"] =
            200 to """{"items":[{"id":"a","status":"active","display_hint":"BCA ••••1234"}],"provider":"midtrans"}"""
        backend.dynamic["GET $PAYOUTS"] = {
            200 to """{"items":[${listOfNotNull(
                payoutStatus?.let { payout("p2", it) },
                payout("p1", "rejected", "\"The account name does not match.\""),
            ).joinToString(",")}]}"""
        }
        command("POST $PAYOUTS") {
            payoutStatus = "queued"
            eligible = false
            reasonCode = "payout_open"
        }
        command("POST $PAYOUTS/p2/cancel") {
            payoutStatus = "cancelled"
            eligible = true
            reasonCode = null
        }
    }

    private fun command(route: String, change: () -> Unit) {
        backend.dynamic[route] = {
            answers.removeFirstOrNull() ?: run {
                change()
                200 to """{"id":"p2","status":"ok"}"""
            }
        }
    }

    private fun payout(id: String, status: String, reason: String = "null") =
        """{"id":"$id","currency":"IDR","amount_minor":10000000,"status":"$status","decided_reason":$reason,"created_at":"2026-12-28T01:00:00+00:00"}"""

    private fun entry(id: String, status: String, direction: String, reason: String?, kind: String = "acceptance", recordings: Int = 1, units: Int = 1500) =
        """{"id":"$id","kind":"$kind","created_at":"2026-12-28T0${id.last()}:00:00.000Z","price_basis":"clip","units_milli":$units,
            "direction":"$direction","currency":"IDR","gross_minor":2500000,"deductions_minor":250000,"net_minor":2250000,"status":"$status",
            "reason":${reason?.let { "\"$it\"" }},"batch_files":$recordings,
            "recordings":[${(1..recordings).joinToString(",") { """{"id":"r$id$it","task_title":"Synthetic task $id","state":"ACCEPTED"}""" }}]}"""

    companion object {
        const val PAYOUTS = "/api/v1/payments/indonesia/payouts"
        const val AMOUNT = "50000"
    }
}
