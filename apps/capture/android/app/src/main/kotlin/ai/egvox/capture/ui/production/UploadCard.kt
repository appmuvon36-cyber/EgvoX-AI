package ai.egvox.capture.ui.production

import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.UploadProblem
import ai.egvox.capture.core.task.PhoneReadings.Network
import ai.egvox.capture.core.upload.RecordingUploader
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatBytes
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.record.DiscardQuestion
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.tasks.ineligibleText
import ai.egvox.capture.ui.theme.BrandGradientBrush
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.upload.Uploads
import ai.egvox.capture.upload.allows
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** One recording on its way to the server, with the reason whenever it does not move. */
@Composable
fun UploadCard(log: RecordingLog, uploads: Uploads, recorder: Recorder) {
    val state by uploads.state.collectAsStateWithLifecycle()
    var askMobile by rememberSaveable { mutableStateOf(false) }
    val total = log.result?.let { it.videoBytes + it.sidecarBytes } ?: 0
    val sent = state.sent[log.id] ?: log.upload?.sentBytes ?: 0
    val wide = Modifier.fillMaxWidth()
    CaptureCard {
        RecordingHeader(log)
        if (log.upload?.recordingId == null && log.state != RecordingState.UPLOAD_FAILED) SendBefore(log, uploads)
        when (log.state) {
            RecordingState.UPLOAD_QUEUED -> {
                StatusBadge(stringResource(R.string.upload_state_waiting), CaptureTheme.colors.info, CaptureIcons.Pending)
                if (sent > 0) Progress(sent, total)
                if (state.network == Network.NONE) {
                    SecondaryText(stringResource(R.string.upload_reason_offline))
                } else if (!state.allows(log)) {
                    SecondaryText(stringResource(R.string.upload_reason_wifi))
                    SecondaryButton(stringResource(R.string.upload_change_network), { askMobile = true }, wide)
                }
                SecondaryButton(stringResource(R.string.upload_pause), { uploads.pause(log.id) }, wide)
            }
            RecordingState.UPLOADING -> {
                StatusBadge(stringResource(R.string.upload_state_uploading), CaptureTheme.colors.info, CaptureIcons.Up)
                Progress(sent, total)
                SecondaryText(stringResource(R.string.upload_resumable))
                SecondaryButton(stringResource(R.string.upload_pause), { uploads.pause(log.id) }, wide)
            }
            RecordingState.UPLOAD_PAUSED -> {
                StatusBadge(stringResource(R.string.upload_state_paused), CaptureTheme.colors.warning, CaptureIcons.Pause)
                SecondaryText(stringResource(R.string.upload_reason_user))
                if (sent > 0) Progress(sent, total)
                SecondaryButton(stringResource(R.string.upload_resume), { uploads.resume(log.id) }, wide)
            }
            RecordingState.UPLOADED -> {
                StatusBadge(stringResource(R.string.upload_state_verifying), CaptureTheme.colors.info, CaptureIcons.Pending)
                SecondaryText(stringResource(R.string.upload_verifying_body))
            }
            RecordingState.CHECKSUM_MISMATCH -> {
                StatusBadge(stringResource(R.string.upload_state_retry), CaptureTheme.colors.warning, CaptureIcons.Alert)
                Text(stringResource(R.string.error_checksum_mismatch))
                SecondaryButton(stringResource(R.string.upload_retry), { uploads.retry(log.id) }, wide)
            }
            else -> Refused(log, uploads, recorder)
        }
        GiveUp(log, state, uploads)
    }
    if (askMobile) {
        MobileQuestion(formatBytes(total - sent), { askMobile = false }) {
            uploads.allowMobile(log.id)
            askMobile = false
        }
    }
}

/** The server said no. The video stays until the person throws it away (screen states §4.3.1). */
@Composable
private fun Refused(log: RecordingLog, uploads: Uploads, recorder: Recorder) {
    var discarding by rememberSaveable { mutableStateOf(false) }
    val problem = log.upload?.problem ?: UploadProblem(null)
    val registered = log.upload?.recordingId
    val damaged = problem.code == RecordingUploader.FILE_DAMAGED
    val ended = problem.code == UploadProblem.ENDED
    val late = registered == null && problem.code in UploadProblem.TOO_LATE
    // Trying again may not help with these, so the badge does not promise it.
    if (ended || late || damaged && registered != null) {
        UnsendableBadge()
    } else if (damaged || problem.code == "slot_already_recorded" || problem.code == "task_not_eligible") {
        UnsentBadge()
    } else {
        StatusBadge(stringResource(R.string.upload_state_retry), CaptureTheme.colors.warning, CaptureIcons.Alert)
    }
    if (late) Text(stringResource(R.string.upload_too_late_body)) else when (problem.code) {
        "task_not_eligible" -> Text(ineligibleText(problem.reasons.ifEmpty { listOf("") }))
        UploadProblem.ENDED -> Text(stringResource(R.string.upload_ended_body))
        RecordingUploader.FILE_DAMAGED ->
            if (registered == null) {
                Notice(stringResource(R.string.review_integrity_failed))
            } else {
                Text(stringResource(R.string.upload_damaged_discard_body))
            }
        else -> ErrorNotice(ApiException.Rejected(0, problem.code, null, problem.requestId), {}, actionLabel = null)
    }
    if (!damaged && !ended && !late) {
        SecondaryButton(stringResource(R.string.upload_retry), { uploads.retry(log.id) }, Modifier.fillMaxWidth())
    }
    if (log.canDiscard) {
        SecondaryButton(
            stringResource(R.string.review_discard_action), { discarding = true }, Modifier.fillMaxWidth(), destructive = true,
        )
    }
    if (discarding) DiscardQuestion(log, { recorder.discard(log.id) }) { discarding = false }
}

/** The server holds a slot for this recording, so it has to let go first. */
@Composable
private fun GiveUp(log: RecordingLog, state: Uploads.State, uploads: Uploads) {
    var asking by rememberSaveable { mutableStateOf(false) }
    state.givingUp[log.id]?.let { ErrorNotice(it, {}, actionLabel = null) }
    if (log.canGiveUp) {
        SecondaryButton(
            stringResource(R.string.review_discard_action), { asking = true }, Modifier.fillMaxWidth(), destructive = true,
            enabled = !state.isGivingUp(log.id),
        )
        if (asking) DiscardQuestion(log, { uploads.giveUp(log.id) }, R.string.upload_discard_body) { asking = false }
    }
}

/** Shown only when the server has named the time. The app never works it out, and never acts on it. */
@Composable
fun SendBefore(log: RecordingLog, uploads: Uploads) {
    val until by remember(log.id, log.upload?.reservationId) { uploads.acceptUntil(log) }.collectAsStateWithLifecycle(null)
    until?.let { SecondaryText(stringResource(R.string.upload_send_before, formatDate(it), formatTime(it))) }
}

@Composable
private fun UnsendableBadge() =
    StatusBadge(stringResource(R.string.upload_state_unsendable), CaptureTheme.colors.danger, CaptureIcons.Alert)

@Composable
private fun Progress(sent: Long, total: Long) {
    val part = if (total > 0) (sent.toFloat() / total).coerceIn(0f, 1f) else 0f
    Box(
        Modifier.fillMaxWidth().height(EgvoxTokens.Space.Sm).clip(CircleShape)
            .background(MaterialTheme.colorScheme.surfaceVariant)
            .semantics { progressBarRangeInfo = ProgressBarRangeInfo(part, 0f..1f) },
    ) {
        Box(Modifier.fillMaxWidth(part).fillMaxHeight().background(BrandGradientBrush, CircleShape))
    }
    SecondaryText(stringResource(R.string.upload_bytes, formatBytes(sent), formatBytes(total)))
}

@Composable
private fun MobileQuestion(size: String, onDismiss: () -> Unit, onConfirm: () -> Unit) = AlertDialog(
    onDismissRequest = onDismiss,
    shape = MaterialTheme.shapes.large,
    title = { Text(stringResource(R.string.upload_mobile_title, size)) },
    text = { Text(stringResource(R.string.upload_mobile_body)) },
    confirmButton = { TextButton(onClick = onConfirm) { Text(stringResource(R.string.upload_mobile_action)) } },
    dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.upload_wait_wifi)) } },
)
