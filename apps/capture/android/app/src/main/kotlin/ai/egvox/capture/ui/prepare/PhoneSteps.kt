package ai.egvox.capture.ui.prepare

import ai.egvox.capture.R
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureTheme
import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics

enum class CapturePermission(
    val permission: String,
    @param:StringRes val title: Int,
    @param:StringRes val body: Int,
    @param:StringRes val action: Int,
) {
    CAMERA(
        Manifest.permission.CAMERA,
        R.string.permission_camera_title, R.string.permission_camera_body, R.string.permission_camera_action,
    ),
    MICROPHONE(
        Manifest.permission.RECORD_AUDIO,
        R.string.permission_microphone_title, R.string.permission_microphone_body, R.string.permission_microphone_action,
    ),
}

/** Says why before the system asks. The caller notices the permission itself and moves on. */
@Composable
fun PermissionStep(request: CapturePermission, onBack: () -> Unit, modifier: Modifier) {
    val context = LocalContext.current
    var denied by rememberSaveable(request) { mutableStateOf(false) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { denied = !it }
    ScreenWithActions(
        modifier,
        actions = {
            // After a second refusal Android answers without asking, so settings is the way that always works.
            if (denied) {
                PrimaryButton(stringResource(R.string.action_open_settings), {
                    context.startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)),
                    )
                })
                SecondaryButton(stringResource(request.action), { launcher.launch(request.permission) }, Modifier.fillMaxWidth())
            } else {
                PrimaryButton(stringResource(request.action), { launcher.launch(request.permission) })
            }
        },
    ) {
        BackHeader(stringResource(request.title), onBack)
        CaptureCard { Text(stringResource(request.body), style = MaterialTheme.typography.bodyLarge) }
        if (denied) Notice(stringResource(R.string.permission_denied_body), tone = CaptureTheme.colors.warning)
    }
}

private val STEPS = listOf(
    R.string.headstrap_step1_title to R.string.headstrap_step1_body,
    R.string.headstrap_step2_title to R.string.headstrap_step2_body,
    R.string.headstrap_step3_title to R.string.headstrap_step3_body,
)

/** Three steps in words. Photos follow when the owner supplies them; drawings must not stand in for them. */
@Composable
fun MountingTutorial(onDone: () -> Unit, onBack: () -> Unit, modifier: Modifier) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    val (title, body) = STEPS[step]
    ScreenWithActions(
        modifier,
        actions = {
            PrimaryButton(stringResource(R.string.action_continue), { if (step == STEPS.lastIndex) onDone() else step++ })
            if (step < STEPS.lastIndex) {
                SecondaryButton(stringResource(R.string.headstrap_skip), onDone, Modifier.fillMaxWidth())
            }
        },
    ) {
        BackHeader(stringResource(R.string.headstrap_title), { if (step == 0) onBack() else step-- })
        CaptureCard(Modifier.semantics { liveRegion = LiveRegionMode.Polite }) {
            SecondaryText(stringResource(R.string.headstrap_step_progress, "${step + 1}", "${STEPS.size}"))
            Text(stringResource(title), style = MaterialTheme.typography.titleLarge)
            Text(stringResource(body), style = MaterialTheme.typography.bodyLarge)
        }
    }
}
