package ai.egvox.capture.ui.record

import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.camera.compose.CameraXViewfinder
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.ContentScale
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** What the camera sees. The whole picture is shown, because its edges decide whether both hands are in it. */
@Composable
fun Viewfinder(recorder: Recorder, modifier: Modifier = Modifier, grid: Boolean = false) {
    val request by recorder.viewfinder.collectAsStateWithLifecycle()
    Box(modifier.clipToBounds().background(EgvoxTokens.Camera.BarSurface)) {
        request?.let { CameraXViewfinder(it, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
        if (grid) HorizonGrid(Modifier.fillMaxSize())
    }
}

@Composable
private fun HorizonGrid(modifier: Modifier) = Canvas(modifier) {
    val colour = EgvoxTokens.Camera.BarText.copy(alpha = 0.6f)
    val stroke = EgvoxTokens.Space.Xs.toPx() / 4
    for (third in listOf(1f / 3, 2f / 3)) {
        drawLine(colour, Offset(size.width * third, 0f), Offset(size.width * third, size.height), stroke)
        drawLine(colour, Offset(0f, size.height * third), Offset(size.width, size.height * third), stroke)
    }
    drawLine(colour, Offset(0f, size.height / 2), Offset(size.width, size.height / 2), stroke * 2)
}
