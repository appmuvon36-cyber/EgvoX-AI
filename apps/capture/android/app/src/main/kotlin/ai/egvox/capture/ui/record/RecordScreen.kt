package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.core.model.Guidance
import ai.egvox.capture.core.prompt.PromptResolver
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.appLocale
import ai.egvox.capture.ui.components.largeText
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.prepare.label
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.EgvoxTokens
import android.animation.ValueAnimator
import android.text.format.Formatter
import android.view.HapticFeedbackConstants
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import java.text.NumberFormat
import kotlinx.coroutines.launch

/** The camera fills the screen. Status and warnings stay at its edges, on solid ground, never on the work itself. */
@Composable
fun RecordScreen(log: RecordingLog, state: Recorder.State, recorder: Recorder, modifier: Modifier) {
    var asking by remember { mutableStateOf(false) }
    val stop = { recorder.finish(log.id) }
    val longestMs = remember(log.id) { recorder.longestMs(log.terms, log.settings) }
    KeepScreenOn()
    FullScreen()
    BackHandler { asking = true }
    val started = stringResource(R.string.record_started_a11y)
    Box(Modifier.fillMaxSize().background(EgvoxTokens.Camera.BarSurface).semantics { paneTitle = started }) {
        Viewfinder(recorder, Modifier.fillMaxSize())
        state.guidance?.let { ObjectBoxes(it, log.settings.aspect(log.terms.landscape), Modifier.fillMaxSize()) }
        Column(modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Column {
                TopBar(log, state.runningMs, longestMs)
                val alert = state.alert
                if (alert != null) AlertBanner(alert, state.prompt) else state.prompt?.let { PromptBanner(it) }
            }
            BottomBar(state.phone, state.guidance, state.voice, onStop = stop, onAsk = { asking = true })
        }
    }
    if (asking) StopQuestion(log, state.runningMs, onStop = stop, onDismiss = { asking = false })
}

@Composable
private fun Bar(modifier: Modifier = Modifier, content: @Composable () -> Unit) = Column(
    modifier.fillMaxWidth().background(EgvoxTokens.Camera.BarSurface.copy(alpha = EgvoxTokens.Camera.BarOpacity))
        .padding(horizontal = EgvoxTokens.Space.Lg, vertical = EgvoxTokens.Space.Sm),
    verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
) { content() }

@Composable
private fun TopBar(log: RecordingLog, runningMs: Long, longestMs: Long) = Bar {
    val length = formatLength(runningMs)
    val spoken = stringResource(R.string.record_status_a11y, length)
    // Two lines when the text is large, one when everything fits.
    FlowRow(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            Modifier.clearAndSetSemantics { contentDescription = spoken },
            horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RecordDot()
            CameraText("${stringResource(R.string.record_status_recording)} $length", strong = true)
        }
        if (runningMs < log.terms.minDurationMs) {
            CameraText(
                stringResource(R.string.record_target, formatLength(log.terms.minDurationMs), formatLength(longestMs)),
            )
        } else {
            Row(
                Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
                horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CameraIcon(CaptureIcons.Check)
                CameraText(stringResource(R.string.record_minimum_reached))
            }
        }
    }
}

/** Beats once a second, or stands still when the phone has animations switched off. */
@Composable
private fun RecordDot() {
    val alpha = if (ValueAnimator.areAnimatorsEnabled()) {
        rememberInfiniteTransition(label = "rec").animateFloat(
            initialValue = 1f,
            targetValue = 0.3f,
            animationSpec = infiniteRepeatable(tween(EgvoxTokens.MotionMs.RecordPulse / 2), RepeatMode.Reverse),
            label = "rec",
        )
    } else {
        null
    }
    // The red alone has too little contrast on the dark bar; the white ring around it does not beat.
    Box(
        Modifier.size(EgvoxTokens.Space.Lg).border(EgvoxTokens.Space.Xs / 2, EgvoxTokens.Camera.BarText, CircleShape)
            .padding(EgvoxTokens.Space.Xs).graphicsLayer { this.alpha = alpha?.value ?: 1f }
            .background(EgvoxTokens.Camera.RecordSolid, CircleShape),
    )
}

/** There is only ever one banner. A [prompt] takes the place of the explanation, never of the warning itself. */
@Composable
private fun AlertBanner(alert: Recorder.Alert, prompt: PromptResolver.Outcome.Shown?) {
    val (title, body) = when (alert) {
        Recorder.Alert.Temperature -> R.string.record_alert_temperature to stringResource(R.string.record_alert_temperature_body)
        is Recorder.Alert.Storage ->
            R.string.record_alert_storage to stringResource(R.string.record_alert_storage_body, formatLength(alert.remainingMs))
        Recorder.Alert.Battery -> R.string.record_alert_battery to null
    }
    Banner(stringResource(title), LiveRegionMode.Assertive, prompt?.prompt?.text?.shown() ?: body, prompt?.live())
}

/** The sentence of the signed catalog. */
@Composable
private fun PromptBanner(shown: PromptResolver.Outcome.Shown) =
    Banner(shown.prompt.text.shown(), shown.live())

/** A screen reader reads a prompt out only when the phone has not just said it. */
private fun PromptResolver.Outcome.Shown.live() = LiveRegionMode.Polite.takeIf { !spoken }

private fun Modifier.announced(live: LiveRegionMode?) = if (live == null) this else semantics { liveRegion = live }

@Composable
private fun Banner(title: String, titleLive: LiveRegionMode?, body: String? = null, bodyLive: LiveRegionMode? = null) = Row(
    Modifier.fillMaxWidth().background(EgvoxTokens.Camera.AlertSurface)
        .padding(horizontal = EgvoxTokens.Space.Lg, vertical = EgvoxTokens.Space.Sm),
    horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
) {
    Icon(CaptureIcons.Alert, contentDescription = null, tint = EgvoxTokens.Camera.OnAlertSurface)
    Column {
        // Each line is announced by itself, so a new prompt does not repeat the warning above it.
        Text(title, Modifier.announced(titleLive), EgvoxTokens.Camera.OnAlertSurface, style = MaterialTheme.typography.titleMedium)
        if (body != null) {
            Text(body, Modifier.announced(bodyLive), EgvoxTokens.Camera.OnAlertSurface, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
private fun BottomBar(
    phone: PhoneReadings?,
    guidance: Guidance.View?,
    voice: Boolean?,
    onStop: () -> Unit,
    onAsk: () -> Unit,
) = Bar {
    // Without a model, or while it gives no results, the app says so instead of showing what was true before.
    val advice = guidance?.takeIf { it.outage == null }
    val stacked = largeText()
    if (advice != null && stacked) GuidanceChips(advice)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Lg),
                verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
            ) {
                // Large chips leave no room for readings, and a reading that is a problem has the banner.
                val crowded = advice != null && stacked
                val shown = phone.takeIf { !crowded }
                shown?.batteryPercent?.let {
                    val percent = NumberFormat.getPercentInstance(appLocale()).format(it / 100.0)
                    Reading(CaptureIcons.Battery, stringResource(R.string.preflight_battery), percent)
                }
                shown?.thermalState?.let {
                    Reading(CaptureIcons.Temperature, stringResource(R.string.preflight_temperature), stringResource(it.label()))
                }
                shown?.let {
                    val free = Formatter.formatShortFileSize(LocalContext.current, it.freeStorageBytes)
                    Reading(CaptureIcons.Storage, stringResource(R.string.preflight_storage), free)
                }
                voice?.let { on ->
                    val text = stringResource(if (on) R.string.record_voice_on else R.string.record_voice_off)
                    Reading(if (on) CaptureIcons.Voice else CaptureIcons.VoiceOff, stringResource(R.string.settings_voice), text, iconOnly = crowded)
                }
            }
            if (advice != null) {
                if (!stacked) GuidanceChips(advice)
            } else if (guidance != null || !stacked) {
                CameraText(stringResource(R.string.record_guidance_off), secondary = true)
            }
        }
        StopButton(onStop, onAsk)
    }
}

@Composable
private fun Reading(icon: ImageVector, name: String, value: String, iconOnly: Boolean = false) = Row(
    Modifier.clearAndSetSemantics { contentDescription = "$name: $value" },
    horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
    verticalAlignment = Alignment.CenterVertically,
) {
    CameraIcon(icon)
    if (!iconOnly) CameraText(value)
}

@Composable
private fun CameraIcon(icon: ImageVector) =
    Icon(icon, contentDescription = null, tint = EgvoxTokens.Camera.BarText, modifier = Modifier.size(EgvoxTokens.Size.Icon))

@Composable
private fun CameraText(text: String, strong: Boolean = false, secondary: Boolean = false) = Text(
    text,
    style = if (strong) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyMedium,
    color = if (secondary) EgvoxTokens.Camera.BarTextSecondary else EgvoxTokens.Camera.BarText,
)

/** Holding it for a second stops at once. A tap, also from a screen reader, asks first while the recording goes on. */
@Composable
private fun StopButton(onStop: () -> Unit, onAsk: () -> Unit) {
    var progress by remember { mutableFloatStateOf(0f) }
    val scope = rememberCoroutineScope()
    val view = LocalView.current
    val stop by rememberUpdatedState(onStop)
    val ask by rememberUpdatedState(onAsk)
    val name = stringResource(R.string.record_hold_to_stop)
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
        modifier = Modifier
            .pointerInput(Unit) {
                detectTapGestures(
                    onPress = {
                        val hold = scope.launch {
                            // Not an animation: with animations switched off that would be over at once.
                            val from = withFrameMillis { it }
                            while (progress < 1) {
                                progress = withFrameMillis { (it - from).toFloat() / EgvoxTokens.MotionMs.StopHold }
                            }
                            view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                            stop()
                        }
                        tryAwaitRelease()
                        hold.cancel()
                        progress = 0f
                    },
                    // Without this a long press that was let go too early would count as a tap.
                    onLongPress = {},
                    onTap = { ask() },
                )
            }
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = name
                onClick { ask(); true }
            },
    ) {
        Box(
            Modifier.size(EgvoxTokens.Size.RecordButton).background(EgvoxTokens.Camera.RecordSolid, CircleShape)
                .drawWithContent {
                    val ring = EgvoxTokens.Space.Xs.toPx()
                    drawArc(
                        EgvoxTokens.Camera.OnRecordSolid, -90f, 360 * progress.coerceAtMost(1f), useCenter = false,
                        topLeft = Offset(ring, ring), size = Size(size.width - 2 * ring, size.height - 2 * ring),
                        style = Stroke(ring),
                    )
                    drawContent()
                },
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(EgvoxTokens.Size.Icon).background(EgvoxTokens.Camera.OnRecordSolid, MaterialTheme.shapes.extraSmall))
        }
        Text(
            name,
            style = MaterialTheme.typography.labelMedium,
            color = EgvoxTokens.Camera.BarText,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun StopQuestion(log: RecordingLog, runningMs: Long, onStop: () -> Unit, onDismiss: () -> Unit) {
    val missing = log.terms.minDurationMs - runningMs
    AlertDialog(
        onDismissRequest = onDismiss,
        shape = MaterialTheme.shapes.large,
        title = { Text(stringResource(R.string.record_stop_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm)) {
                Text(stringResource(R.string.record_stop_body))
                if (missing > 0) Text(stringResource(R.string.record_stop_below_minimum, formatLength(missing)))
            }
        },
        confirmButton = { TextButton(onStop) { Text(stringResource(R.string.record_stop_now)) } },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.record_keep)) } },
    )
}
