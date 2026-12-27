package ai.egvox.capture.ui.shell

import ai.egvox.capture.R
import ai.egvox.capture.core.account.VerificationStatus
import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatInstant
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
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
) {
    val state by model.state.collectAsStateWithLifecycle()
    val taskState by tasks.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { tasks.refresh() }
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
        DeviceCard(device, onRegisterDevice)
        if (snapshot != null) VerificationCard(statusOf(snapshot.verification))
    }
}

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
                Text(stringResource(R.string.device_registered), style = MaterialTheme.typography.titleMedium)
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
