package ai.egvox.capture.ui.record

import android.app.Activity
import android.content.pm.ActivityInfo
import android.hardware.display.DisplayManager
import android.view.Surface
import androidx.activity.compose.LocalActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.compose.LifecycleStartEffect

/**
 * Turns the screen the way the task wants its video. It stays that way until [ReleaseOrientation] leaves: letting go
 * between two steps could turn the picture just as the recording starts.
 */
@Composable
fun FollowOrientation(landscape: Boolean, locked: Boolean) {
    val activity = LocalActivity.current ?: return
    DisposableEffect(activity, landscape, locked) {
        activity.requestedOrientation = when {
            // The phone may lie in any direction in the headstrap; the picture keeps the one it started with.
            locked -> ActivityInfo.SCREEN_ORIENTATION_LOCKED
            landscape -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            else -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
        }
        onDispose {}
    }
}

@Composable
fun ReleaseOrientation() {
    val activity = LocalActivity.current ?: return
    DisposableEffect(activity) {
        onDispose { activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED }
    }
}

/** `Surface.ROTATION_*`. A half turn changes it without any change of the configuration, so the display is asked. */
@Composable
fun rememberDisplayRotation(): State<Int> {
    val view = LocalView.current
    val rotation = remember { mutableIntStateOf(view.display?.rotation ?: Surface.ROTATION_0) }
    val displays = LocalContext.current.getSystemService(DisplayManager::class.java)
    DisposableEffect(view, displays) {
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayChanged(displayId: Int) {
                view.display?.let { rotation.intValue = it.rotation }
            }
            override fun onDisplayAdded(displayId: Int) = Unit
            override fun onDisplayRemoved(displayId: Int) = Unit
        }
        displays.registerDisplayListener(listener, null)
        listener.onDisplayChanged(0)
        onDispose { displays.unregisterDisplayListener(listener) }
    }
    return rotation
}

/** Runs [onLeave] when the person leaves the screen or the app, but not when the system only builds the screen again. */
@Composable
fun OnLeave(onLeave: () -> Unit) {
    val activity: Activity? = LocalActivity.current
    val latest by rememberUpdatedState(onLeave)
    LifecycleStartEffect(activity) {
        onStopOrDispose { if (activity?.isChangingConfigurations != true) latest() }
    }
}

@Composable
fun KeepScreenOn() {
    val view = LocalView.current
    DisposableEffect(view) {
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
}

/** Hides the system bars. A swipe from the edge shows them for a moment. */
@Composable
fun FullScreen() {
    val window = LocalActivity.current?.window ?: return
    val view = LocalView.current
    DisposableEffect(window) {
        val bars = WindowCompat.getInsetsController(window, view)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars.hide(WindowInsetsCompat.Type.systemBars())
        onDispose { bars.show(WindowInsetsCompat.Type.systemBars()) }
    }
}
