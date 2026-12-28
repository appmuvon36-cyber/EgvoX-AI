package ai.egvox.capture.ui.prepare

import ai.egvox.capture.Platform
import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.task.CaptureProfile
import ai.egvox.capture.core.task.PhoneCheck
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.core.task.TaskBundle
import ai.egvox.capture.detect.Detection
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.record.CameraSteps
import ai.egvox.capture.ui.record.OnLeave
import ai.egvox.capture.ui.record.RecordingScreens
import ai.egvox.capture.ui.record.ReleaseOrientation
import ai.egvox.capture.ui.tasks.RefreshOnExpiry
import ai.egvox.capture.ui.tasks.ReleaseButton
import ai.egvox.capture.ui.tasks.TaskModel
import ai.egvox.capture.ui.tasks.rememberNow
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.upload.Uploads
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay

/**
 * From a reservation to a phone that is ready to record: consent, signed instructions, phone check, permissions,
 * mounting, camera and checklist, countdown. Then the recording itself. Each step appears only when the one before it is done.
 */
@Composable
fun PrepareScreen(
    model: TaskModel,
    platform: Platform,
    recorder: Recorder,
    uploads: Uploads,
    detection: Detection,
    onBack: () -> Unit,
    onSent: () -> Unit,
    onChooseTask: () -> Unit,
    onPhones: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val state by model.state.collectAsStateWithLifecycle()
    val recordings by recorder.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { model.refresh() }
    OnLeave(recorder::leave)
    ReleaseOrientation()
    val now by rememberNow()
    val task = state.saved?.value
    val reservation = task?.reservation?.takeIf { it.holdsSlot(now) }
    RefreshOnExpiry(task?.reservation?.id, task != null && reservation == null, model::refresh)
    val accepted = task?.consent?.accepted == true
    LaunchedEffect(reservation?.id, state.deviceId, accepted) {
        if (reservation != null && accepted) model.loadInstructions()
    }
    // A recording on this phone comes first, also when the reservation has ended or the server cannot be reached.
    // One that was sent gives way to a new reservation, which is a new slot.
    val taken = recordings.recordings.filter { it.terms.taskId == model.taskId && it.state != RecordingState.PREFLIGHT_PASSED }
    val shown = taken.lastOrNull { !it.state.sent }
        ?: taken.lastOrNull { reservation == null || it.upload?.reservationId == reservation.id }
    if (shown != null) return RecordingScreens(shown, recorder, uploads, onBack, onSent, modifier)
    when {
        task == null -> ScreenWithActions(modifier, actions = null) {
            BackHeader(stringResource(R.string.preflight_title), onBack)
            state.error?.let { ErrorNotice(it, model::refresh) } ?: LoadingCard()
        }
        reservation == null -> NoReservation(onChooseTask, onBack, modifier)
        reservation.deviceId != state.deviceId && state.deviceId != null -> ScreenWithActions(modifier, actions = null) {
            BackHeader(stringResource(R.string.preflight_title), onBack)
            Notice(
                stringResource(R.string.task_reserved_other_device_title),
                body = stringResource(
                    if (reservation.state == "ACTIVE") {
                        R.string.task_reserved_other_device_active_body
                    } else {
                        R.string.task_reserved_other_device_body
                    },
                ),
                tone = CaptureTheme.colors.info,
            )
        }
        !accepted -> ConsentStep(task, state, model, onBack, onChooseTask, modifier)
        else -> when (val instructions = state.instructions) {
            is TaskModel.Instructions.Ready ->
                if (instructions.check.passed && state.phoneCheckSeen) {
                    ReadySteps(instructions.bundle, platform, recorder, detection, onBack, onChooseTask, onPhones, modifier)
                } else {
                    PhoneCheckStep(task, state, instructions.check, model, onBack, onChooseTask, onPhones, modifier)
                }
            else -> InstructionsStep(instructions, model, onBack, modifier)
        }
    }
}

@Composable
fun NoReservation(onChooseTask: () -> Unit, onBack: (() -> Unit)?, modifier: Modifier = Modifier) = ScreenWithActions(
    modifier,
    actions = { PrimaryButton(stringResource(R.string.record_no_task_action), onChooseTask) },
) {
    if (onBack != null) BackHeader(stringResource(R.string.preflight_title), onBack)
    CaptureCard {
        Text(stringResource(R.string.record_no_task_title), style = MaterialTheme.typography.titleMedium)
        Text(stringResource(R.string.record_no_task_body))
    }
}

@Composable
private fun InstructionsStep(instructions: TaskModel.Instructions, model: TaskModel, onBack: () -> Unit, modifier: Modifier) =
    ScreenWithActions(modifier, actions = null) {
        BackHeader(stringResource(R.string.preflight_title), onBack)
        when (instructions) {
            TaskModel.Instructions.Refused -> Notice(
                stringResource(R.string.error_profile_signature_invalid),
                actionLabel = stringResource(R.string.action_retry),
                onAction = model::loadInstructions,
            )
            is TaskModel.Instructions.Failed -> ErrorNotice(instructions.error, {
                if (instructions.error is ApiException.Rejected) model.refresh()
                model.loadInstructions()
            })
            else -> CaptureCard { ProgressRow(stringResource(R.string.task_bundle_progress)) }
        }
    }

@Composable
private fun PhoneCheckStep(
    task: Task,
    state: TaskModel.State,
    check: PhoneCheck,
    model: TaskModel,
    onBack: () -> Unit,
    onChooseTask: () -> Unit,
    onPhones: (() -> Unit)?,
    modifier: Modifier,
) = ScreenWithActions(
    modifier,
    actions = {
        if (check.passed) {
            PrimaryButton(stringResource(R.string.action_continue), model::phoneCheckSeen)
        } else {
            PrimaryButton(stringResource(R.string.record_no_task_action), onChooseTask)
            if (task.reservation?.state == "HELD") ReleaseButton(state.confirmed && state.action == null, model::release)
        }
    },
) {
    BackHeader(stringResource(R.string.compat_title), onBack)
    Notice(
        stringResource(if (check.passed) R.string.compat_ok else R.string.compat_blocked),
        tone = if (check.passed) CaptureTheme.colors.success else CaptureTheme.colors.danger,
        icon = if (check.passed) CaptureIcons.Check else CaptureIcons.Alert,
    )
    if (!check.passed && onPhones != null) SecondaryButton(stringResource(R.string.phones_action), onPhones, Modifier.fillMaxWidth())
    CaptureCard {
        CheckResult(R.string.compat_camera, check.resolution)
        CheckResult(R.string.compat_fps, check.frameRate)
        CheckResult(R.string.compat_codec, check.format)
        check.motionSensor?.let { CheckResult(R.string.compat_sensor, it) }
    }
}

@Composable
private fun CheckResult(@StringRes label: Int, passed: Boolean) = LabelledRow(stringResource(label)) {
    if (passed) {
        StatusBadge(stringResource(R.string.compat_pass), CaptureTheme.colors.success, CaptureIcons.Check)
    } else {
        StatusBadge(stringResource(R.string.compat_fail), CaptureTheme.colors.danger, CaptureIcons.Cross)
    }
}

/** Camera access, then the mounting tutorial on first use, then the live checklist. */
@Composable
private fun ReadySteps(
    bundle: TaskBundle,
    platform: Platform,
    recorder: Recorder,
    detection: Detection,
    onBack: () -> Unit,
    onChooseTask: () -> Unit,
    onPhones: (() -> Unit)?,
    modifier: Modifier,
) {
    val profile = bundle.profile
    val phone by produceState(platform.readPhone()) {
        while (true) {
            delay(READING_INTERVAL_MS)
            value = platform.readPhone()
        }
    }
    var tutorialSeen by remember { mutableStateOf(platform.mountingTutorialSeen) }
    val audio = profile.video.audio == CaptureProfile.Audio.ON
    when {
        !phone.cameraAllowed -> PermissionStep(CapturePermission.CAMERA, onBack, modifier)
        audio && !phone.microphoneAllowed -> PermissionStep(CapturePermission.MICROPHONE, onBack, modifier)
        CaptureProfile.Mounting.HEAD in profile.mounting && !tutorialSeen -> MountingTutorial(
            onDone = {
                platform.mountingTutorialSeen = true
                tutorialSeen = true
            },
            onBack = onBack,
            modifier = modifier,
        )
        else -> CameraSteps(bundle, phone, platform.hardware, recorder, detection, onBack, onChooseTask, onPhones, modifier)
    }
}

private const val READING_INTERVAL_MS = 1_000L
