package ai.egvox.capture.ui.earnings

import ai.egvox.capture.R
import ai.egvox.capture.core.earnings.Balance
import ai.egvox.capture.core.earnings.Earning
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.MessageScreen
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.formatVolume
import ai.egvox.capture.ui.production.ServerStatusBadge
import ai.egvox.capture.ui.tasks.OfflineNotice
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.tasks.priceBasisText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.ui.theme.Tone
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** The wallet of the account, what Capture adds to it, and where that came from (FR-C-70 to 74). */
@Composable
fun EarningsScreen(model: EarningsModel, onOpen: (id: String) -> Unit, onWithdraw: (region: String) -> Unit, modifier: Modifier = Modifier) {
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { model.refresh() }
    val links = LocalUriHandler.current
    val saved = state.saved
    val error = state.error
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        item { Title(R.string.earnings_title) }
        if (error != null && !(saved == null && error.missing)) {
            item { if (error is ApiException.Offline && saved != null) OfflineNotice(saved, model::refresh) else ErrorNotice(error, model::refresh) }
        }
        if (saved == null) {
            if (error == null) items(2) { LoadingCard() }
            // A server from before C11 does not know the route.
            if (error != null && error.missing) {
                item { MessageScreen(stringResource(R.string.feature_unavailable_title), stringResource(R.string.feature_unavailable_body), Modifier.fillParentMaxHeight(0.7f)) }
            }
            return@LazyColumn
        }
        for (balance in state.balances) {
            item(key = balance.region) { Wallet(balance, named = state.balances.size > 1, state.canWithdraw) { onWithdraw(balance.region) } }
            if (balance.pending.recordings > 0 || balance.approved.recordings > 0) {
                item(key = "capture-${balance.region}") { FromCapture(balance, named = state.balances.size > 1) }
            }
        }
        item { Title(R.string.earnings_history, section = true) }
        if (state.history.isEmpty()) {
            item {
                CaptureCard {
                    Text(stringResource(R.string.earnings_empty_title), style = MaterialTheme.typography.titleMedium)
                    SecondaryText(stringResource(R.string.earnings_empty_body))
                }
            }
        }
        items(state.history, key = { it.id }) { EarningCard(it) { onOpen(it.id) } }
        state.moreError?.let { item { ErrorNotice(it, model::more) } }
        if (state.loadingMore) {
            item { ProgressRow(stringResource(R.string.status_loading)) }
        } else if (state.nextCursor != null && state.moreError == null) {
            item { SecondaryButton(stringResource(R.string.earnings_more), model::more, Modifier.fillMaxWidth()) }
        }
        item { SecondaryButton(stringResource(R.string.earnings_referral), { links.openUri(WebLinks.REFERRAL) }, Modifier.fillMaxWidth()) }
    }
}

private val ApiException.missing get() = this is ApiException.Rejected && status == 404

@Composable
private fun Title(@StringRes text: Int, section: Boolean = false) = Text(
    stringResource(text),
    style = if (section) MaterialTheme.typography.titleMedium else MaterialTheme.typography.titleLarge,
    modifier = Modifier.semantics { heading() },
)

/** The whole account. What Capture still expects has a card of its own, because the two may not be added up. */
@Composable
private fun Wallet(balance: Balance, named: Boolean, canWithdraw: Boolean, onWithdraw: () -> Unit) = CaptureCard {
    CardTitle(R.string.earnings_account, balance.currency.takeIf { named })
    Text(stringResource(R.string.earnings_available), style = MaterialTheme.typography.bodyMedium)
    Text(formatMoney(balance.availableMinor, balance.currency), style = MaterialTheme.typography.headlineMedium)
    if (balance.availableMinor < 0) SecondaryText(stringResource(R.string.earnings_negative_note))
    SecondaryText(stringResource(R.string.earnings_account_note))
    if (balance.payoutInProgressMinor > 0) AmountRow(R.string.earnings_in_progress, balance.payoutInProgressMinor, balance.currency)
    if (balance.paidMinor > 0) AmountRow(R.string.earnings_paid, balance.paidMinor, balance.currency)
    PrimaryButton(stringResource(R.string.earnings_withdraw), onWithdraw, enabled = canWithdraw)
}

@Composable
private fun FromCapture(balance: Balance, named: Boolean) = CaptureCard {
    CardTitle(R.string.earnings_capture, balance.currency.takeIf { named })
    val parts = listOf(R.string.earnings_pending to balance.pending, R.string.earnings_approved to balance.approved).filter { it.second.recordings > 0 }
    parts.forEachIndexed { index, (label, estimate) ->
        if (index > 0) HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
        val partial = estimate.withoutAmount > 0
        LabelledRow(
            stringResource(label),
            detail = {
                SecondaryText(stringResource(R.string.earnings_recordings, estimate.recordings.toString()))
                // A sum that leaves recordings out would look like a total.
                SecondaryText(
                    if (partial) stringResource(R.string.earnings_without_amount, estimate.withoutAmount.toString())
                    else stringResource(R.string.earnings_estimate_note),
                )
            },
        ) { if (!partial) Text(formatMoney(estimate.netMinor, balance.currency), style = MaterialTheme.typography.titleMedium) }
    }
}

@Composable
private fun CardTitle(@StringRes text: Int, currency: String?) = Text(
    listOfNotNull(stringResource(text), currency).joinToString(" · "),
    style = MaterialTheme.typography.titleMedium,
    modifier = Modifier.semantics { heading() },
)

@Composable
private fun AmountRow(@StringRes label: Int, minor: Long, currency: String) =
    LabelledRow(stringResource(label)) { Text(formatMoney(minor, currency), style = MaterialTheme.typography.titleMedium) }

@Composable
private fun EarningCard(earning: Earning, onOpen: () -> Unit) =
    CaptureCard(Modifier.clip(MaterialTheme.shapes.medium).clickable(role = Role.Button, onClick = onOpen)) { Summary(earning) }

/** What the list and the detail both say about an entry. */
@Composable
private fun Summary(earning: Earning) {
    Text(
        earning.recordings.singleOrNull()?.taskTitle
            ?: stringResource(R.string.earnings_recordings, earning.recordings.size.toString()),
        style = MaterialTheme.typography.titleMedium,
    )
    SecondaryText(formatInstant(earning.createdAt))
    if (earning.adjustment) SecondaryText(stringResource(R.string.earnings_adjustment))
    when (earning.status) {
        "not_payable" -> Unit
        "reversed" -> Text(formatMoney(-earning.netMinor, earning.currency), style = MaterialTheme.typography.titleMedium)
        else -> Text(formatMoney(earning.netMinor, earning.currency), style = MaterialTheme.typography.titleMedium)
    }
    if (earning.status == "release_waiting") SecondaryText(stringResource(R.string.earnings_estimate_note))
    EarningBadge(earning.status)
}

@Composable
private fun EarningBadge(status: String) {
    val colors = CaptureTheme.colors
    val neutral = Tone(colors.textSecondary, MaterialTheme.colorScheme.surfaceVariant, colors.borderSubtle)
    val (text, tone, icon) = when (status) {
        "released" -> Triple(R.string.earnings_status_released, colors.success, CaptureIcons.Check)
        "reversed" -> Triple(R.string.earnings_status_reversed, colors.warning, CaptureIcons.Alert)
        "release_waiting" -> Triple(R.string.earnings_status_waiting, colors.info, CaptureIcons.Pending)
        "not_payable" -> Triple(R.string.earnings_status_not_payable, neutral, CaptureIcons.Info)
        else -> Triple(R.string.production_step_active, colors.info, CaptureIcons.Pending)
    }
    StatusBadge(stringResource(text), tone, icon)
}

/** How one amount came about (FR-C-74). */
@Composable
fun EarningScreen(model: EarningsModel, id: String, onBack: () -> Unit, onRecording: (id: String) -> Unit, modifier: Modifier = Modifier) {
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { if (state.saved == null) model.refresh() }
    val earning = state.history.firstOrNull { it.id == id }
    ScreenWithActions(modifier, actions = null) {
        BackHeader(stringResource(R.string.earnings_detail_title), onBack)
        if (earning == null) {
            state.error?.let { ErrorNotice(it, model::refresh) } ?: LoadingCard()
            return@ScreenWithActions
        }
        CaptureCard { Summary(earning) }
        Calculation(earning)
        earning.reason?.let { Reason(it) }
        CaptureCard {
            if (earning.recordings.size > 1) SecondaryText(stringResource(R.string.earnings_shared_amount))
            if (earning.batchFiles > earning.recordings.size) SecondaryText(stringResource(R.string.earnings_other_files))
            earning.recordings.forEachIndexed { index, recording ->
                if (index > 0) HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
                Column(Modifier.padding(vertical = EgvoxTokens.Space.Xs), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm)) {
                    Text(recording.taskTitle, style = MaterialTheme.typography.titleMedium)
                    ServerStatusBadge(recording.state, canSubmit = false)
                    SecondaryButton(stringResource(R.string.earnings_view_decision), { onRecording(recording.id) }, Modifier.fillMaxWidth())
                }
            }
        }
    }
}

@Composable
private fun Calculation(earning: Earning) {
    if (earning.unitsMilli == 0L && !earning.hasAmount) return
    CaptureCard {
        if (earning.unitsMilli > 0) {
            LabelledRow(stringResource(R.string.earnings_units)) {
                // A basis that this app does not know is left out rather than shown as a code.
                Text(priceBasisText(earning.priceBasis)?.let { stringResource(R.string.task_reward_basis, it, formatVolume(earning.unitsMilli)) } ?: formatVolume(earning.unitsMilli))
            }
        }
        if (earning.hasAmount) {
            AmountRow(R.string.earnings_gross, earning.grossMinor, earning.currency)
            AmountRow(R.string.earnings_deductions, earning.deductionsMinor, earning.currency)
            AmountRow(if (earning.reversal) R.string.earnings_net_reversed else R.string.earnings_net, earning.netMinor, earning.currency)
        }
    }
}

@Composable
private fun Reason(code: String) {
    val links = LocalUriHandler.current
    val known = when (code) {
        "release_waiting" -> R.string.earnings_reason_release_waiting
        "adjustment_by_finance" -> R.string.earnings_reason_adjustment_by_finance
        "batch_incomplete" -> R.string.earnings_reason_batch_incomplete
        "milestone_released" -> R.string.earnings_reason_milestone_released
        "nothing_accepted" -> R.string.earnings_reason_nothing_accepted
        "milestone_limit" -> R.string.earnings_reason_milestone_limit
        "no_amount_change" -> R.string.earnings_reason_no_amount_change
        else -> null
    }
    CaptureCard {
        Text(stringResource(known ?: R.string.earnings_reason_other))
        if (known == null) SecondaryButton(stringResource(R.string.settings_help), { links.openUri(WebLinks.HELP) }, Modifier.fillMaxWidth())
    }
}
