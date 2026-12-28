package ai.egvox.capture.ui.record

import ai.egvox.capture.record.Recorder
import ai.egvox.capture.record.ScreenPicture
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.camera.compose.CameraXViewfinder
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.ContentScale
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** What the camera sees. The whole picture is shown, because its edges decide whether both hands are in it. */
@Composable
fun Viewfinder(recorder: Recorder, modifier: Modifier = Modifier, grid: Boolean = false) {
    val picture by recorder.viewfinder.collectAsStateWithLifecycle()
    Box(modifier.clipToBounds().background(EgvoxTokens.Camera.BarSurface), contentAlignment = Alignment.Center) {
        when (val shown = picture) {
            is ScreenPicture.Direct -> CameraXViewfinder(shown.request, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            is ScreenPicture.Drawn -> DrawnPicture(shown, Modifier.aspectRatio(shown.aspect))
            null -> Unit
        }
        if (grid) HorizonGrid(Modifier.fillMaxSize())
    }
}

@Composable
private fun DrawnPicture(picture: ScreenPicture.Drawn, modifier: Modifier) = key(picture) {
    AndroidExternalSurface(modifier) {
        onSurface { surface, width, height ->
            picture.show(surface, width, height)
            surface.onChanged { newWidth, newHeight -> picture.show(surface, newWidth, newHeight) }
            surface.onDestroyed { picture.hide(surface) }
        }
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
