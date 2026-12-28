package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.core.record.Moment
import ai.egvox.capture.core.record.ObjectMoment
import ai.egvox.capture.core.record.PromptMoment
import ai.egvox.capture.core.record.QualityMoment
import ai.egvox.capture.core.model.QualityCheck
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.production.SendBefore
import ai.egvox.capture.ui.production.UploadCard
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.upload.Uploads
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** Whatever state a recording is in, there is one screen for it, whether or not the task can still be prepared. */
@Composable
fun RecordingScreens(
    log: RecordingLog,
    recorder: Recorder,
    uploads: Uploads,
    onBack: () -> Unit,
    onSent: () -> Unit,
    modifier: Modifier,
) {
    val state by recorder.state.collectAsStateWithLifecycle()
    FollowOrientation(log.terms.landscape, locked = log.state == RecordingState.RECORDING || state.starting)
    when (log.state) {
        RecordingState.RECORDING -> RecordScreen(log, state, recorder, modifier)
        RecordingState.PAUSED_INTERRUPTED -> Paused(log, state, recorder, onBack, modifier)
        RecordingState.FINALIZING -> ScreenWithActions(modifier, actions = null) {
            KeepScreenOn()
            CaptureCard { ProgressRow(stringResource(R.string.record_finalizing)) }
        }
        RecordingState.RECORDING_FAILED, RecordingState.FINALIZE_FAILED -> Failed(log, recorder, onBack, modifier)
        RecordingState.STAGED_ENCRYPTED -> Review(
            log, recorder, uploads, onBack,
            onSend = {
                uploads.send(log.id)
                onSent()
            },
            modifier,
        )
        RecordingState.UPLOAD_QUEUED, RecordingState.UPLOADING, RecordingState.UPLOAD_PAUSED, RecordingState.UPLOAD_FAILED,
        RecordingState.UPLOADED, RecordingState.CHECKSUM_MISMATCH,
        -> ScreenWithActions(modifier, actions = null) {
            BackHeader(stringResource(R.string.production_segment_upload), onBack)
            UploadCard(log, uploads, recorder)
        }
        // The camera is about to deliver the first frame, or the recording has just been removed.
        else -> ScreenWithActions(modifier, actions = null) {
            CaptureCard { ProgressRow(stringResource(R.string.status_loading)) }
        }
    }
}

@Composable
private fun Paused(log: RecordingLog, state: Recorder.State, recorder: Recorder, onBack: () -> Unit, modifier: Modifier) {
    val stopped = stringResource(R.string.record_stopped_a11y)
    ScreenWithActions(
        modifier.semantics { paneTitle = stopped },
        actions = {
            if (recorder.canResume(log)) {
                PrimaryButton(stringResource(R.string.record_resume), { recorder.resume(log.id) }, enabled = !state.starting)
                SecondaryButton(
                    stringResource(R.string.record_finish), { recorder.finish(log.id) }, Modifier.fillMaxWidth(),
                    enabled = !state.starting,
                )
            } else {
                PrimaryButton(stringResource(R.string.record_finish), { recorder.finish(log.id) })
            }
        },
    ) {
        BackHeader(stringResource(R.string.record_interrupted_title), onBack)
        Notice(
            stringResource((log.interruption ?: Interruption.CAMERA_UNAVAILABLE).label()),
            body = stringResource(R.string.record_interrupted_saved, formatLength(log.savedMs)),
            tone = CaptureTheme.colors.warning,
        )
        if (state.cameraLost && log.interruption != Interruption.CAMERA_UNAVAILABLE) {
            Notice(stringResource(R.string.record_interrupted_camera))
        }
    }
}

@Composable
private fun Failed(log: RecordingLog, recorder: Recorder, onBack: () -> Unit, modifier: Modifier) {
    var discarding by remember { mutableStateOf(false) }
    val empty = log.savedMs == 0L
    ScreenWithActions(
        modifier,
        actions = {
            if (!empty) PrimaryButton(stringResource(R.string.record_finish), { recorder.finish(log.id) })
            SecondaryButton(stringResource(R.string.review_retake), { if (empty) recorder.discard(log.id) else discarding = true }, Modifier.fillMaxWidth())
        },
    ) {
        BackHeader(stringResource(R.string.record_failed_title), onBack)
        Notice(
            if (empty) {
                stringResource(R.string.record_failed_empty_body)
            } else {
                stringResource(R.string.record_failed_body, formatLength(log.savedMs))
            },
        )
    }
    if (discarding) DiscardQuestion(log, { recorder.discard(log.id) }) { discarding = false }
}

@Composable
private fun Review(log: RecordingLog, recorder: Recorder, uploads: Uploads, onBack: () -> Unit, onSend: () -> Unit, modifier: Modifier) {
    var question by remember { mutableStateOf<(() -> Unit)?>(null) }
    val result = log.result ?: return
    val title = stringResource(R.string.review_title)
    ScreenWithActions(
        modifier.semantics { paneTitle = title },
        actions = {
            SendBefore(log, uploads)
            SecondaryText(stringResource(R.string.review_send_note))
            PrimaryButton(stringResource(R.string.review_send), onSend)
            SecondaryButton(
                stringResource(R.string.review_retake), { question = { recorder.discard(log.id) } }, Modifier.fillMaxWidth(),
            )
            SecondaryButton(
                stringResource(R.string.review_discard_action),
                {
                    question = {
                        recorder.discard(log.id)
                        onBack()
                    }
                },
                Modifier.fillMaxWidth(),
                destructive = true,
            )
        },
    ) {
        BackHeader(title, onBack)
        if (log.endedBySize) {
            Notice(
                stringResource(R.string.review_ended_size, formatLength(result.durationMs)),
                tone = CaptureTheme.colors.info,
                icon = CaptureIcons.Info,
            )
        }
        // Moments in the video, which has no gaps: an interruption lies where one part ends and the next begins.
        val marks = remember(log) { log.segments.dropLast(1).runningFold(0L) { sum, part -> sum + (part.durationMs ?: 0) }.drop(1) }
        val moments = remember(log) { log.moments() }
        ClipPlayer(log.id, { recorder.open(log) }, result.width.toFloat() / result.height, result.durationMs, marks + moments.map { it.videoMs })
        CaptureCard {
            // Only files that were read back completely and hashed get this far.
            StatusBadge(stringResource(R.string.review_integrity_ok), CaptureTheme.colors.success, CaptureIcons.Check)
            LabelledRow(stringResource(R.string.review_duration)) { Text(formatLength(result.durationMs)) }
            val reasons = remember(log) { log.interruptions() }
            LabelledRow(stringResource(R.string.review_interruptions)) { Text("${reasons.size}") }
            for (reason in reasons) SecondaryText(stringResource(reason.label()))
        }
        if (moments.isNotEmpty()) {
            // Apart from the facts about the file: what the phone saw does not decide whether it is accepted (FR-C-44).
            CaptureCard {
                SecondaryText(stringResource(R.string.advisory_note))
                for (moment in moments) MomentRow(log, moment)
            }
        }
    }
    question?.let { confirmed -> DiscardQuestion(log, confirmed) { question = null } }
}

@Composable
private fun MomentRow(log: RecordingLog, moment: Moment) {
    val (title, detail) = when (moment) {
        is ObjectMoment -> (if (moment.missing) R.string.review_marker_missing else R.string.review_marker_recovered) to
            (log.terms.guidance?.labels?.get(moment.key)?.shown() ?: moment.key)
        is QualityMoment -> moment.check.label() to null
        is PromptMoment -> R.string.review_marker_prompt to
            (log.terms.prompts?.prompts?.firstOrNull { it.key == moment.key }?.text?.shown() ?: moment.key)
    }
    LabelledRow(stringResource(title), detail = { if (detail != null) SecondaryText(detail) }) { Text(formatLength(moment.videoMs)) }
}

private fun QualityCheck.label() = when (this) {
    QualityCheck.TOO_DARK -> R.string.review_too_dark
    QualityCheck.TOO_BRIGHT -> R.string.review_too_bright
    QualityCheck.CAMERA_UNSTABLE -> R.string.review_unstable
}

@Composable
fun DiscardQuestion(
    log: RecordingLog,
    onConfirm: () -> Unit,
    @StringRes body: Int = R.string.review_discard_body,
    onDismiss: () -> Unit,
) = ConfirmDialog(
    title = stringResource(R.string.review_discard_title),
    body = stringResource(body, formatLength(log.savedMs)),
    action = stringResource(R.string.review_discard_action),
    onConfirm = {
        onDismiss()
        onConfirm()
    },
    onDismiss = onDismiss,
    dismiss = stringResource(R.string.review_keep),
)

@StringRes
private fun Interruption.label(): Int = when (this) {
    Interruption.INCOMING_CALL -> R.string.record_interrupted_call
    Interruption.APP_BACKGROUNDED -> R.string.record_interrupted_background
    Interruption.PERMISSION_REVOKED -> R.string.record_interrupted_permission
    Interruption.STORAGE_FULL -> R.string.record_interrupted_storage
    Interruption.THERMAL_CRITICAL -> R.string.record_interrupted_thermal
    Interruption.CAMERA_UNAVAILABLE -> R.string.record_interrupted_camera
    Interruption.PROCESS_KILLED -> R.string.record_interrupted_process
}
