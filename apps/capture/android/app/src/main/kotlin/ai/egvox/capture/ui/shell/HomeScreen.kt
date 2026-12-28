package ai.egvox.capture.ui.shell

import ai.egvox.capture.R
import ai.egvox.capture.core.account.VerificationStatus
import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.device.PhoneMatch
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.earnings.EarningsModel
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.production.ArrivedCard
import ai.egvox.capture.ui.tasks.ActiveTask
import ai.egvox.capture.ui.tasks.EmptyTasks
import ai.egvox.capture.ui.tasks.ListProblem
import ai.egvox.capture.ui.tasks.TasksModel
import ai.egvox.capture.ui.tasks.rememberNow
import ai.egvox.capture.ui.theme.BrandGradientBrush
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.ui.theme.Tone
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.upload.Uploads
import ai.egvox.capture.upload.allows
import java.time.Instant

@Composable
fun HomeScreen(
    model: HomeModel,
    email: String,
    device: DeviceState,
    onRegisterDevice: () -> Unit,
    onAccount: () -> Unit,
    modifier: Modifier = Modifier,
    tasks: TasksModel,
    onTask: (String) -> Unit,
    onPrepare: (String) -> Unit,
    recordings: List<RecordingLog>,
    uploads: Uploads,
    justSignedIn: Boolean,
    onUploads: () -> Unit,
    onRecording: (String) -> Unit,
    earnings: EarningsModel,
    onEarnings: () -> Unit,
) {
    val state by model.state.collectAsStateWithLifecycle()
    val taskState by tasks.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) {
        tasks.refresh()
        uploads.refresh()
        earnings.refresh()
    }
    val now by rememberNow()
    val snapshot = state.snapshot
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        Header(name = snapshot?.displayName?.let { stringResource(R.string.home_greeting, it) } ?: email, onAccount = onAccount)
        val error = state.error
        if (error is ApiException.Offline && snapshot != null) {
            Notice(
                stringResource(R.string.status_offline_title),
                body = stringResource(
                    R.string.status_offline_body,
                    formatInstant(Instant.ofEpochMilli(snapshot.savedAtEpochMillis)),
                ),
                tone = CaptureTheme.colors.info,
                actionLabel = stringResource(R.string.action_retry),
                onAction = model::refresh,
            )
        } else if (error != null) {
            ErrorNotice(error, model::refresh)
        }
        if (state.refreshing && snapshot == null) LoadingCard()
        // The account request reports the same lost connection, so it is not said twice.
        if (taskState.error !is ApiException.Offline || state.error == null) ListProblem(taskState, tasks::refresh)
        val reserved = taskState.reserved(now)
        if (reserved != null) {
            ActiveTask(reserved, onOpen = { onTask(reserved.id) }, onPrepare = { onPrepare(reserved.id) })
        } else if (taskState.saved?.value?.isEmpty() == true) {
            EmptyTasks()
        }
        UploadsCard(recordings, uploads, justSignedIn && device is DeviceState.Registered, onUploads)
        LatestDecisions(uploads, onRecording)
        BalanceCard(earnings, onEarnings)
        DeviceCard(device, onRegisterDevice)
        if (snapshot != null) VerificationCard(statusOf(snapshot.verification))
    }
}

/** Only while something is on its way. After signing in again it first says that nothing was lost (SEC-APP-9). */
@Composable
private fun UploadsCard(recordings: List<RecordingLog>, uploads: Uploads, restored: Boolean, onOpen: () -> Unit) {
    val state by uploads.state.collectAsStateWithLifecycle()
    val pending = recordings.filter { it.state.sent }
    if (pending.isEmpty()) return
    if (restored && state.foundPending) {
        return Notice(
            stringResource(R.string.pending_restored_title),
            body = stringResource(R.string.pending_restored_body, pending.size.toString()),
            tone = CaptureTheme.colors.info,
            icon = CaptureIcons.Info,
            actionLabel = stringResource(R.string.signout_open_uploads),
            onAction = onOpen,
        )
    }
    val waiting = pending.count {
        it.state == RecordingState.UPLOAD_QUEUED && state.network != PhoneReadings.Network.NONE && !state.allows(it)
    }
    CaptureCard {
        Text(stringResource(R.string.home_uploads), style = MaterialTheme.typography.titleMedium)
        when {
            waiting > 0 -> SecondaryText(stringResource(R.string.home_uploads_waiting_wifi, waiting.toString()))
            pending.any { it.canRetry } ->
                StatusBadge(stringResource(R.string.upload_state_retry), CaptureTheme.colors.warning, CaptureIcons.Alert)
            pending.any { it.state == RecordingState.UPLOAD_FAILED } ->
                StatusBadge(stringResource(R.string.upload_state_unsendable), CaptureTheme.colors.danger, CaptureIcons.Alert)
            pending.any { it.state == RecordingState.UPLOADING } ->
                StatusBadge(stringResource(R.string.upload_state_uploading), CaptureTheme.colors.info, CaptureIcons.Up)
            pending.all { it.state == RecordingState.UPLOADED } ->
                StatusBadge(stringResource(R.string.upload_state_verifying), CaptureTheme.colors.info, CaptureIcons.Pending)
            pending.all { it.state == RecordingState.UPLOAD_PAUSED || it.state == RecordingState.UPLOADED } ->
                StatusBadge(stringResource(R.string.upload_state_paused), CaptureTheme.colors.warning, CaptureIcons.Pause)
            else -> StatusBadge(stringResource(R.string.upload_state_waiting), CaptureTheme.colors.info, CaptureIcons.Pending)
        }
        SecondaryButton(stringResource(R.string.signout_open_uploads), onOpen)
    }
}

/** The newest results of human QA. Nothing is shown before there is one. */
@Composable
private fun LatestDecisions(uploads: Uploads, onOpen: (String) -> Unit) {
    val state by uploads.state.collectAsStateWithLifecycle()
    // UTC times of one format sort as text.
    val decided = state.history.orEmpty().filter { it.state in DECIDED }.sortedByDescending { it.updatedAt }.take(LATEST)
    if (decided.isEmpty()) return
    Text(
        stringResource(R.string.home_latest_qa),
        style = MaterialTheme.typography.titleMedium,
        modifier = Modifier.semantics { heading() },
    )
    for (recording in decided) ArrivedCard(recording) { onOpen(recording.id) }
}

/** Only money that is really there. Estimates stay in the earnings section. */
@Composable
private fun BalanceCard(earnings: EarningsModel, onOpen: () -> Unit) {
    val state by earnings.state.collectAsStateWithLifecycle()
    val balance = state.balances.firstOrNull()?.takeIf { it.availableMinor != 0L } ?: return
    CaptureCard(Modifier.clip(MaterialTheme.shapes.medium).clickable(role = Role.Button, onClick = onOpen)) {
        LabelledRow(stringResource(R.string.home_balance_available)) {
            Text(formatMoney(balance.availableMinor, balance.currency), style = MaterialTheme.typography.titleMedium)
        }
    }
}

private val DECIDED = setOf("ACCEPTED", "REVISION_REQUIRED", "REJECTED")
private const val LATEST = 3

/** An older app version may read a snapshot written by a newer one. */
private fun statusOf(name: String) =
    VerificationStatus.entries.firstOrNull { it.name == name } ?: VerificationStatus.UNKNOWN

@Composable
private fun Header(name: String, onAccount: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(MaterialTheme.shapes.medium)
            .background(BrandGradientBrush)
            .padding(EgvoxTokens.Space.Lg),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // White text is readable only on the first part of the gradient, so the name wraps before it.
        Text(
            name,
            style = MaterialTheme.typography.titleLarge,
            color = EgvoxTokens.Light.OnGradient,
            modifier = Modifier.weight(EgvoxTokens.BrandGradient.TextMaxPosition).semantics { heading() },
        )
        Row(
            Modifier.weight(1 - EgvoxTokens.BrandGradient.TextMaxPosition),
            horizontalArrangement = Arrangement.End,
        ) {
            IconButton(
                onClick = onAccount,
                modifier = Modifier.background(MaterialTheme.colorScheme.surface, MaterialTheme.shapes.small),
            ) {
                Icon(
                    CaptureIcons.Account,
                    contentDescription = stringResource(R.string.nav_account),
                    tint = MaterialTheme.colorScheme.onSurface,
                )
            }
        }
    }
}

@Composable
private fun DeviceCard(device: DeviceState, onRetry: () -> Unit) {
    when (device) {
        DeviceState.Unregistered, DeviceState.Registering ->
            CaptureCard { ProgressRow(stringResource(R.string.device_register_progress)) }
        is DeviceState.Registered -> CaptureCard {
            Row(
                horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(CaptureIcons.Check, contentDescription = null, tint = CaptureTheme.colors.success.text)
                Column {
                    Text(stringResource(R.string.device_registered), style = MaterialTheme.typography.titleMedium)
                    (device.phone as? PhoneMatch.Listed)?.let { SecondaryText(it.model.fullName) }
                }
            }
        }
        is DeviceState.Failed -> Notice(
            stringResource(R.string.device_register_failed_title),
            body = if (device.error is ApiException.Offline) {
                stringResource(R.string.device_register_failed_body)
            } else {
                stringResource(R.string.error_server_body, (device.error as? ApiException.Rejected)?.requestId ?: "-")
            },
            tone = CaptureTheme.colors.warning,
            actionLabel = stringResource(R.string.action_retry),
            onAction = onRetry,
        )
    }
}

@Composable
private fun VerificationCard(status: VerificationStatus) {
    val links = LocalUriHandler.current
    CaptureCard {
        Text(stringResource(R.string.verification_title), style = MaterialTheme.typography.titleMedium)
        StatusBadge(
            stringResource(status.label()),
            status.tone(),
            status.icon(),
        )
        if (status != VerificationStatus.APPROVED) {
            Text(
                stringResource(R.string.verification_why),
                style = MaterialTheme.typography.bodyMedium,
                color = CaptureTheme.colors.textSecondary,
            )
            SecondaryButton(stringResource(R.string.verification_action_web), { links.openUri(WebLinks.VERIFICATION) })
        }
    }
}

@StringRes
private fun VerificationStatus.label(): Int = when (this) {
    VerificationStatus.NOT_STARTED -> R.string.verification_not_started
    VerificationStatus.SUBMITTED -> R.string.verification_submitted
    VerificationStatus.UNDER_REVIEW -> R.string.verification_under_review
    VerificationStatus.CHANGES_REQUESTED -> R.string.verification_changes_requested
    VerificationStatus.APPROVED -> R.string.verification_approved
    VerificationStatus.REJECTED -> R.string.verification_rejected
    VerificationStatus.SUSPENDED -> R.string.verification_suspended
    VerificationStatus.EXPIRED -> R.string.verification_expired
    VerificationStatus.UNKNOWN -> R.string.verification_unknown
}

/** The warning triangle is only for states where something is wrong. */
private fun VerificationStatus.icon(): ImageVector = when (this) {
    VerificationStatus.APPROVED -> CaptureIcons.Check
    VerificationStatus.CHANGES_REQUESTED, VerificationStatus.REJECTED,
    VerificationStatus.SUSPENDED, VerificationStatus.EXPIRED,
    -> CaptureIcons.Alert
    VerificationStatus.NOT_STARTED, VerificationStatus.SUBMITTED,
    VerificationStatus.UNDER_REVIEW, VerificationStatus.UNKNOWN,
    -> CaptureIcons.Pending
}

@Composable
private fun VerificationStatus.tone(): Tone = when (this) {
    VerificationStatus.APPROVED -> CaptureTheme.colors.success
    VerificationStatus.REJECTED, VerificationStatus.SUSPENDED -> CaptureTheme.colors.danger
    VerificationStatus.CHANGES_REQUESTED, VerificationStatus.EXPIRED -> CaptureTheme.colors.warning
    else -> CaptureTheme.colors.info
}
