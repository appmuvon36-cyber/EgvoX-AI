package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.Preflight
import ai.egvox.capture.core.task.TaskBundle
import ai.egvox.capture.detect.Detection
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CheckRow
import ai.egvox.capture.ui.components.GradientButton
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.lowScreen
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.prepare.Checklist
import ai.egvox.capture.ui.prepare.blockedReason
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay

/** The camera picture, a test clip and the live checklist, then the countdown (FR-C-15, FR-C-27). */
@Composable
fun CameraSteps(
    bundle: TaskBundle,
    phone: PhoneReadings,
    hardware: CaptureHardware,
    recorder: Recorder,
    detection: Detection,
    onBack: () -> Unit,
    onChooseTask: () -> Unit,
    onPhones: (() -> Unit)?,
    modifier: Modifier,
) {
    val profile = bundle.profile
    val state by recorder.state.collectAsStateWithLifecycle()
    val rotation by rememberDisplayRotation()
    val settings = remember(bundle, rotation) { CaptureSettings.choose(profile, hardware, rotation) }
    val detector by detection.ready.collectAsStateWithLifecycle()
    val terms = remember(bundle, detector) { RecordingTerms.of(bundle, detector?.takeIf { it.reservationId == bundle.reservationId }?.terms) }
    var hands by rememberSaveable(bundle.reservationId) { mutableStateOf(false) }
    var counting by remember { mutableStateOf(false) }
    val preflight = Preflight.evaluate(profile, phone, mountingConfirmed = hands)
    val longestMs = remember(terms, settings) { settings?.let { recorder.longestMs(terms, it) } }
    val tooShort = longestMs != null && longestMs < terms.minDurationMs
    val ready = preflight.ready && !tooShort && settings != null && !state.cameraLost && state.test != Recorder.Test.RECORDING

    FollowOrientation(terms.landscape, locked = counting || state.starting)
    LifecycleStartEffect(settings, terms.quality) {
        settings?.let { recorder.openCamera(it, terms.quality) }
        onStopOrDispose { counting = false }
    }
    // A limit that fails during the countdown stops it; the checklist then says which one.
    LaunchedEffect(ready) { if (!ready) counting = false }

    if (counting || state.starting) {
        Countdown(
            starting = state.starting,
            // The recording replaces this screen with its first frame, or a lost camera brings the checklist back.
            onStart = { settings?.let { recorder.start(terms, it) } },
            onCancel = { counting = false },
            modifier = modifier,
        )
        return
    }
    ScreenWithActions(
        modifier,
        actions = {
            val reason = if (tooShort) stringResource(R.string.preflight_blocked_length) else blockedReason(profile, phone, preflight)
            reason?.let { SecondaryText(it) }
            GradientButton(stringResource(R.string.preflight_start), { counting = true }, enabled = ready)
            if (tooShort) {
                SecondaryButton(stringResource(R.string.record_no_task_action), onChooseTask, Modifier.fillMaxWidth())
                if (onPhones != null) SecondaryButton(stringResource(R.string.phones_action), onPhones, Modifier.fillMaxWidth())
            }
        },
    ) {
        BackHeader(stringResource(R.string.preflight_title), onBack)
        if (state.cameraLost) {
            Notice(
                stringResource(R.string.record_interrupted_camera),
                actionLabel = stringResource(R.string.action_retry),
                onAction = { settings?.let { recorder.openCamera(it, terms.quality) } },
            )
        } else if (settings != null) {
            val aspect = settings.aspect(terms.landscape)
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                ClipFrame(aspect) { Viewfinder(recorder, Modifier.matchParentSize(), grid = true) }
            }
            TestClip(state.test, recorder, aspect)
        }
        if (longestMs != null && !tooShort && longestMs < terms.maxDurationMs) {
            Notice(
                stringResource(R.string.preflight_max_length, formatLength(longestMs)),
                tone = CaptureTheme.colors.info,
                icon = CaptureIcons.Info,
            )
        }
        CheckRow(stringResource(R.string.preflight_mounting_confirm), hands) { hands = it }
        Checklist(profile, phone, preflight)
    }
}

fun CaptureSettings.aspect(landscape: Boolean): Float {
    val wide = maxOf(width, height).toFloat() / minOf(width, height)
    return if (landscape) wide else 1 / wide
}

@Composable
private fun TestClip(test: Recorder.Test, recorder: Recorder, aspect: Float) {
    if (test == Recorder.Test.RECORDING) {
        ProgressRow(stringResource(R.string.preflight_test))
    } else {
        SecondaryButton(stringResource(R.string.preflight_test), recorder::test, Modifier.fillMaxWidth())
    }
    SecondaryText(stringResource(R.string.preflight_test_note))
    if (test == Recorder.Test.READY) ClipPlayer("test", recorder::openTest, aspect, Recorder.TEST_MS)
}

/** Ten seconds to put the phone in place. Nothing is recorded and no state changes until they are over. */
@Composable
private fun Countdown(starting: Boolean, onStart: () -> Unit, onCancel: () -> Unit, modifier: Modifier) {
    var seconds by remember { mutableIntStateOf(COUNTDOWN_SECONDS) }
    var over by remember { mutableStateOf(starting) }
    val start by rememberUpdatedState(onStart)
    val view = LocalView.current
    KeepScreenOn()
    BackHandler { if (!over) onCancel() }
    LaunchedEffect(over) {
        if (over) return@LaunchedEffect
        while (seconds > 0) {
            if (seconds <= HAPTIC_SECONDS) view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            delay(1_000)
            seconds--
        }
        over = true
        start()
    }
    val number: @Composable () -> Unit = {
        // Read at arm's length while the phone goes into the headstrap, so it is large and has one size for everybody.
        val size = with(LocalDensity.current) { NUMBER_SIZE.toSp() }
        if (over) ProgressRow(stringResource(R.string.status_loading)) else Text(
            "$seconds",
            style = MaterialTheme.typography.displayLarge.copy(fontSize = size, lineHeight = size),
            maxLines = 1,
            softWrap = false,
            // Every number would talk over itself; the start and the last three are what matters.
            modifier = if (seconds == COUNTDOWN_SECONDS || seconds <= HAPTIC_SECONDS) {
                Modifier.semantics { liveRegion = LiveRegionMode.Assertive }
            } else {
                Modifier
            },
        )
    }
    val title: @Composable () -> Unit = {
        Text(
            stringResource(R.string.countdown_title),
            style = MaterialTheme.typography.titleLarge,
            textAlign = TextAlign.Center,
            modifier = Modifier.semantics { heading() },
        )
    }
    val rest: @Composable () -> Unit = {
        Text(stringResource(R.string.countdown_body), style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center)
        if (!over) {
            SecondaryButton(stringResource(R.string.action_cancel), onCancel, Modifier.fillMaxWidth())
            SecondaryButton(
                stringResource(R.string.preflight_start),
                {
                    over = true
                    start()
                },
                Modifier.fillMaxWidth(),
            )
        }
    }
    val screen = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).then(modifier)
    if (lowScreen()) {
        Row(screen.padding(horizontal = EgvoxTokens.Space.Xl), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) { number() }
            CountdownColumn(Modifier.weight(1f)) {
                title()
                rest()
            }
        }
    } else {
        CountdownColumn(screen.padding(horizontal = EgvoxTokens.Space.Xl)) {
            title()
            number()
            rest()
        }
    }
}

@Composable
private fun CountdownColumn(modifier: Modifier, content: @Composable ColumnScope.() -> Unit) = Column(
    modifier.verticalScroll(rememberScrollState()).padding(vertical = EgvoxTokens.Space.Lg),
    verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Lg, Alignment.CenterVertically),
    horizontalAlignment = Alignment.CenterHorizontally,
    content = content,
)

private val NUMBER_SIZE = 144.dp
private const val COUNTDOWN_SECONDS = 10
private const val HAPTIC_SECONDS = 3
