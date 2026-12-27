package ai.egvox.capture

import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.theme.CaptureTheme
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen

class MainActivity : AppCompatActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        super.onCreate(savedInstanceState)
        hideFromAppSwitcher()
        enableEdgeToEdge()
        val container = (application as CaptureApplication).container
        setContent { CaptureTheme { CaptureRoot(container) } }
    }

    /** Android 12 and older can only hide the app-switcher preview by also blocking screenshots. */
    private fun hideFromAppSwitcher() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}
