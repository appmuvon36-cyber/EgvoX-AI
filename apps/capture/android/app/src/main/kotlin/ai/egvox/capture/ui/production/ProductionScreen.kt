package ai.egvox.capture.ui.production

import ai.egvox.capture.R
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.upload.ServerRecording
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LabelledRow
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import ai.egvox.capture.upload.Uploads
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.Instant

/** What this phone still has to send, and what the server has received. */
@Composable
fun ProductionScreen(uploads: Uploads, recorder: Recorder, onReview: (taskId: String) -> Unit, modifier: Modifier = Modifier) {
    val recordings by recorder.state.collectAsStateWithLifecycle()
    val state by uploads.state.collectAsStateWithLifecycle()
    var segment by rememberSaveable { mutableIntStateOf(0) }
    LaunchedEffect(segment) { if (segment == STATUS) uploads.refresh() }
    val names = listOf(stringResource(R.string.production_segment_upload), stringResource(R.string.production_segment_status))
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        item {
            Text(
                stringResource(R.string.nav_production),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics { heading() },
            )
        }
        item {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                names.forEachIndexed { index, name ->
                    SegmentedButton(
                        selected = index == segment,
                        onClick = { segment = index },
                        shape = SegmentedButtonDefaults.itemShape(index, names.size, MaterialTheme.shapes.small),
                        colors = SegmentedButtonDefaults.colors(
                            activeContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                            activeContentColor = MaterialTheme.colorScheme.primary,
                        ),
                        modifier = Modifier.heightIn(min = EgvoxTokens.Size.TouchTarget),
                    ) { Text(name) }
                }
            }
        }
        if (segment == STATUS) history(state, uploads::refresh) else queue(recordings, uploads, recorder, onReview)
    }
}

private const val STATUS = 1

private fun LazyListScope.queue(recordings: Recorder.State, uploads: Uploads, recorder: Recorder, onReview: (String) -> Unit) {
    val shown = recordings.recordings.filter { it.savedMs > 0 }.sortedByDescending { it.startedAt }
    when {
        !recordings.loaded -> item { LoadingCard() }
        shown.isEmpty() -> item { NothingRecorded() }
    }
    items(shown, key = { it.id }) { log ->
        if (log.state.sent) UploadCard(log, uploads, recorder) else UnsentCard(log) { onReview(log.terms.taskId) }
    }
}

/** Filmed, but the person has not sent it. It is listed here because signing out would delete it too. */
@Composable
private fun UnsentCard(log: RecordingLog, onReview: () -> Unit) = CaptureCard {
    RecordingHeader(log)
    UnsentBadge()
    if (log.state != RecordingState.RECORDING && log.state != RecordingState.FINALIZING) {
        SecondaryButton(stringResource(R.string.review_title), onReview, Modifier.fillMaxWidth())
    }
}

/** When it was filmed and how long it is. */
@Composable
fun RecordingHeader(log: RecordingLog) {
    log.startedAt?.let {
        Text(stringResource(R.string.upload_item_title, formatDate(it), formatTime(it)), style = MaterialTheme.typography.titleMedium)
    }
    LabelledRow(stringResource(R.string.review_duration)) { Text(formatLength(log.savedMs)) }
}

/** Nothing of it is on the server. */
@Composable
fun UnsentBadge() = StatusBadge(stringResource(R.string.upload_state_unsent), CaptureTheme.colors.warning, CaptureIcons.Pending)

private fun LazyListScope.history(state: Uploads.State, retry: () -> Unit) {
    state.error?.let { item { ErrorNotice(it, retry) } }
    val arrived = state.history?.filter { it.arrived }
    when {
        arrived == null -> if (state.refreshing) item { LoadingCard() }
        arrived.isEmpty() -> item { NothingRecorded() }
        else -> items(arrived, key = { it.id }) { ArrivedCard(it) }
    }
}

/** What has not arrived yet belongs to the queue of the phone that sends it. */
private val ServerRecording.arrived get() = verified || state == "UPLOADED"

/** Results of the review come with C10; until then only the arrival is stated. */
@Composable
private fun ArrivedCard(recording: ServerRecording) = CaptureCard {
    Text(formatInstant(Instant.parse(recording.createdAt)), style = MaterialTheme.typography.titleMedium)
    if (recording.verified) {
        StatusBadge(stringResource(R.string.upload_state_uploaded), CaptureTheme.colors.success, CaptureIcons.Check)
    } else {
        StatusBadge(stringResource(R.string.upload_state_server_check), CaptureTheme.colors.info, CaptureIcons.Pending)
    }
}

@Composable
private fun NothingRecorded() = CaptureCard {
    Text(stringResource(R.string.production_empty_title), style = MaterialTheme.typography.titleMedium)
    SecondaryText(stringResource(R.string.production_empty_body))
}
