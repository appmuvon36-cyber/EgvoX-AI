package ai.egvox.capture.ui.earnings

import ai.egvox.capture.R
import ai.egvox.capture.core.earnings.Eligibility
import ai.egvox.capture.core.earnings.Payout
import ai.egvox.capture.core.earnings.TypedAmount
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.appLocale
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.text.DecimalFormatSymbols
import java.util.Currency

/** Asks EgvoX to pay out. The server says whether that is possible; accounts are only changed on the web. */
@Composable
fun WithdrawScreen(model: WithdrawModel, onBack: () -> Unit, modifier: Modifier = Modifier) {
    val state by model.state.collectAsStateWithLifecycle()
    // Also after a visit to the web, where the payout account may have changed.
    LifecycleResumeEffect(model) {
        model.refresh()
        onPauseOrDispose {}
    }
    var typed by rememberSaveable { mutableStateOf("") }
    /** The amount that was typed when the button was pressed; its problem is shown until the text changes. */
    var checked by rememberSaveable { mutableStateOf(false) }
    var asking by remember { mutableStateOf<Long?>(null) }
    var cancelling by remember { mutableStateOf<Payout?>(null) }
    var requested by remember { mutableIntStateOf(state.requested) }
    LaunchedEffect(state.requested) {
        if (state.requested != requested) typed = ""
        requested = state.requested
    }
    val answer = state.answer
    val eligibility = answer?.eligibility
    val account = answer?.account
    val form = eligibility?.eligible == true && account != null && !state.forbidden
    ScreenWithActions(
        modifier.imePadding(),
        actions = if (!form) null else ({
            PrimaryButton(
                stringResource(R.string.earnings_withdraw),
                {
                    val amount = parse(typed, eligibility)
                    if (amount is TypedAmount.Minor && amount.value in eligibility.lowestMinor..eligibility.highestMinor) asking = amount.value else checked = true
                },
                enabled = state.confirmed,
            )
        }),
    ) {
        BackHeader(stringResource(R.string.earnings_withdraw)) {
            model.leave()
            onBack()
        }
        state.error?.let { ErrorNotice(it, model::refresh) }
        state.actionError?.let { ErrorNotice(it, {}, actionLabel = null) }
        when (state.message) {
            WithdrawModel.Message.REQUESTED ->
                Notice(stringResource(R.string.withdraw_requested), tone = CaptureTheme.colors.success, icon = CaptureIcons.Check)
            WithdrawModel.Message.CHANGED -> Notice(stringResource(R.string.withdraw_changed), tone = CaptureTheme.colors.info, icon = CaptureIcons.Info)
            WithdrawModel.Message.REFUSED -> Blocked(null)
            null -> Unit
        }
        when {
            state.forbidden -> Blocked(null)
            eligibility == null -> if (state.error == null) LoadingCard()
            else -> {
                CaptureCard {
                    LabelledRow(stringResource(R.string.earnings_available)) {
                        Text(formatMoney(eligibility.payableMinor, eligibility.currency), style = MaterialTheme.typography.titleMedium)
                    }
                    if (form) {
                        val problem = if (checked) problem(parse(typed, eligibility), eligibility) else null
                        OutlinedTextField(
                            value = typed,
                            onValueChange = {
                                typed = it.take(MAX_TYPED)
                                checked = false
                            },
                            label = { Text(stringResource(R.string.withdraw_amount, eligibility.currency)) },
                            supportingText = (problem ?: eligibility.minAmountMinor?.let { stringResource(R.string.withdraw_minimum, formatMoney(it, eligibility.currency)) })
                                ?.let { text -> { Text(text, if (problem == null) Modifier else Modifier.semantics { liveRegion = LiveRegionMode.Polite }) } },
                            isError = problem != null,
                            singleLine = true,
                            enabled = !state.acting,
                            keyboardOptions = KeyboardOptions(keyboardType = if (eligibility.decimals == 0) KeyboardType.Number else KeyboardType.Decimal),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        account.displayHint?.let { Text(stringResource(R.string.withdraw_to, it)) }
                        SecondaryText(stringResource(R.string.withdraw_review_note))
                    }
                }
                if (!form) Blocked(eligibility)
            }
        }
        val payouts = answer?.payouts.orEmpty()
        if (payouts.isNotEmpty() && !state.forbidden) {
            Text(stringResource(R.string.withdraw_history), style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            for (payout in payouts) PayoutCard(payout, state.confirmed) { cancelling = payout }
        }
    }
    asking?.let { amount ->
        if (eligibility != null) {
            val note = stringResource(R.string.withdraw_review_note)
            ConfirmDialog(
                stringResource(R.string.withdraw_confirm_title, formatMoney(amount, eligibility.currency)),
                stringResource(R.string.earnings_withdraw),
                onConfirm = {
                    asking = null
                    model.request(amount)
                },
                onDismiss = { asking = null },
                body = listOfNotNull(account?.displayHint?.let { stringResource(R.string.withdraw_to, it) }, note).joinToString("\n\n"),
                destructive = false,
            )
        }
    }
    cancelling?.let { payout ->
        ConfirmDialog(
            stringResource(R.string.withdraw_cancel_title),
            stringResource(R.string.withdraw_cancel),
            onConfirm = {
                cancelling = null
                model.cancel(payout)
            },
            onDismiss = { cancelling = null },
            dismiss = stringResource(R.string.withdraw_cancel_keep),
        )
    }
}

private const val MAX_TYPED = 24
private val Eligibility.scale get() = runCatching { Currency.getInstance(currency).defaultFractionDigits }.getOrDefault(2)
private val Eligibility.decimals get() = if (stepMinor > 1) 0 else scale

private fun parse(text: String, eligibility: Eligibility) = TypedAmount.parse(
    text, DecimalFormatSymbols.getInstance(appLocale()).decimalSeparator, eligibility.decimals, eligibility.scale,
)

@Composable
private fun problem(amount: TypedAmount, eligibility: Eligibility): String? = when {
    amount == TypedAmount.NotWhole -> stringResource(R.string.withdraw_amount_whole)
    amount is TypedAmount.Minor && amount.value > eligibility.highestMinor ->
        stringResource(R.string.withdraw_amount_high, formatMoney(eligibility.highestMinor, eligibility.currency))
    amount !is TypedAmount.Minor || amount.value < eligibility.lowestMinor ->
        stringResource(R.string.withdraw_amount_low, formatMoney(eligibility.lowestMinor, eligibility.currency))
    else -> null
}

/** One reason, by the server's code. The server's own sentence is only in English, so it is not shown. */
@Composable
private fun Blocked(eligibility: Eligibility?) {
    val links = LocalUriHandler.current
    val hold = eligibility?.holdUntil
    val minimum = eligibility?.minAmountMinor
    val (text, web) = when {
        eligibility?.reasonCode == "nothing_payable" -> stringResource(R.string.withdraw_block_nothing) to false
        eligibility?.reasonCode == "payout_account_missing" -> stringResource(R.string.withdraw_block_account) to true
        eligibility?.reasonCode == "destination_cooling_off" && hold != null ->
            stringResource(R.string.withdraw_block_hold, formatDate(hold), formatTime(hold)) to false
        eligibility?.reasonCode == "payout_open" -> stringResource(R.string.withdraw_block_open) to false
        eligibility?.reasonCode == "below_minimum" && minimum != null ->
            stringResource(R.string.withdraw_block_minimum, formatMoney(minimum, eligibility.currency)) to false
        else -> stringResource(R.string.withdraw_block_other) to true
    }
    Notice(
        text,
        tone = CaptureTheme.colors.info,
        icon = CaptureIcons.Info,
        actionLabel = if (web) stringResource(R.string.verification_action_web) else null,
        onAction = { links.openUri(WebLinks.PAYOUTS) },
    )
}

@Composable
private fun PayoutCard(payout: Payout, enabled: Boolean, onCancel: () -> Unit) = CaptureCard {
    Text(formatMoney(payout.amountMinor, payout.currency), style = MaterialTheme.typography.titleMedium)
    SecondaryText(formatInstant(payout.createdAt))
    val colors = CaptureTheme.colors
    val (text, tone, icon) = when (payout.status) {
        "requested", "queued" -> Triple(R.string.withdraw_status_review, colors.info, CaptureIcons.Pending)
        "approved" -> Triple(R.string.withdraw_status_approved, colors.info, CaptureIcons.Check)
        "pending_provider" -> Triple(R.string.withdraw_status_sending, colors.info, CaptureIcons.Pending)
        "paid" -> Triple(R.string.withdraw_status_paid, colors.success, CaptureIcons.Check)
        "rejected" -> Triple(R.string.withdraw_status_rejected, colors.danger, CaptureIcons.Cross)
        "failed" -> Triple(R.string.withdraw_status_failed, colors.warning, CaptureIcons.Alert)
        "cancelled" -> Triple(R.string.withdraw_status_cancelled, colors.info, CaptureIcons.Cross)
        "reversed" -> Triple(R.string.withdraw_status_returned, colors.warning, CaptureIcons.Alert)
        else -> Triple(R.string.production_step_active, colors.info, CaptureIcons.Pending)
    }
    StatusBadge(stringResource(text), tone, icon)
    if (payout.status == "paid") payout.paidAt?.let { SecondaryText(formatInstant(it)) }
    if (payout.status == "rejected") payout.decidedReason?.let { Text(it) }
    if (payout.returned) SecondaryText(stringResource(R.string.withdraw_returned_note))
    if (payout.canCancel) SecondaryButton(stringResource(R.string.withdraw_cancel), onCancel, Modifier.fillMaxWidth(), enabled = enabled)
}
