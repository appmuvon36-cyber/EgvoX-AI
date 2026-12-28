package ai.egvox.capture.ui.account

import ai.egvox.capture.R
import ai.egvox.capture.core.device.Device
import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.device.PhoneMatch
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.Instant

@Composable
fun DevicesScreen(viewModel: DevicesViewModel, thisDevice: DeviceState, onBack: () -> Unit, onPhones: () -> Unit, modifier: Modifier = Modifier) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val thisDeviceId = (thisDevice as? DeviceState.Registered)?.deviceId
    var revoking by remember { mutableStateOf<Device?>(null) }
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        BackHeader(stringResource(R.string.settings_devices), onBack)
        state.error?.let { ErrorNotice(it, viewModel::load) }
        if (state.busy) LoadingCard()
        for (device in state.devices.orEmpty()) {
            DeviceRow(device, isThisDevice = device.id == thisDeviceId, onRevoke = { revoking = device })
        }
        if (thisDevice.hasPhoneList) {
            SecondaryButton(stringResource(R.string.phones_action), onPhones, Modifier.fillMaxWidth())
        }
    }
    revoking?.let { device ->
        ConfirmDialog(
            title = stringResource(R.string.settings_device_revoke_title, device.name),
            body = stringResource(R.string.settings_device_revoke_body),
            action = stringResource(R.string.settings_device_revoke),
            onConfirm = {
                revoking = null
                viewModel.revoke(device.id)
            },
            onDismiss = { revoking = null },
        )
    }
}

@Composable
private fun DeviceRow(device: Device, isThisDevice: Boolean, onRevoke: () -> Unit) {
    CaptureCard {
        Text(device.name, style = MaterialTheme.typography.titleMedium)
        Text(
            if (isThisDevice) {
                stringResource(R.string.settings_device_this)
            } else {
                stringResource(R.string.settings_device_last_active, lastActive(device))
            },
            style = MaterialTheme.typography.bodyMedium,
            color = CaptureTheme.colors.textSecondary,
        )
        if (isThisDevice) {
            when (val phone = device.phone) {
                PhoneMatch.NotSent -> Unit
                PhoneMatch.NotListed -> SecondaryText(stringResource(R.string.phone_not_listed))
                is PhoneMatch.Listed -> if (phone.model.recommended) Recommendation(phone.model)
            }
        }
        if (!isThisDevice) SecondaryButton(stringResource(R.string.settings_device_revoke), onRevoke, destructive = true)
    }
}

private fun lastActive(device: Device): String =
    runCatching { formatInstant(Instant.parse(device.lastSeenAt)) }.getOrDefault(device.lastSeenAt)
