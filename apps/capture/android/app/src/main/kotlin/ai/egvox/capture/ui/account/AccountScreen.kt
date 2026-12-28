package ai.egvox.capture.ui.account

import ai.egvox.capture.AppLanguage
import ai.egvox.capture.R
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.record.VoiceSettings
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.formatBytes
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.upload.Uploads
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberSliderState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun AccountScreen(
    email: String,
    version: String,
    onBack: () -> Unit,
    onDevices: () -> Unit,
    onMountingTutorial: () -> Unit,
    recordings: List<RecordingLog>,
    uploads: Uploads,
    usedBytes: () -> Long,
    voice: VoiceSettings,
    onUploads: () -> Unit,
    onSignOut: (deleteRecordings: Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    val links = LocalUriHandler.current
    var confirmSignOut by rememberSaveable { mutableStateOf(false) }
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        BackHeader(stringResource(R.string.profile_title), onBack)
        Text(email, style = MaterialTheme.typography.bodyLarge)
        CaptureCard {
            LinkRow(stringResource(R.string.settings_devices), onDevices)
            LinkRow(stringResource(R.string.headstrap_title), onMountingTutorial)
            LinkRow(stringResource(R.string.settings_legal)) { links.openUri(WebLinks.LEGAL) }
            LinkRow(stringResource(R.string.settings_help)) { links.openUri(WebLinks.HELP) }
        }
        VoiceCard(voice)
        UploadCard(uploads)
        StorageCard(recordings, usedBytes)
        LanguageCard()
        SecondaryButton(stringResource(R.string.signout_action), { confirmSignOut = true }, destructive = true)
        Text(
            stringResource(R.string.settings_version, version),
            style = MaterialTheme.typography.labelSmall,
            color = CaptureTheme.colors.textSecondary,
        )
    }
    val pending = recordings.count { it.savedMs > 0 }
    if (confirmSignOut && pending > 0) {
        PendingDialog(pending, onUploads, { onSignOut(true) }, { confirmSignOut = false })
    } else if (confirmSignOut) {
        ConfirmDialog(
            title = stringResource(R.string.signout_title),
            action = stringResource(R.string.signout_action),
            onConfirm = { onSignOut(false) },
            onDismiss = { confirmSignOut = false },
        )
    }
}

/** Offers the queue first; only the red button deletes anything (SEC-APP-9). */
@Composable
private fun PendingDialog(count: Int, onUploads: () -> Unit, onDelete: () -> Unit, onDismiss: () -> Unit) = AlertDialog(
    onDismissRequest = onDismiss,
    shape = MaterialTheme.shapes.large,
    title = { Text(stringResource(R.string.signout_title)) },
    text = { Text(stringResource(R.string.signout_pending_body, count.toString())) },
    confirmButton = {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm)) {
            PrimaryButton(stringResource(R.string.signout_open_uploads), onUploads)
            SecondaryButton(stringResource(R.string.signout_delete), onDelete, Modifier.fillMaxWidth(), destructive = true)
            TextButton(onDismiss, Modifier.fillMaxWidth()) { Text(stringResource(R.string.action_cancel)) }
        }
    },
)

@Composable
private fun UploadCard(uploads: Uploads) {
    val state by uploads.state.collectAsStateWithLifecycle()
    CaptureCard {
        Text(stringResource(R.string.settings_upload_network), style = MaterialTheme.typography.titleMedium)
        Column(Modifier.selectableGroup()) {
            ChoiceRow(stringResource(R.string.settings_upload_wifi), !state.overMobile) { uploads.setOverMobile(false) }
            ChoiceRow(stringResource(R.string.settings_upload_mobile), state.overMobile) { uploads.setOverMobile(true) }
        }
    }
}

/** The person can switch the voice off and still sees and feels the prompts (FR-C-53). */
@Composable
private fun VoiceCard(settings: VoiceSettings) {
    var on by remember { mutableStateOf(settings.voiceOn) }
    val volume = rememberSliderState(settings.voiceVolume, trackRange = LOWEST_VOLUME..1f)
    val name = stringResource(R.string.settings_voice_volume)
    CaptureCard {
        Row(
            Modifier
                .fillMaxWidth()
                .toggleable(on, role = Role.Switch) {
                    on = it
                    settings.voiceOn = it
                }
                .heightIn(min = EgvoxTokens.Size.TouchTarget),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
        ) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.settings_voice), style = MaterialTheme.typography.titleMedium)
                SecondaryText(stringResource(R.string.settings_voice_note))
            }
            Switch(on, onCheckedChange = null)
        }
        if (on) {
            Text(name, style = MaterialTheme.typography.bodyLarge)
            Slider(
                volume,
                onValueChange = { volume.value = it },
                onValueChangeFinished = { settings.voiceVolume = volume.value },
                modifier = Modifier.semantics { contentDescription = name },
            )
        }
    }
}

/** Silence is what the switch is for. */
private const val LOWEST_VOLUME = 0.1f

@Composable
private fun StorageCard(recordings: List<RecordingLog>, usedBytes: () -> Long) {
    val used by produceState<Long?>(null, recordings) { value = withContext(Dispatchers.IO) { usedBytes() } }
    CaptureCard {
        LabelledRow(stringResource(R.string.settings_storage)) {
            used?.let { Text(stringResource(R.string.settings_storage_used, formatBytes(it))) }
        }
    }
}

@Composable
private fun ChoiceRow(text: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .selectable(selected, role = Role.RadioButton, onClick = onClick)
            .heightIn(min = EgvoxTokens.Size.TouchTarget),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        RadioButton(selected = selected, onClick = null)
        Text(text, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun LinkRow(text: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = EgvoxTokens.Size.TouchTarget),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Icon(CaptureIcons.Forward, contentDescription = null, tint = CaptureTheme.colors.textSecondary)
    }
}

@Composable
private fun LanguageCard() {
    val selected = AppLanguage.current()
    CaptureCard {
        Text(stringResource(R.string.settings_language), style = MaterialTheme.typography.titleMedium)
        Column(Modifier.selectableGroup()) {
            for (language in AppLanguage.entries) {
                val name = when (language) {
                    AppLanguage.ENGLISH -> R.string.settings_language_en
                    AppLanguage.INDONESIAN -> R.string.settings_language_id
                }
                ChoiceRow(stringResource(name), language == selected) { AppLanguage.choose(language) }
            }
        }
    }
}
