package ai.egvox.capture.ui.components

import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.ui.theme.BrandGradientBrush
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.ui.theme.Tone
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.delay

@Composable
fun PrimaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = MaterialTheme.shapes.small,
        colors = ButtonDefaults.buttonColors(
            disabledContainerColor = CaptureTheme.colors.actionDisabled,
            disabledContentColor = CaptureTheme.colors.onActionDisabled,
        ),
        modifier = modifier.fillMaxWidth().heightIn(min = EgvoxTokens.Size.PrimaryButton),
    ) { Text(text, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center) }
}

/** The one action a screen exists for. Only here may a button carry the brand gradient (CAPTURE_UI_UX_SPEC.md §2.3). */
@Composable
fun GradientButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    if (!enabled) return PrimaryButton(text, onClick, modifier, enabled = false)
    Button(
        onClick = onClick,
        shape = MaterialTheme.shapes.small,
        colors = ButtonDefaults.buttonColors(containerColor = Color.Transparent, contentColor = EgvoxTokens.Light.OnGradient),
        modifier = modifier.fillMaxWidth().heightIn(min = EgvoxTokens.Size.PrimaryButton)
            .background(BrandGradientBrush, MaterialTheme.shapes.small),
    ) { Text(text, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center) }
}

/** A box to tick, with its text as part of the target. */
@Composable
fun CheckRow(text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth()
            .toggleable(checked, role = Role.Checkbox, onValueChange = onChange)
            .heightIn(min = EgvoxTokens.Size.TouchTarget),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        Checkbox(checked, onCheckedChange = null)
        Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
    }
}

/** One of several choices, inside a [selectableGroup]. */
@Composable
fun ChoiceRow(text: String, selected: Boolean, onSelect: () -> Unit) {
    Row(
        Modifier.fillMaxWidth()
            .selectable(selected, role = Role.RadioButton, onClick = onSelect)
            .heightIn(min = EgvoxTokens.Size.TouchTarget),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        RadioButton(selected, onClick = null)
        Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
    }
}

@Composable
fun SecondaryButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    destructive: Boolean = false,
    enabled: Boolean = true,
) {
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        shape = MaterialTheme.shapes.small,
        border = BorderStroke(EgvoxTokens.Space.Xs / 4, MaterialTheme.colorScheme.outline),
        colors = ButtonDefaults.outlinedButtonColors(
            contentColor = if (destructive) CaptureTheme.colors.danger.text else MaterialTheme.colorScheme.primary,
        ),
        modifier = modifier.heightIn(min = EgvoxTokens.Size.TouchTarget),
    ) { Text(text, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }
}

/** Asks before something that cannot be undone, or moves money. */
@Composable
fun ConfirmDialog(
    title: String,
    action: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    body: String? = null,
    dismiss: String = stringResource(R.string.action_cancel),
    destructive: Boolean = true,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = MaterialTheme.shapes.large,
        title = { Text(title) },
        text = body?.let { { Text(it) } },
        confirmButton = {
            TextButton(
                onClick = onConfirm,
                colors = if (destructive) ButtonDefaults.textButtonColors(contentColor = CaptureTheme.colors.danger.text) else ButtonDefaults.textButtonColors(),
            ) { Text(action) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(dismiss) } },
    )
}

@Composable
fun CaptureCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(EgvoxTokens.Space.Xs / 4, CaptureTheme.colors.borderSubtle),
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(
            Modifier.padding(EgvoxTokens.Space.Lg),
            verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
            content = content,
        )
    }
}

/** A status message. Screen readers announce it when it appears. */
@Composable
fun Notice(
    title: String,
    modifier: Modifier = Modifier,
    body: String? = null,
    tone: Tone = CaptureTheme.colors.danger,
    icon: ImageVector = CaptureIcons.Alert,
    actionLabel: String? = null,
    onAction: () -> Unit = {},
) {
    Surface(
        shape = MaterialTheme.shapes.medium,
        color = tone.surface,
        contentColor = tone.text,
        border = BorderStroke(EgvoxTokens.Space.Xs / 4, tone.border),
        modifier = modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
    ) {
        Row(
            Modifier.padding(EgvoxTokens.Space.Md),
            horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(EgvoxTokens.Size.Icon))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
                Text(title, style = MaterialTheme.typography.titleMedium)
                if (body != null) Text(body, style = MaterialTheme.typography.bodyMedium)
                if (actionLabel != null) SecondaryButton(actionLabel, onAction)
            }
        }
    }
}

/** [actionLabel] is what [onAction] does; trying again is the usual way out. */
@Composable
fun ErrorNotice(
    error: ApiException,
    onAction: () -> Unit,
    modifier: Modifier = Modifier,
    actionLabel: String? = stringResource(R.string.action_retry),
) {
    val (title, body) = errorText(error)
    Notice(title, modifier, body, actionLabel = actionLabel, onAction = onAction)
}

/** A known refusal explains itself in one sentence; anything else gets a title, a next step and a reference. */
@Composable
private fun errorText(error: ApiException): Pair<String, String?> = when (error) {
    is ApiException.Offline -> stringResource(R.string.error_network_title) to stringResource(R.string.error_network_body)
    is ApiException.Rejected -> KNOWN_REFUSALS[error.code]?.let { stringResource(it) to null } ?: (
        stringResource(R.string.error_server_title) to
            (error.userMessage.takeIf { error.status == 403 || error.status == 429 } ?: serverErrorBody(error.requestId))
        )
    is ApiException.MalformedResponse -> stringResource(R.string.error_server_title) to serverErrorBody(error.requestId)
    is ApiException.DeviceRevoked ->
        stringResource(R.string.device_revoked_title) to stringResource(R.string.error_device_revoked)
    is ApiException.SignedOut ->
        stringResource(R.string.session_expired_title) to stringResource(R.string.session_expired_body)
}

private val KNOWN_REFUSALS = mapOf(
    "task_not_eligible" to R.string.error_task_not_eligible,
    "reservation_expired" to R.string.error_reservation_expired,
    "slots_exhausted" to R.string.error_slots_exhausted,
    "task_expired" to R.string.error_task_expired,
    "rights_gate_incomplete" to R.string.error_rights_gate_incomplete,
    "capture_acknowledgement_required" to R.string.error_capture_acknowledgement_required,
    "consent_outdated" to R.string.error_consent_outdated,
    "other_slot_open" to R.string.error_other_slot_open,
    "slot_already_recorded" to R.string.error_slot_already_recorded,
    "checksum_mismatch" to R.string.error_checksum_mismatch,
    "recording_not_discardable" to R.string.error_recording_not_discardable,
    "upload_incomplete" to R.string.error_upload_incomplete,
)

@Composable
private fun serverErrorBody(requestId: String?) = stringResource(R.string.error_server_body, requestId ?: "-")

@Composable
fun StatusBadge(text: String, tone: Tone, icon: ImageVector, modifier: Modifier = Modifier) {
    Surface(
        shape = MaterialTheme.shapes.small,
        color = tone.surface,
        contentColor = tone.text,
        border = BorderStroke(EgvoxTokens.Space.Xs / 4, tone.border),
        modifier = modifier,
    ) {
        Row(
            Modifier.padding(horizontal = EgvoxTokens.Space.Sm, vertical = EgvoxTokens.Space.Xs),
            horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(EgvoxTokens.Space.Lg))
            Text(text, style = MaterialTheme.typography.labelLarge)
        }
    }
}

/** From this text size on, a value moves below its label and buttons scroll with the page. */
@Composable
fun largeText(): Boolean = LocalDensity.current.fontScale >= 1.5f

/** A phone held on its side. Pinned buttons would cover most of it. */
@Composable
fun lowScreen(): Boolean = LocalWindowInfo.current.containerDpSize.height.value < 480

/** A label with its value or status: side by side, or below each other when the text is large. */
@Composable
fun LabelledRow(
    label: String,
    modifier: Modifier = Modifier,
    detail: (@Composable () -> Unit)? = null,
    value: @Composable () -> Unit,
) {
    if (largeText()) {
        Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
            Text(label, style = MaterialTheme.typography.bodyLarge)
            detail?.invoke()
            value()
        }
    } else {
        Row(
            modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
                Text(label, style = MaterialTheme.typography.bodyLarge)
                detail?.invoke()
            }
            value()
        }
    }
}

/** Scrolling content with its main action always in reach, except when large text or a phone on its side needs the whole screen. */
@Composable
fun ScreenWithActions(
    modifier: Modifier = Modifier,
    actions: (@Composable ColumnScope.() -> Unit)?,
    content: @Composable ColumnScope.() -> Unit,
) {
    val scrollActions = largeText() || lowScreen()
    Column(modifier.fillMaxSize()) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(EgvoxTokens.Space.Lg),
            verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
        ) {
            content()
            if (scrollActions && actions != null) actions()
        }
        if (!scrollActions && actions != null) {
            Surface(color = MaterialTheme.colorScheme.surface) {
                Column {
                    HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
                    Column(
                        Modifier.padding(EgvoxTokens.Space.Lg),
                        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
                        content = actions,
                    )
                }
            }
        }
    }
}

/** Progress always says what is happening. */
@Composable
fun ProgressRow(label: String, modifier: Modifier = Modifier) {
    Row(
        modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        CircularProgressIndicator(Modifier.size(EgvoxTokens.Size.Icon), strokeWidth = EgvoxTokens.Size.IconStroke)
        Text(label, style = MaterialTheme.typography.bodyMedium)
    }
}

/** Placeholder shapes for content that is still loading. Nothing is drawn at first, so fast answers do not flicker. */
@Composable
fun LoadingCard(modifier: Modifier = Modifier) {
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(LOADING_DELAY_MS)
        visible = true
    }
    if (!visible) return
    val label = stringResource(R.string.status_loading)
    CaptureCard(modifier.semantics { contentDescription = label; liveRegion = LiveRegionMode.Polite }) {
        for (width in listOf(0.6f, 0.9f)) {
            Box(
                Modifier.fillMaxWidth(width).height(EgvoxTokens.Space.Lg)
                    .background(MaterialTheme.colorScheme.surfaceVariant, MaterialTheme.shapes.small),
            )
        }
    }
}

private const val LOADING_DELAY_MS = 300L

/** A full-screen explanation, for states where the screen has nothing else to show. */
@Composable
fun MessageScreen(
    title: String,
    body: String,
    modifier: Modifier = Modifier,
    actions: @Composable ColumnScope.() -> Unit = {},
) {
    Column(
        modifier.fillMaxSize().semantics { paneTitle = title }.verticalScroll(rememberScrollState()).padding(EgvoxTokens.Space.Xl),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            title,
            style = MaterialTheme.typography.titleLarge,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { heading() },
        )
        Text(
            body,
            style = MaterialTheme.typography.bodyLarge,
            color = CaptureTheme.colors.textSecondary,
            textAlign = TextAlign.Center,
        )
        actions()
    }
}

@Composable
fun BackHeader(title: String, onBack: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) {
            Icon(CaptureIcons.Back, contentDescription = stringResource(R.string.action_back))
        }
        Text(title, style = MaterialTheme.typography.titleLarge, modifier = Modifier.semantics { heading() })
    }
}

/** A choice between a few views of one screen. */
@Composable
fun Segments(names: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        names.forEachIndexed { index, name ->
            SegmentedButton(
                selected = index == selected,
                onClick = { onSelect(index) },
                shape = SegmentedButtonDefaults.itemShape(index, names.size, MaterialTheme.shapes.small),
                colors = SegmentedButtonDefaults.colors(
                    activeContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                    activeContentColor = MaterialTheme.colorScheme.primary,
                ),
                modifier = Modifier.heightIn(min = EgvoxTokens.Size.TouchTarget),
            ) { Text(name) }
        }
    }
}
