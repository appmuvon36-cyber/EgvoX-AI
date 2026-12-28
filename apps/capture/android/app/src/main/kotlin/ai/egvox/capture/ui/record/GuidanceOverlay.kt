package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.core.model.Coverage
import ai.egvox.capture.core.model.Guidance
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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

/** One chip for each required object and for the hands. Colour never stands alone: there is an icon and a sentence. */
@Composable
fun GuidanceChips(view: Guidance.View) = FlowRow(
    horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
    verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs),
) {
    for (status in view.objects) {
        val name = status.name()
        when {
            status.state == Coverage.State.MISSING || status.state == Coverage.State.RECOVERING -> Chip(
                stringResource(R.string.record_object_missing, name), CaptureIcons.Alert,
                EgvoxTokens.Camera.AlertSurface, EgvoxTokens.Camera.OnAlertSurface,
            )
            // Not seen yet, or gone for a moment: neither of the two sentences would be true.
            status.state == Coverage.State.UNKNOWN || status.searching ->
                Chip(name, CaptureIcons.Pending, EgvoxTokens.Camera.BarSurface, EgvoxTokens.Camera.BarText)
            else -> Chip(
                stringResource(R.string.record_object_visible, name), CaptureIcons.Check,
                EgvoxTokens.Camera.ObjectVisible, EgvoxTokens.Camera.OnObjectVisible,
            )
        }
    }
    view.handCount?.let {
        val near = view.handsNearEdge
        Chip(
            stringResource(R.string.record_hands_visible, "$it"), if (near) CaptureIcons.Alert else CaptureIcons.Info,
            if (near) EgvoxTokens.Camera.AlertSurface else EgvoxTokens.Camera.BarSurface,
            if (near) EgvoxTokens.Camera.OnAlertSurface else EgvoxTokens.Camera.BarText,
        )
    }
}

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
