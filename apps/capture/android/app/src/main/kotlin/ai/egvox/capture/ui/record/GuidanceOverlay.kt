package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.core.model.Coverage
import ai.egvox.capture.core.model.Guidance
import ai.egvox.capture.ui.components.largeText
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.EgvoxTokens
import android.content.res.Configuration
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextOverflow

@Composable
private fun Guidance.ObjectStatus.name(): String = label?.shown() ?: key

/** Frames around the required objects that are in the picture now (FR-C-43). [aspect] is that of the recorded video. */
@Composable
fun ObjectBoxes(view: Guidance.View, aspect: Float, modifier: Modifier = Modifier) = BoxWithConstraints(
    // The chips say the same in words, so a screen reader skips the frames.
    modifier.clearAndSetSemantics {},
) {
    // The viewfinder shows the whole picture in the middle, with bars where the screen has another shape.
    val width = minOf(maxWidth, maxHeight * aspect)
    val height = width / aspect
    Box(Modifier.align(Alignment.Center).size(width, height)) {
        for (status in view.objects) {
            val box = status.box ?: continue
            Box(
                Modifier.offset(width * box.left, height * box.top)
                    .size(width * (box.right - box.left), height * (box.bottom - box.top))
                    .border(EgvoxTokens.Space.Xs / 2, EgvoxTokens.Camera.ObjectVisible),
            ) {
                Text(
                    status.name(),
                    style = MaterialTheme.typography.labelMedium,
                    color = EgvoxTokens.Camera.OnObjectVisible,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.background(EgvoxTokens.Camera.ObjectVisible).padding(horizontal = EgvoxTokens.Space.Xs),
                )
            }
        }
    }
}

/**
 * One chip for each required object and for the hands, the ones that need attention first. Colour never stands alone:
 * there is an icon and a sentence.
 */
@Composable
fun GuidanceChips(view: Guidance.View) = Column(verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
    Text(
        stringResource(R.string.advisory_label),
        style = MaterialTheme.typography.labelMedium, color = EgvoxTokens.Camera.BarTextSecondary,
    )
    val objects = view.objects.sortedBy { it.urgency() }
    val little = largeText() || LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    val shown = objects.take(if (little) 2 else 4).groupBy { it.urgency() }
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
    ) {
        for (status in shown[Urgency.MISSING].orEmpty()) {
            Chip(
                stringResource(R.string.record_object_missing, status.name()), CaptureIcons.Alert,
                EgvoxTokens.Camera.AlertSurface, EgvoxTokens.Camera.OnAlertSurface,
            )
        }
        for (status in shown[Urgency.UNSURE].orEmpty()) NeutralChip(status.name(), CaptureIcons.Pending)
        view.handCount?.let {
            if (view.handsNearEdge) {
                Chip(
                    stringResource(R.string.record_hands_near_edge), CaptureIcons.Alert,
                    EgvoxTokens.Camera.AlertSurface, EgvoxTokens.Camera.OnAlertSurface,
                )
            } else {
                NeutralChip(stringResource(R.string.record_hands_visible, "$it"), CaptureIcons.Info)
            }
        }
        for (status in shown[Urgency.VISIBLE].orEmpty()) {
            Chip(
                stringResource(R.string.record_object_visible, status.name()), CaptureIcons.Check,
                EgvoxTokens.Camera.ObjectVisible, EgvoxTokens.Camera.OnObjectVisible,
            )
        }
        val more = objects.size - shown.values.sumOf { it.size }
        if (more > 0) NeutralChip(stringResource(R.string.record_objects_more, "$more"), CaptureIcons.Info)
    }
}

/** In the order in which the chips are shown and kept. */
private enum class Urgency { MISSING, UNSURE, VISIBLE }

private fun Guidance.ObjectStatus.urgency() = when {
    state == Coverage.State.MISSING -> Urgency.MISSING
    // Not seen yet, gone for a moment, or back but not for long enough: neither sentence would be true.
    state == Coverage.State.UNKNOWN || state == Coverage.State.RECOVERING || searching -> Urgency.UNSURE
    else -> Urgency.VISIBLE
}

@Composable
private fun NeutralChip(text: String, icon: ImageVector) =
    Chip(text, icon, EgvoxTokens.Camera.BarSurface, EgvoxTokens.Camera.BarText)

@Composable
private fun Chip(text: String, icon: ImageVector, surface: Color, on: Color) = Row(
    Modifier.background(surface, MaterialTheme.shapes.small)
        .border(EgvoxTokens.Space.Xs / 4, on.copy(alpha = 0.4f), MaterialTheme.shapes.small)
        .padding(horizontal = EgvoxTokens.Space.Sm, vertical = EgvoxTokens.Space.Xs),
    horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
    verticalAlignment = Alignment.CenterVertically,
) {
    Icon(icon, contentDescription = null, tint = on, modifier = Modifier.size(EgvoxTokens.Size.Icon))
    Text(text, style = MaterialTheme.typography.bodyMedium, color = on)
}
