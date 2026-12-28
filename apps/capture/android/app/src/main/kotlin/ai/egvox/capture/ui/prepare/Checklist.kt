package ai.egvox.capture.ui.prepare

import ai.egvox.capture.R
import ai.egvox.capture.core.task.CaptureProfile
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.Preflight
import ai.egvox.capture.core.task.ThermalState
import ai.egvox.capture.ui.appLocale
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import android.text.format.Formatter
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import java.text.NumberFormat


/** Only a limit stated in the signed profile can say "required"; the rest is information (FR-C-15). */
@Composable
fun Checklist(profile: CaptureProfile, phone: PhoneReadings, preflight: Preflight) {
    val limits = profile.preflight
    CaptureCard {
        Item(R.string.preflight_permission, if (preflight.camera) Preflight.Item.READY else Preflight.Item.BLOCKED)
        val free = fileSize(phone.freeStorageBytes)
        val needed = limits.minFreeStorageBytes
        Item(
            R.string.preflight_storage,
            preflight.storage,
            if (needed == null) free else stringResource(R.string.preflight_storage_value, free, fileSize(needed)),
            storageHelp(profile, phone),
        )
        Item(
            R.string.preflight_battery,
            preflight.battery,
            phone.batteryPercent?.let { NumberFormat.getPercentInstance(appLocale()).format(it / 100.0) },
            stringResource(R.string.preflight_blocked_battery),
        )
        Item(
            R.string.preflight_temperature,
            preflight.temperature,
            phone.thermalState?.let { stringResource(it.label()) },
            stringResource(R.string.preflight_blocked_temperature),
        )
        Item(
            R.string.preflight_network,
            Preflight.Item.INFORMATION,
            stringResource(R.string.preflight_network_info, stringResource(phone.network.label())),
        )
        Item(
            R.string.preflight_mounting,
            if (preflight.mountingConfirmed) Preflight.Item.READY else Preflight.Item.BLOCKED,
            blockedHelp = stringResource(R.string.preflight_blocked_mounting),
            last = true,
        )
    }
}

/** Why recording cannot start: the first reason in the order of the list. */
@Composable
fun blockedReason(profile: CaptureProfile, phone: PhoneReadings, preflight: Preflight): String? = when {
    preflight.storage == Preflight.Item.BLOCKED -> storageHelp(profile, phone)
    preflight.battery == Preflight.Item.BLOCKED -> stringResource(R.string.preflight_blocked_battery)
    preflight.temperature == Preflight.Item.BLOCKED -> stringResource(R.string.preflight_blocked_temperature)
    !preflight.mountingConfirmed -> stringResource(R.string.preflight_blocked_mounting)
    else -> null
}

@Composable
private fun storageHelp(profile: CaptureProfile, phone: PhoneReadings): String? = profile.preflight.minFreeStorageBytes
    ?.let { stringResource(R.string.preflight_blocked_storage, fileSize(it - phone.freeStorageBytes)) }

@Composable
private fun Item(
    @StringRes label: Int,
    state: Preflight.Item,
    value: String? = null,
    blockedHelp: String? = null,
    last: Boolean = false,
) {
    Column(verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
        LabelledRow(stringResource(label), detail = value?.let { { SecondaryText(it) } }) {
            when (state) {
                Preflight.Item.READY ->
                    StatusBadge(stringResource(R.string.preflight_state_ok), CaptureTheme.colors.success, CaptureIcons.Check)
                Preflight.Item.BLOCKED ->
                    StatusBadge(stringResource(R.string.preflight_state_required), CaptureTheme.colors.danger, CaptureIcons.Alert)
                Preflight.Item.INFORMATION ->
                    StatusBadge(stringResource(R.string.preflight_state_info), CaptureTheme.colors.info, CaptureIcons.Info)
            }
        }
        if (state == Preflight.Item.BLOCKED && blockedHelp != null) {
            Text(
                blockedHelp,
                style = MaterialTheme.typography.bodyMedium,
                color = CaptureTheme.colors.danger.text,
                textAlign = TextAlign.Start,
            )
        }
    }
    if (!last) HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
}

@Composable
private fun fileSize(bytes: Long): String = Formatter.formatShortFileSize(LocalContext.current, bytes)

fun ThermalState.label(): Int = when (this) {
    ThermalState.NOMINAL -> R.string.preflight_temperature_normal
    ThermalState.FAIR -> R.string.preflight_temperature_fair
    ThermalState.SERIOUS -> R.string.preflight_temperature_serious
    ThermalState.CRITICAL -> R.string.preflight_temperature_high
}

private fun PhoneReadings.Network.label(): Int = when (this) {
    PhoneReadings.Network.WIFI -> R.string.network_wifi
    PhoneReadings.Network.CELLULAR -> R.string.network_mobile
    PhoneReadings.Network.OTHER -> R.string.network_other
    PhoneReadings.Network.NONE -> R.string.network_none
}
