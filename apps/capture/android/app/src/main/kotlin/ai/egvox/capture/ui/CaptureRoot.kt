package ai.egvox.capture.ui

import ai.egvox.capture.AppContainer
import ai.egvox.capture.R
import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.ui.components.BrandLockup
import ai.egvox.capture.ui.components.MessageScreen
import ai.egvox.capture.ui.shell.Shell
import ai.egvox.capture.ui.signin.MfaScreen
import ai.egvox.capture.ui.signin.SignInScreen
import ai.egvox.capture.ui.signin.SignInViewModel
import ai.egvox.capture.ui.theme.BrandGradientBrush
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel

@Composable
fun CaptureRoot(container: AppContainer?) {
    Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) {
        if (container == null) {
            MessageScreen(stringResource(R.string.config_missing_title), stringResource(R.string.config_missing_body))
            return@Surface
        }
        val auth by container.sessions.state.collectAsStateWithLifecycle()
        val account by container.account.collectAsStateWithLifecycle()
        val signIn = viewModel { SignInViewModel(container.sessions) }
        when (val state = auth) {
            AuthState.Loading -> Splash()
            // Teal links reach 4.5:1 on the card surface but not on the base background.
            is AuthState.SignedOut -> Surface(Modifier.fillMaxSize()) { SignInScreen(signIn, state.reason) }
            AuthState.MfaRequired -> Surface(Modifier.fillMaxSize()) { MfaScreen(signIn) }
            is AuthState.SignedIn -> {
                val scope = account?.takeIf { it.userId == state.userId }
                if (scope == null) {
                    Splash()
                } else {
                    LifecycleStartEffect(scope) {
                        scope.detection.sync()
                        onStopOrDispose {}
                    }
                    Shell(container, scope, state.email)
                }
            }
        }
    }
}

@Composable
private fun Splash() {
    Box(Modifier.fillMaxSize().background(BrandGradientBrush).safeDrawingPadding(), contentAlignment = Alignment.Center) {
        BrandLockup(Modifier.padding(EgvoxTokens.Space.Xl))
    }
}
