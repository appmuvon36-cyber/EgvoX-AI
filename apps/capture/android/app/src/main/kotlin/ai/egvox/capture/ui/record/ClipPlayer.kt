package ai.egvox.capture.ui.record

import ai.egvox.capture.R
import ai.egvox.capture.record.StagedMedia
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.lowScreen
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import android.media.MediaPlayer
import android.view.Surface
import androidx.compose.foundation.AndroidExternalSurface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.LifecycleStartEffect
import java.io.IOException
import kotlinx.coroutines.delay

/**
 * Plays an encrypted clip. The platform player reads it through [StagedMedia], so no plain copy is made. [marks] are
 * moments on the timeline, in milliseconds. The file has no index, so the timeline shows the place and cannot be dragged.
 */
@Composable
fun ClipPlayer(key: Any, open: () -> StagedMedia?, aspect: Float, lengthMs: Long, marks: List<Long> = emptyList()) {
    var surface by remember(key) { mutableStateOf<Surface?>(null) }
    var playing by remember(key) { mutableStateOf(false) }
    var broken by remember(key) { mutableStateOf(false) }
    var positionMs by remember(key) { mutableLongStateOf(0) }
    var player by remember(key) { mutableStateOf<MediaPlayer?>(null) }

    DisposableEffect(key, surface) {
        val target = surface
        val media = if (target == null) null else open()
        val next = if (media == null) null else MediaPlayer()
        if (next != null) {
            next.setOnPreparedListener {
                player = it
                it.seekTo(0) // Draws the first picture.
            }
            next.setOnCompletionListener {
                playing = false
                positionMs = lengthMs
            }
            next.setOnErrorListener { _, _, _ ->
                playing = false
                broken = true
                true
            }
            try {
                next.setSurface(target)
                next.setDataSource(media)
                next.prepareAsync()
            } catch (_: IOException) {
                broken = true
            }
        }
        onDispose {
            player = null
            playing = false
            next?.release()
            media?.close()
        }
    }
    LifecycleStartEffect(key) {
        onStopOrDispose {
            if (playing) player?.pause()
            playing = false
        }
    }
    LaunchedEffect(playing, player) {
        while (playing) {
            player?.let { positionMs = it.currentPosition.toLong().coerceAtMost(lengthMs) }
            delay(POSITION_INTERVAL_MS)
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm)) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            ClipFrame(aspect) {
                AndroidExternalSurface(Modifier.matchParentSize()) {
                    onSurface { created, _, _ ->
                        surface = created
                        created.onDestroyed { surface = null }
                    }
                }
            }
        }
        if (broken) {
            Notice(stringResource(R.string.review_integrity_failed))
        } else {
            Timeline(positionMs, lengthMs, marks)
            Text(
                "${formatLength(positionMs)} / ${formatLength(lengthMs)}",
                style = MaterialTheme.typography.bodyMedium,
                color = CaptureTheme.colors.textSecondary,
            )
            SecondaryButton(
                stringResource(if (playing) R.string.review_pause else R.string.review_play),
                {
                    player?.let {
                        if (playing) it.pause() else it.start()
                        playing = !playing
                    }
                },
                Modifier.fillMaxWidth(),
                enabled = player != null,
            )
        }
    }
}

/** A video frame of [aspect] that never takes more than about half of the screen. */
@Composable
fun ClipFrame(aspect: Float, content: @Composable BoxScope.() -> Unit) {
    val limit = LocalWindowInfo.current.containerDpSize.height * if (lowScreen()) 0.7f else 0.45f
    Box(
        Modifier.heightIn(max = limit).aspectRatio(aspect, matchHeightConstraintsFirst = aspect < 1)
            .background(EgvoxTokens.Camera.BarSurface),
        content = content,
    )
}

@Composable
private fun Timeline(positionMs: Long, lengthMs: Long, marks: List<Long>) {
    val done = MaterialTheme.colorScheme.primary
    val rest = MaterialTheme.colorScheme.surfaceVariant
    val mark = CaptureTheme.colors.warning.text
    Canvas(Modifier.fillMaxWidth().height(EgvoxTokens.Space.Md)) {
        val bar = Size(size.width, size.height / 3)
        val top = size.height / 3
        fun at(ms: Long) = if (lengthMs > 0) size.width * ms.coerceIn(0, lengthMs) / lengthMs else 0f
        drawRect(rest, Offset(0f, top), bar)
        drawRect(done, Offset(0f, top), Size(at(positionMs), bar.height))
        val width = EgvoxTokens.Space.Xs.toPx() / 2
        for (ms in marks) drawRect(mark, Offset(at(ms) - width / 2, 0f), Size(width, size.height))
    }
}

private const val POSITION_INTERVAL_MS = 200L
