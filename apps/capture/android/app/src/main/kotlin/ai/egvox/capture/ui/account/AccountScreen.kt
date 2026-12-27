package ai.egvox.capture.ui.account

import ai.egvox.capture.AppLanguage
import ai.egvox.capture.R
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role

@Composable
fun AccountScreen(
    email: String,
    version: String,
    onBack: () -> Unit,
    onDevices: () -> Unit,
    onSignOut: () -> Unit,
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
            LinkRow(stringResource(R.string.settings_legal)) { links.openUri(WebLinks.LEGAL) }
            LinkRow(stringResource(R.string.settings_help)) { links.openUri(WebLinks.HELP) }
        }
        LanguageCard()
        SecondaryButton(stringResource(R.string.signout_action), { confirmSignOut = true })
        Text(
            stringResource(R.string.settings_version, version),
            style = MaterialTheme.typography.labelSmall,
            color = CaptureTheme.colors.textSecondary,
        )
    }
    if (confirmSignOut) {
        AlertDialog(
            onDismissRequest = { confirmSignOut = false },
            title = { Text(stringResource(R.string.signout_title)) },
            confirmButton = { TextButton(onClick = onSignOut) { Text(stringResource(R.string.signout_action)) } },
            dismissButton = {
                TextButton(onClick = { confirmSignOut = false }) { Text(stringResource(R.string.action_cancel)) }
            },
        )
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
                Row(
                    Modifier
                        .fillMaxWidth()
                        .selectable(language == selected, role = Role.RadioButton) { AppLanguage.choose(language) }
                        .heightIn(min = EgvoxTokens.Size.TouchTarget),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
                ) {
                    RadioButton(selected = language == selected, onClick = null)
                    Text(
                        stringResource(
                            when (language) {
                                AppLanguage.ENGLISH -> R.string.settings_language_en
                                AppLanguage.INDONESIAN -> R.string.settings_language_id
                            },
                        ),
                        style = MaterialTheme.typography.bodyLarge,
                    )
                }
            }
        }
    }
}
