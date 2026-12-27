package ai.egvox.capture.ui.tasks

import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.task.TaskSummary
import ai.egvox.capture.data.Saved
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.components.StatusBadge
import ai.egvox.capture.ui.countryName
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.formatRemaining
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.Duration
import java.time.Instant

@Composable
fun TasksScreen(model: TasksModel, onOpen: (String) -> Unit, modifier: Modifier = Modifier) {
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { model.refresh() }
    var category by rememberSaveable { mutableStateOf<String?>(null) }
    var duration by rememberSaveable { mutableStateOf<String?>(null) }
    var equipment by rememberSaveable { mutableStateOf<String?>(null) }
    val tasks = state.saved?.value.orEmpty()
    val shown = tasks.filter {
        (category == null || it.category?.slug == category) &&
            (duration == null || it.durationKey() == duration) &&
            (equipment == null || equipment in it.mounting)
    }
    LazyColumn(
        modifier.fillMaxSize(),
        contentPadding = PaddingValues(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        item {
            Text(
                stringResource(R.string.tasks_title),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics { heading() },
            )
        }
        item { ListProblem(state, model::refresh) }
        when {
            state.saved == null -> if (state.refreshing) items(3) { LoadingCard() }
            tasks.isEmpty() -> item { EmptyTasks() }
            else -> {
                item {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm)) {
                        Filter(
                            R.string.tasks_filter_category, category,
                            tasks.mapNotNull { it.category }.distinctBy { it.slug }.map { it.slug to it.label() },
                        ) { category = it }
                        Filter(
                            R.string.tasks_filter_duration, duration,
                            tasks.distinctBy { it.durationKey() }.sortedBy { it.maxDurationMs }
                                .map { it.durationKey() to durationText(it.minDurationMs, it.maxDurationMs) },
                        ) { duration = it }
                        Filter(
                            R.string.tasks_filter_equipment, equipment,
                            tasks.flatMap { it.mounting }.distinct().map { it to stringResource(mountingLabel(it)) },
                        ) { equipment = it }
                    }
                }
                if (shown.isEmpty()) {
                    item {
                        CaptureCard {
                            Text(stringResource(R.string.tasks_filtered_empty_title), style = MaterialTheme.typography.titleMedium)
                            SecondaryButton(stringResource(R.string.tasks_filter_reset), {
                                category = null
                                duration = null
                                equipment = null
                            })
                        }
                    }
                }
                items(shown, key = { it.id }) { TaskCard(it, { onOpen(it.id) }) }
            }
        }
    }
}

private fun TaskSummary.durationKey() = "$minDurationMs-$maxDurationMs"

/** Offline or failed, but never confused with an empty list. */
@Composable
fun ListProblem(state: TasksModel.State, retry: () -> Unit) {
    val error = state.error ?: return
    val saved = state.saved
    when {
        error is ApiException.Offline && saved != null -> OfflineNotice(saved, retry)
        saved == null && error !is ApiException.Offline -> Column(
            verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
        ) {
            Text(stringResource(R.string.tasks_error_title), style = MaterialTheme.typography.titleMedium)
            ErrorNotice(error, retry)
        }
        else -> ErrorNotice(error, retry)
    }
}

@Composable
fun OfflineNotice(saved: Saved<*>, retry: () -> Unit, extra: String? = null) = Notice(
    stringResource(R.string.status_offline_title),
    body = listOfNotNull(stringResource(R.string.status_offline_body, formatInstant(saved.at)), extra).joinToString(" "),
    tone = CaptureTheme.colors.info,
    actionLabel = stringResource(R.string.action_retry),
    onAction = retry,
)

@Composable
fun EmptyTasks() = CaptureCard {
    Text(stringResource(R.string.home_empty_title), style = MaterialTheme.typography.titleMedium)
    Text(
        stringResource(R.string.home_empty_body),
        style = MaterialTheme.typography.bodyMedium,
        color = CaptureTheme.colors.textSecondary,
    )
}

/** Shown only when it can narrow the list. */
@Composable
private fun Filter(label: Int, selected: String?, options: List<Pair<String, String>>, onSelect: (String?) -> Unit) {
    if (options.size < 2 && selected == null) return
    var open by remember { mutableStateOf(false) }
    Box {
        FilterChip(
            selected = selected != null,
            onClick = { open = true },
            label = { Text(options.firstOrNull { it.first == selected }?.second ?: stringResource(label)) },
            trailingIcon = { Icon(CaptureIcons.Down, contentDescription = null) },
        )
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for ((value, text) in listOf(null to stringResource(R.string.tasks_filter_all)) + options) {
                DropdownMenuItem(text = { Text(text) }, onClick = {
                    open = false
                    onSelect(value)
                })
            }
        }
    }
}

@Composable
private fun TaskCard(task: TaskSummary, onOpen: () -> Unit) {
    CaptureCard(Modifier.clip(MaterialTheme.shapes.medium).clickable(role = Role.Button, onClick = onOpen)) {
        task.reservation?.let { ReservationBadge(it.expiresAt) }
        Text(task.title, style = MaterialTheme.typography.titleMedium)
        SecondaryText(
            listOfNotNull(
                task.category?.label(),
                durationText(task.minDurationMs, task.maxDurationMs),
                mountingText(task.mounting),
            ).joinToString(" · "),
        )
        SecondaryText(stringResource(R.string.task_location, task.allowedCountries.joinToString(", ", transform = ::countryName)))
        SecondaryText(stringResource(R.string.task_deadline, formatInstant(task.windowEnd)))
        SecondaryText(stringResource(R.string.task_slots_left, task.slotsRemaining.toString()))
        Text(formatMoney(task.reward.grossMinor, task.reward.currency), style = MaterialTheme.typography.titleMedium)
        SecondaryText(rewardBasis(task.reward))
        SecondaryText(stringResource(R.string.task_reward_source))
    }
}

@Composable
fun SecondaryText(text: String) =
    Text(text, style = MaterialTheme.typography.bodyMedium, color = CaptureTheme.colors.textSecondary)

@Composable
fun ReservationBadge(expiresAt: Instant) {
    val now by rememberNow()
    StatusBadge(
        stringResource(R.string.home_reservation_left, formatRemaining(Duration.between(now, expiresAt))),
        CaptureTheme.colors.warning,
        CaptureIcons.Pending,
    )
}

/** The reserved task. Its actions are left out where the screen already offers them. */
@Composable
fun ActiveTask(task: TaskSummary, onOpen: (() -> Unit)? = null, onPrepare: (() -> Unit)? = null) = CaptureCard {
    Text(stringResource(R.string.home_active_task), style = MaterialTheme.typography.labelLarge)
    Text(task.title, style = MaterialTheme.typography.titleMedium)
    SecondaryText(durationText(task.minDurationMs, task.maxDurationMs))
    task.reservation?.let { ReservationBadge(it.expiresAt) }
    if (onPrepare != null) PrimaryButton(stringResource(R.string.task_prepare), onPrepare)
    if (onOpen != null) SecondaryButton(stringResource(R.string.task_detail_title), onOpen, Modifier.fillMaxWidth())
}
