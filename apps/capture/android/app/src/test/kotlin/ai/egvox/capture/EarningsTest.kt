package ai.egvox.capture

import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import androidx.annotation.StringRes
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Balances, history and withdrawals, against answers with the shapes of the C11 contract and the payout routes. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class, qualifiers = "en-w411dp-h891dp")
class EarningsTest {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val earnings = FakeEarnings(backend)
    private val request = "POST ${FakeEarnings.PAYOUTS}"
    private lateinit var container: AppContainer

    @After fun stop() = scope.cancel()

    private fun text(@StringRes id: Int, vararg arguments: Any) =
        ApplicationProvider.getApplicationContext<Application>().getString(id, *arguments)

    private fun waitFor(text: String) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }

    private fun waitFor(@StringRes id: Int) = waitFor(text(id))
    private fun absent(@StringRes id: Int) = compose.onNodeWithText(text(id)).assertDoesNotExist()
    private fun button(@StringRes id: Int) = compose.onNode(hasText(text(id)) and hasClickAction() and !hasAnyAncestor(isDialog()))
    private fun list(text: String) = compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text))

    private fun tap(@StringRes id: Int) {
        compose.waitUntil(10_000) { runCatching { button(id).assertIsEnabled() }.isSuccess }
        runCatching { button(id).performScrollTo() }
        button(id).performClick()
    }

    private fun confirm(@StringRes id: Int) =
        compose.onNode(hasText(text(id)) and hasClickAction() and hasAnyAncestor(isDialog())).performClick()

    private fun open() {
        container = testContainer(backend, FakePlatform(), scope)
        container.start()
        runBlocking {
            container.sessions.state.first { it is AuthState.SignedOut }
            container.sessions.signIn("user-a@example.com", "password")
            container.account.first { it != null }
        }
        compose.setContent { CaptureTheme { CaptureRoot(container) } }
        waitFor(R.string.device_registered)
    }

    private fun openEarnings() {
        open()
        compose.onNodeWithText(text(R.string.nav_earnings)).performClick()
        waitFor(R.string.earnings_history)
    }

    private fun openWithdraw() {
        openEarnings()
        tap(R.string.earnings_withdraw)
        waitFor(R.string.withdraw_history)
    }

    private fun type(amount: String) = compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement(amount)

    @Test
    fun `home opens the balance, and an entry explains its amount and its decision`() {
        open()
        waitFor(R.string.home_balance_available)
        compose.onNodeWithText(formatMoney(125_000_000, "IDR"), substring = true).performScrollTo().performClick()
        waitFor(R.string.earnings_history)
        list("Synthetic task e2")
        compose.onNodeWithText(formatMoney(-2_250_000, "IDR"), substring = true).assertExists()
        compose.onNodeWithText("Synthetic task e2", substring = true).performClick()
        waitFor(R.string.earnings_detail_title)
        waitFor(R.string.earnings_net_reversed)
        waitFor(R.string.earnings_reason_adjustment_by_finance)
        absent(R.string.earnings_net)
        tap(R.string.earnings_view_decision)
        compose.waitUntil(10_000) { backend.requests.any { it == "GET /api/v1/capture/recordings/re21" } }
    }

    @Test
    fun `an estimate that leaves recordings out shows no amount, and an empty balance stays off home`() {
        earnings.available = 0
        earnings.withoutAmount = 1
        openEarnings()
        compose.onNodeWithText(text(R.string.earnings_without_amount, "1"), substring = true).assertExists()
        compose.onNodeWithText(formatMoney(4_500_000, "IDR"), substring = true).assertDoesNotExist()
        waitFor(formatMoney(2_250_000, "IDR"))
        compose.onNodeWithText(text(R.string.nav_home)).performClick()
        waitFor(R.string.device_registered)
        absent(R.string.home_balance_available)
    }

    @Test
    fun `without a network the last balance stays readable but cannot be withdrawn`() {
        openEarnings()
        compose.waitUntil(10_000) { runCatching { button(R.string.earnings_withdraw).assertIsEnabled() }.isSuccess }
        backend.offline = true
        container.account.value!!.earnings.refresh()
        waitFor(R.string.status_offline_title)
        compose.onNodeWithText(formatMoney(125_000_000, "IDR"), substring = true).assertExists()
        button(R.string.earnings_withdraw).assertIsNotEnabled()
    }

    @Test
    fun `older entries follow, and stay after a refresh that changes nothing`() {
        val first = backend.dynamic.getValue("GET /api/v1/capture/earnings")().second.replace("\"next_cursor\":null", "\"next_cursor\":\"n\"")
        val older = first.replace("\"e", "\"o").replace("\"next_cursor\":\"n\"", "\"next_cursor\":null").replace("task e", "task o")
        val pages = ArrayDeque(listOf(first, older))
        backend.dynamic["GET /api/v1/capture/earnings"] = { 200 to (pages.removeFirstOrNull() ?: first) }
        open()
        val model = container.account.value!!.earnings
        compose.waitUntil(10_000) { model.state.value.confirmed }
        assertEquals("n", model.state.value.nextCursor)
        model.more()
        compose.waitUntil(10_000) { model.state.value.history.size == 8 }
        assertNull(model.state.value.nextCursor)
        model.refresh()
        compose.waitUntil(10_000) { !model.state.value.refreshing }
        assertEquals(8, model.state.value.history.size)
    }

    @Test
    fun `amounts are checked before the question, and one tap sends one request`() {
        openWithdraw()
        for ((typed, problem) in listOf(
            "" to text(R.string.withdraw_amount_low, formatMoney(5_000_000, "IDR")),
            "49999" to text(R.string.withdraw_amount_low, formatMoney(5_000_000, "IDR")),
            "1250001" to text(R.string.withdraw_amount_high, formatMoney(125_000_000, "IDR")),
            "50000.5" to text(R.string.withdraw_amount_whole),
        )) {
            type(typed)
            tap(R.string.earnings_withdraw)
            compose.waitUntil(10_000) {
                compose.onAllNodes(hasText(problem, substring = true), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
            }
        }
        assertNull(backend.bodies[request])
        type(FakeEarnings.AMOUNT)
        tap(R.string.earnings_withdraw)
        waitFor(text(R.string.withdraw_confirm_title, formatMoney(5_000_000, "IDR")))
        confirm(R.string.earnings_withdraw)
        waitFor(R.string.withdraw_requested)
        waitFor(R.string.withdraw_block_open)
        assertEquals("""{"amount_minor":5000000}""", backend.bodies[request])

        tap(R.string.withdraw_cancel)
        confirm(R.string.withdraw_cancel)
        waitFor(R.string.withdraw_status_cancelled)
        absent(R.string.withdraw_requested)
        assertEquals(1, backend.keys.getValue(request).size)
    }

    @Test
    fun `an unanswered request is repeated with its key, and a refused one is not`() {
        openWithdraw()
        fun send() {
            tap(R.string.earnings_withdraw)
            waitFor(text(R.string.withdraw_confirm_title, formatMoney(5_000_000, "IDR")))
            confirm(R.string.earnings_withdraw)
        }
        type(FakeEarnings.AMOUNT)
        earnings.answers += 503 to "{}"
        earnings.answers += 409 to """{"error":{"code":"conflict","message":"Server sentence"}}"""
        send()
        compose.waitUntil(10_000) { backend.keys[request]?.size == 1 }
        send()
        waitFor(R.string.withdraw_block_other)
        compose.onNodeWithText("Server sentence", substring = true).assertDoesNotExist()
        send()
        waitFor(R.string.withdraw_requested)
        val (first, second, third) = backend.keys.getValue(request)
        assertEquals(first, second)
        assertNotEquals(second, third)
    }

    @Test
    fun `a withdrawal that moved on can no longer be cancelled`() {
        earnings.payoutStatus = "queued"
        earnings.eligible = false
        earnings.reasonCode = "payout_open"
        openWithdraw()
        earnings.answers += 409 to """{"error":{"code":"conflict","message":"Server sentence"}}"""
        tap(R.string.withdraw_cancel)
        earnings.payoutStatus = "approved"
        confirm(R.string.withdraw_cancel)
        waitFor(R.string.withdraw_changed)
        waitFor(R.string.withdraw_status_approved)
        absent(R.string.withdraw_cancel)
    }

    @Test
    fun `an account that may not withdraw is sent to the web`() {
        backend.dynamic["GET ${FakeEarnings.PAYOUTS}/eligibility"] = { 403 to """{"error":{"code":"forbidden","message":"Server sentence"}}""" }
        openEarnings()
        tap(R.string.earnings_withdraw)
        waitFor(R.string.withdraw_block_other)
        waitFor(R.string.verification_action_web)
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
    }
}
