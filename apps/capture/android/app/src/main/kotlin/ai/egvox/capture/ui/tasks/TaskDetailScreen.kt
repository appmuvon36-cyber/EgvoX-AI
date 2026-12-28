package ai.egvox.capture.ui.tasks

import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.task.Reservation
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.countryName
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatMoney
import ai.egvox.capture.ui.shown
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.Instant

/** What the reservation in the latest server answer means for this screen. */
private enum class Holding { NONE, THIS_PHONE, OTHER_PHONE, EXPIRED, STOPPED }

private fun holding(reservation: Reservation?, deviceId: String?, now: Instant): Holding = when {
    reservation == null -> Holding.NONE
    reservation.state == "REVOKED_BY_OPS" -> Holding.STOPPED
    reservation.state == "EXPIRED" -> Holding.EXPIRED
    reservation.holdsSlot(now) -> if (reservation.deviceId == deviceId) Holding.THIS_PHONE else Holding.OTHER_PHONE
    // Time is up on this phone; the server has not said so yet.
    reservation.state == "HELD" || reservation.state == "ACTIVE" -> Holding.EXPIRED
    else -> Holding.NONE
}

@Composable
fun TaskDetailScreen(
    model: TaskModel,
    onBack: () -> Unit,
    onPrepare: () -> Unit,
    onChooseTask: () -> Unit,
    onVerification: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val state by model.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { model.refresh() }
    val now by rememberNow()
    val task = state.saved?.value
    val holding = holding(task?.reservation, state.deviceId, now)
    RefreshOnExpiry(task?.reservation?.id, holding == Holding.EXPIRED && task?.reservation?.state != "EXPIRED", model::refresh)

    val actions: (@Composable ColumnScope.() -> Unit)? = task?.let {
        { TaskActions(it, state, holding, now, model, onPrepare, onChooseTask) }
    }
    ScreenWithActions(modifier, actions) {
        BackHeader(stringResource(R.string.task_detail_title), onBack)
        val saved = state.saved
        val error = state.error
        when {
            error is ApiException.Offline && saved != null ->
                OfflineNotice(saved, model::refresh, stringResource(R.string.task_offline_check))
            error != null -> ErrorNotice(error, model::refresh)
        }
        if (task == null) {
            if (state.refreshing) repeat(3) { LoadingCard() }
        } else {
            TaskContent(task, state, holding, now, model, onVerification)
        }
    }
}

@Composable
private fun TaskContent(
    task: Task,
    state: TaskModel.State,
    holding: Holding,
    now: Instant,
    model: TaskModel,
    onVerification: () -> Unit,
) {
    Text(task.title, style = MaterialTheme.typography.headlineSmall)
    SecondaryText(
        listOfNotNull(
            task.category?.label(),
            durationText(task.minDurationMs, task.maxDurationMs),
            mountingText(task.mounting),
        ).joinToString(" · "),
    )
    SecondaryText(stringResource(R.string.task_location, task.allowedCountries.joinToString(", ", transform = ::countryName)))
    state.actionError?.let { ErrorNotice(it, {}, actionLabel = null) }
    when (holding) {
        Holding.THIS_PHONE -> task.reservation?.let { ReservationBadge(it.expiresAt) }
        Holding.OTHER_PHONE -> Notice(
            stringResource(R.string.task_reserved_other_device_title),
            body = stringResource(
                if (task.reservation?.state == "ACTIVE") {
                    R.string.task_reserved_other_device_active_body
                } else {
                    R.string.task_reserved_other_device_body
                },
            ),
            tone = CaptureTheme.colors.info,
        )
        Holding.EXPIRED -> Notice(stringResource(R.string.error_reservation_expired), tone = CaptureTheme.colors.warning)
        Holding.STOPPED -> Notice(
            stringResource(R.string.task_stopped_title),
            body = stringResource(R.string.task_stopped_body),
            tone = CaptureTheme.colors.warning,
        )
        Holding.NONE -> Unit
    }
    if (holding == Holding.NONE || holding == Holding.EXPIRED) Obstacles(task, now, onVerification)

    CaptureCard {
        Text(stringResource(R.string.task_reward_label), style = MaterialTheme.typography.labelLarge)
        Text(formatMoney(task.reward.grossMinor, task.reward.currency), style = MaterialTheme.typography.titleLarge)
        SecondaryText(rewardBasis(task.reward))
        SecondaryText(stringResource(R.string.task_reward_source))
    }
    CaptureCard {
        Section(R.string.task_section_goal, initiallyOpen = true) { Text(task.purpose.shown()) }
        if (task.steps.isNotEmpty()) {
            Section(R.string.task_section_steps) {
                task.steps.forEachIndexed { index, step -> Text("${index + 1}. ${step.shown()}") }
            }
        }
        if (task.requiredObjects.isNotEmpty()) {
            Section(R.string.task_section_objects) { task.requiredObjects.forEach { Text(it.label.shown()) } }
        }
        Section(R.string.task_section_mounting) { Text(mountingText(task.mounting)) }
        Section(R.string.task_section_format) {
            Text(durationText(task.minDurationMs, task.maxDurationMs))
            // The format is part of the signed profile, so it is known only once that has been verified.
            (state.instructions as? TaskModel.Instructions.Ready)?.bundle?.profile?.video?.let {
                Text("${it.minWidth} × ${it.minHeight}, ${it.fps} fps")
            }
        }
        Section(R.string.task_section_prohibited) { ProhibitedScenes(task, state.legal) { model.loadLegal(task) } }
        Section(R.string.task_section_audio) {
            Text(stringResource(if (task.audio == "off") R.string.task_audio_off else R.string.task_audio_on))
        }
        if (task.acceptanceCriteria.isNotEmpty()) {
            Section(R.string.task_section_acceptance) { task.acceptanceCriteria.forEach { Text(it.shown()) } }
        }
        task.sop?.let { sop ->
            Section(R.string.consent_task_rules) {
                Text(sop.title, style = MaterialTheme.typography.titleSmall)
                SecondaryText(stringResource(R.string.consent_sop_version, sop.version.toString()))
                Text(sop.body)
            }
        }
    }
}

/** The published text, loaded when the section opens, so it can be read before a slot is taken. */
@Composable
private fun ProhibitedScenes(task: Task, legal: TaskModel.Legal, onLoad: () -> Unit) {
    LaunchedEffect(task.consent) { onLoad() }
    when (legal) {
        is TaskModel.Legal.Ready -> {
            Text(legal.scenes.title, style = MaterialTheme.typography.titleSmall)
            task.consent.prohibitedScenesDocument?.let {
                SecondaryText(stringResource(R.string.consent_document_version, it.version))
            }
            Text(legal.scenes.body)
        }
        TaskModel.Legal.Missing -> CountryRulesMissing(task)
        is TaskModel.Legal.Failed -> ErrorNotice(legal.error, onLoad)
        TaskModel.Legal.Loading -> ProgressRow(stringResource(R.string.status_loading))
    }
}

/** Every reason why the task cannot be taken now, so nobody reserves a slot they cannot use. */
@Composable
private fun Obstacles(task: Task, now: Instant, onVerification: () -> Unit) {
    val opensLater = now < task.windowStart
    if (opensLater) {
        Notice(
            stringResource(R.string.task_opens, formatInstant(task.windowStart)),
            body = stringResource(R.string.task_not_open_body),
            tone = CaptureTheme.colors.info,
        )
    }
    val reasons = task.ineligibleReasons.filterNot { opensLater && it == "window_not_open" }
    if (reasons.isNotEmpty()) {
        val identity = "identity_not_verified" in reasons
        Notice(
            stringResource(R.string.ineligible_title),
            body = ineligibleText(reasons),
            tone = CaptureTheme.colors.warning,
            actionLabel = if (identity) stringResource(R.string.home_check_verification) else null,
            onAction = onVerification,
        )
    }
    if (!task.countryRulesPublished) CountryRulesMissing(task)
}

val Task.countryRulesPublished: Boolean
    get() = consent.consentDocument != null && consent.prohibitedScenesDocument != null && consent.minimumAge != null

@Composable
fun CountryRulesMissing(task: Task) {
    val onlyAge = consentDocumentsPublished(task)
    val country = (task.consent.consentDocument ?: task.consent.prohibitedScenesDocument)?.countryCode
        ?: task.allowedCountries.singleOrNull()
    Notice(
        stringResource(R.string.consent_legal_missing_title),
        body = when {
            onlyAge && task.consent.minimumAge == null -> stringResource(R.string.consent_age_missing_body)
            country != null -> stringResource(R.string.consent_legal_missing_body, countryName(country))
            else -> null
        },
        tone = CaptureTheme.colors.warning,
    )
}

private fun consentDocumentsPublished(task: Task) =
    task.consent.consentDocument != null && task.consent.prohibitedScenesDocument != null

/** One line for each reason the server gave. */
@Composable
fun ineligibleText(reasons: List<String>): String =
    reasons.map { reasonText(it) }.distinct().map { stringResource(it) }.joinToString("\n")

private fun reasonText(reason: String): Int = when (reason) {
    "identity_not_verified" -> R.string.ineligible_identity_not_verified
    "country_not_set" -> R.string.ineligible_country_not_set
    "country_not_allowed" -> R.string.ineligible_country_not_allowed
    "work_order_not_active" -> R.string.ineligible_work_order_not_active
    "specification_changed" -> R.string.ineligible_specification_changed
    "specification_incompatible" -> R.string.ineligible_specification_incompatible
    "window_not_open" -> R.string.ineligible_window_not_open
    else -> R.string.error_task_not_eligible
}

@Composable
private fun TaskActions(
    task: Task,
    state: TaskModel.State,
    holding: Holding,
    now: Instant,
    model: TaskModel,
    onPrepare: () -> Unit,
    onChooseTask: () -> Unit,
) {
    val idle = state.confirmed && state.action == null
    when (state.action) {
        TaskModel.Action.RESERVE -> ProgressRow(stringResource(R.string.task_take_progress))
        TaskModel.Action.RELEASE, TaskModel.Action.CONSENT -> ProgressRow(stringResource(R.string.status_loading))
        null -> Unit
    }
    when (holding) {
        Holding.THIS_PHONE -> {
            PrimaryButton(stringResource(R.string.task_prepare), onPrepare, enabled = state.action == null)
            if (task.reservation?.state == "HELD") ReleaseButton(idle, model::release)
        }
        Holding.OTHER_PHONE -> if (task.reservation?.state == "HELD") ReleaseButton(idle, model::release)
        Holding.STOPPED -> PrimaryButton(stringResource(R.string.record_no_task_action), onChooseTask)
        Holding.NONE, Holding.EXPIRED -> {
            SecondaryText(
                stringResource(R.string.task_slots_left, task.slotsRemaining.toString()) + " · " +
                    stringResource(R.string.task_deadline, formatInstant(task.windowEnd)),
            )
            PrimaryButton(
                stringResource(R.string.task_take),
                model::reserve,
                enabled = idle && task.slotsRemaining > 0 && task.ineligibleReasons.isEmpty() &&
                    task.countryRulesPublished && now >= task.windowStart && now < task.windowEnd,
            )
        }
    }
}

@Composable
fun ReleaseButton(enabled: Boolean, onRelease: () -> Unit) {
    var asking by rememberSaveable { mutableStateOf(false) }
    SecondaryButton(
        stringResource(R.string.task_release), { asking = true }, Modifier.fillMaxWidth(),
        destructive = true, enabled = enabled,
    )
    if (asking) {
        ConfirmDialog(
            title = stringResource(R.string.task_release_title),
            body = stringResource(R.string.task_release_body),
            action = stringResource(R.string.task_release),
            onConfirm = {
                asking = false
                onRelease()
            },
            onDismiss = { asking = false },
        )
    }
}

@Composable
fun Section(@StringRes title: Int, initiallyOpen: Boolean = false, content: @Composable () -> Unit) =
    Section(stringResource(title), initiallyOpen, content)

@Composable
fun Section(title: String, initiallyOpen: Boolean = false, content: @Composable () -> Unit) {
    var open by rememberSaveable { mutableStateOf(initiallyOpen) }
    Column {
        Row(
            Modifier.fillMaxWidth()
                .clickable(role = Role.Button) { open = !open }
                .semantics {
                    heading()
                    if (open) collapse { open = false; true } else expand { open = true; true }
                }
                .heightIn(min = EgvoxTokens.Size.TouchTarget),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
            Icon(
                if (open) CaptureIcons.Up else CaptureIcons.Down,
                contentDescription = null,
                tint = CaptureTheme.colors.textSecondary,
            )
        }
        if (open) {
            Column(
                Modifier.padding(bottom = EgvoxTokens.Space.Md),
                verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
            ) { content() }
        }
        HorizontalDivider(color = CaptureTheme.colors.borderSubtle)
    }
}
