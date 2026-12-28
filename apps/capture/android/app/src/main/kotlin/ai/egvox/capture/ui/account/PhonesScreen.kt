package ai.egvox.capture.ui.account

import ai.egvox.capture.R
import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.device.PhoneMatch
import ai.egvox.capture.core.device.PhoneModel
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Segments
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** The server knows the kinds of phones. Without that, nothing about the list is offered. */
val DeviceState.hasPhoneList: Boolean get() = this is DeviceState.Registered && phone != PhoneMatch.NotSent

private val PLATFORMS = listOf("android" to R.string.phones_android, "ios" to R.string.phones_iphone)

/** Phones with a good camera (FR-C-07). It is advice, so no phone is called unsupported. */
@Composable
fun PhonesScreen(viewModel: PhonesViewModel, thisDevice: DeviceState, onBack: () -> Unit, modifier: Modifier = Modifier) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val thisPhone = ((thisDevice as? DeviceState.Registered)?.phone as? PhoneMatch.Listed)?.model?.id
    var platform by rememberSaveable { mutableIntStateOf(0) }
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        item { BackHeader(stringResource(R.string.phones_title), onBack) }
        item { SecondaryText(stringResource(R.string.phones_body)) }
        item { Segments(PLATFORMS.map { stringResource(it.second) }, platform) { platform = it } }
        state.error?.let { item { ErrorNotice(it, viewModel::load) } }
        val brands = state.phones?.filter { it.platform == PLATFORMS[platform].first }?.groupBy { it.brand }
        when {
            brands == null -> if (state.error == null) items(2) { LoadingCard() }
            brands.isEmpty() -> item { CaptureCard { Text(stringResource(R.string.phones_empty)) } }
            else -> items(brands.toList(), key = { (brand) -> brand }) { (brand, phones) -> Brand(brand, phones, thisPhone) }
        }
    }
}

@Composable
private fun Brand(brand: String, phones: List<PhoneModel>, thisPhone: String?) = CaptureCard {
    Text(brand, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
    phones.forEachIndexed { index, phone ->
        if (index > 0) HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
        Column(verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
            Text(phone.name, style = MaterialTheme.typography.bodyLarge)
            if (phone.id == thisPhone) {
                StatusBadge(stringResource(R.string.settings_device_this), CaptureTheme.colors.info, CaptureIcons.Phone)
            }
            CameraNote(phone)
        }
    }
}

/** The badge and what it rests on. */
@Composable
fun Recommendation(phone: PhoneModel) {
    StatusBadge(stringResource(R.string.phone_recommended), CaptureTheme.colors.success, CaptureIcons.Check)
    CameraNote(phone)
}

@Composable
private fun CameraNote(phone: PhoneModel) {
    phone.cameraNote?.let { Text(it.shown(), style = MaterialTheme.typography.bodyMedium) }
    SecondaryText(stringResource(if (phone.teamTested) R.string.phone_source_tested else R.string.phone_source_published))
}
