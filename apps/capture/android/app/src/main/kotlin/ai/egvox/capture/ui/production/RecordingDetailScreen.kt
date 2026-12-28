package ai.egvox.capture.ui.production

import ai.egvox.capture.AppLanguage
import ai.egvox.capture.R
import ai.egvox.capture.core.qa.QaApi
import ai.egvox.capture.core.qa.QaStep
import ai.egvox.capture.core.qa.ReasonCode
import ai.egvox.capture.core.qa.RecordingDetail
import ai.egvox.capture.core.qa.RecordingDetail.Decision
import ai.egvox.capture.core.qa.StepState
import ai.egvox.capture.core.qa.timeline
import ai.egvox.capture.data.Batch
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.CheckRow
import ai.egvox.capture.ui.components.ChoiceRow
import ai.egvox.capture.ui.components.ConfirmDialog
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.formatDate
import ai.egvox.capture.ui.formatInstant
import ai.egvox.capture.ui.formatLength
import ai.egvox.capture.ui.formatTime
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import java.time.Instant

/** Where one recording is in human QA, why it was decided that way, and what can be done now (FR-C-64, 65, 68). */
@Composable
fun RecordingDetailScreen(model: RecordingModel, onBack: () -> Unit, onPrepare: (taskId: String) -> Unit, modifier: Modifier = Modifier) {
    val state by model.state.collectAsStateWithLifecycle()
    LifecycleResumeEffect(model) {
        model.refresh()
        onPauseOrDispose { model.leave() }
    }
    var disputing by rememberSaveable { mutableStateOf(false) }
    // Kept here, so that a refused or cancelled dispute does not lose what was written.
    var claim by rememberSaveable { mutableStateOf("") }
    var completed by remember { mutableIntStateOf(state.completed) }
    LaunchedEffect(state.completed) {
        if (state.completed != completed) disputing = false
        completed = state.completed
    }
    val detail = state.detail
    LaunchedEffect(state.readyToRecord) {
        if (state.readyToRecord && detail != null) {
            model.preparationOpened()
            onPrepare(detail.taskId)
        }
    }
    val batch = state.batch
    when {
        detail == null -> ScreenWithActions(modifier, actions = null) {
            BackHeader(stringResource(R.string.production_detail_title), onBack)
            state.error?.let { ErrorNotice(it, model::refresh) } ?: LoadingCard()
        }
        batch != null -> SubmitForm(batch, state, model, modifier)
        disputing -> DisputeForm(claim, { claim = it }, state, { disputing = false }, model, modifier)
        else -> Detail(detail, state, model, onBack, { disputing = true }, modifier)
    }
}

@Composable
private fun Detail(
    detail: RecordingDetail,
    state: RecordingModel.State,
    model: RecordingModel,
    onBack: () -> Unit,
    onDispute: () -> Unit,
    modifier: Modifier,
) {
    val again = detail.qa.recordAgainUntil
    val actions: (@Composable () -> Unit)? = when {
        detail.qa.canSubmit -> ({
            PrimaryButton(stringResource(R.string.production_submit_action), model::chooseBatch, enabled = state.confirmed)
        })
        again != null -> ({ PrimaryButton(stringResource(R.string.review_retake), model::recordAgain, enabled = state.confirmed) })
        else -> null
    }
    ScreenWithActions(modifier, actions = actions?.let { { it() } }) {
        BackHeader(stringResource(R.string.production_detail_title), onBack)
        state.error?.let { ErrorNotice(it, model::refresh) }
        state.message?.let { Notice(stringResource(it.text()), tone = CaptureTheme.colors.info, icon = CaptureIcons.Info) }
        state.actionError?.let { ErrorNotice(it, {}, actionLabel = null) }
        CaptureCard {
            RecordingTitle(detail.taskTitle, detail.createdAt)
            ServerStatusBadge(detail.state, detail.qa.canSubmit)
            if (detail.qa.canSubmit) SecondaryText(stringResource(R.string.production_submit_body))
        }
        Timeline(detail)
        if (detail.qa.review?.status == "submitted" && detail.qa.decision == null) Withdraw(state, model)
        Reasons(detail, state.reasons)
        NextRecording(detail)
        Dispute(detail.qa, state, onDispute)
    }
}

@StringRes
private fun RecordingModel.Message.text() = when (this) {
    RecordingModel.Message.STATUS_CHANGED -> R.string.production_status_changed
    RecordingModel.Message.SUBMIT_BLOCKED -> R.string.production_submit_blocked
    RecordingModel.Message.OTHER_SLOT_FIRST -> R.string.production_other_slot_first
}

@Composable
private fun Timeline(detail: RecordingDetail) = CaptureCard {
    val steps = detail.timeline()
    for ((step, state) in steps) Step(step, state, if (step == QaStep.QA) detail.qa else null)
    if (steps[QaStep.PROCESSING] == StepState.Active) SecondaryText(stringResource(R.string.production_checking_note))
}

@Composable
private fun Step(step: QaStep, state: StepState, qa: RecordingDetail.Qa?) {
    val colors = CaptureTheme.colors
    val (icon, tint) = when (state) {
        is StepState.Done -> CaptureIcons.Check to colors.success.text
        StepState.Active, StepState.Ready -> CaptureIcons.Pending to colors.info.text
        StepState.Failed -> CaptureIcons.Alert to colors.warning.text
        StepState.Waiting -> CaptureIcons.Pending to colors.textSecondary
    }
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(EgvoxTokens.Size.Icon))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Xs)) {
            Text(stringResource(step.label()), style = MaterialTheme.typography.bodyLarge)
            val review = qa?.review?.takeIf { state == StepState.Active }
            if (review == null) {
                SecondaryText(state.text())
            } else {
                SecondaryText(
                    if (review.status == "in_review") {
                        stringResource(R.string.production_result_review)
                    } else {
                        dated(R.string.production_submitted_at, review.submittedAt)
                    },
                )
                SecondaryText(dated(R.string.production_review_due, review.dueAt))
            }
        }
    }
}

@StringRes
private fun QaStep.label() = when (this) {
    QaStep.VALIDATION -> R.string.production_step_validation
    QaStep.PROCESSING -> R.string.production_step_processing
    QaStep.QA -> R.string.production_step_qa
    QaStep.RESULT -> R.string.production_step_result
}

@Composable
private fun StepState.text(): String = when (this) {
    is StepState.Done -> at?.let { stringResource(R.string.production_step_done, formatInstant(it)) }
        ?: stringResource(R.string.production_step_finished)
    StepState.Active -> stringResource(R.string.production_step_active)
    StepState.Ready -> stringResource(R.string.production_submit_title)
    StepState.Waiting -> stringResource(R.string.production_step_waiting)
    StepState.Failed -> stringResource(R.string.production_result_failed)
}

@Composable
private fun dated(@StringRes text: Int, at: Instant) = stringResource(text, formatDate(at), formatTime(at))

@Composable
private fun Withdraw(state: RecordingModel.State, model: RecordingModel) {
    var asking by rememberSaveable { mutableStateOf(false) }
    SecondaryButton(
        stringResource(R.string.production_withdraw_action), { asking = true }, Modifier.fillMaxWidth(), enabled = state.confirmed,
    )
    if (asking) {
        ConfirmDialog(
            stringResource(R.string.production_withdraw_title),
            stringResource(R.string.production_withdraw_action),
            onConfirm = {
                asking = false
                model.withdraw()
            },
            onDismiss = { asking = false },
            body = stringResource(R.string.production_withdraw_body),
            dismiss = stringResource(R.string.production_withdraw_keep),
        )
    }
}

/** Codes get the server's words. A reviewer's own words are shown as they are, without links. */
@Composable
private fun Reasons(detail: RecordingDetail, labels: Map<String, ReasonCode>?) {
    val decision = detail.qa.decision
    if (decision?.decision == Decision.ACCEPTED) return
    val codes = decision?.reasonCodes ?: detail.reasonCodes
    val policy = decision == null && detail.state == "POLICY_BLOCKED"
    if (codes.isEmpty() && decision?.notes == null && decision?.evidence.isNullOrEmpty() && !policy) return
    val links = LocalUriHandler.current
    var help = policy
    CaptureCard {
        if (labels != null && codes.isNotEmpty()) {
            Heading(if (decision?.decision == Decision.REWORK) R.string.production_reason_title else R.string.production_reason_heading)
            for (code in codes) {
                val label = labels[code]
                val text = when {
                    code == DISPUTE_DECISION -> stringResource(R.string.production_reason_dispute)
                    label != null -> if (AppLanguage.current() == AppLanguage.INDONESIAN) label.labelId else label.labelEn
                    else -> stringResource(R.string.production_reason_unknown).also { help = true }
                }
                Text(text, style = MaterialTheme.typography.bodyLarge)
            }
        }
        val evidence = decision?.evidence.orEmpty()
        if (decision?.notes != null || evidence.isNotEmpty()) Heading(R.string.production_notes_title)
        decision?.notes?.let { Text(it, style = MaterialTheme.typography.bodyLarge) }
        for (item in evidence) {
            Column {
                Text(
                    item.atMs?.let { stringResource(R.string.production_evidence_at, formatLength(it)) }
                        ?: stringResource(R.string.production_evidence_whole),
                    style = MaterialTheme.typography.labelLarge,
                )
                Text(item.note, style = MaterialTheme.typography.bodyLarge)
            }
        }
        if (help) SecondaryButton(stringResource(R.string.settings_help), { links.openUri(WebLinks.HELP) }, Modifier.fillMaxWidth())
    }
}

@Composable
private fun Heading(@StringRes text: Int) =
    Text(stringResource(text), style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })

/** Whether the slot takes another recording is the server's answer; nothing is worked out here. */
@Composable
private fun NextRecording(detail: RecordingDetail) {
    val qa = detail.qa
    val again = qa.recordAgainUntil
    val rework = detail.state == "REVISION_REQUIRED"
    val rejected = qa.decision?.decision == Decision.REJECTED && again == null
    if (again == null && !rework && !rejected) return
    CaptureCard {
        if (rework && again != null) qa.revisionsLeft?.let { Text(stringResource(R.string.production_revisions_left, it.toString())) }
        when {
            again != null -> Text(dated(R.string.production_record_again_until, again))
            rejected -> Text(stringResource(R.string.production_rejected_final))
            else -> Text(stringResource(R.string.production_no_replacement))
        }
    }
}

@Composable
private fun Dispute(qa: RecordingDetail.Qa, state: RecordingModel.State, onDispute: () -> Unit) {
    val dispute = qa.dispute
    val text = when {
        dispute == null -> null
        dispute.open -> if (dispute.includesRecording) R.string.production_dispute_open else R.string.production_dispute_other
        dispute.includesRecording -> R.string.production_dispute_closed
        else -> null
    }
    if (text != null) {
        CaptureCard {
            Text(stringResource(text), style = MaterialTheme.typography.bodyLarge)
            if (dispute?.needsReply == true) SecondaryText(stringResource(R.string.production_dispute_reply))
        }
    }
    if (qa.disputeCategory != null) {
        SecondaryButton(stringResource(R.string.production_dispute), onDispute, Modifier.fillMaxWidth(), enabled = state.confirmed)
    }
}

@Composable
private fun SubmitForm(batch: Batch, state: RecordingModel.State, model: RecordingModel, modifier: Modifier) {
    var left by rememberSaveable { mutableStateOf(emptyList<String>()) }
    // Only a single milestone chooses itself.
    var milestone by rememberSaveable { mutableStateOf(batch.milestones.singleOrNull()?.id) }
    val chosen = batch.recordings.map { it.mediaFileId }.filter { it !in left }
    val target = milestone
    BackHandler(onBack = model::closeBatch)
    ScreenWithActions(
        modifier,
        actions = {
            SecondaryText(stringResource(R.string.production_submit_note))
            PrimaryButton(
                stringResource(R.string.production_submit_action),
                { if (target != null) model.submit(target, chosen) },
                enabled = target != null && chosen.isNotEmpty() && state.action == null,
            )
        },
    ) {
        BackHeader(stringResource(R.string.production_submit_action), model::closeBatch)
        state.actionError?.let { ErrorNotice(it, {}, actionLabel = null) }
        CaptureCard {
            Heading(R.string.production_submit_select)
            for (item in batch.recordings) {
                val name = listOfNotNull(item.taskTitle, formatInstant(item.recordedAt), item.durationMs?.let(::formatLength)).joinToString(" · ")
                CheckRow(name, item.mediaFileId !in left) { left = if (it) left - item.mediaFileId else left + item.mediaFileId }
            }
        }
        if (batch.milestones.size > 1) {
            CaptureCard(Modifier.selectableGroup()) {
                Heading(R.string.production_submit_milestone)
                for (item in batch.milestones) ChoiceRow("${item.sequence}. ${item.title}", item.id == milestone) { milestone = item.id }
            }
        }
    }
}

@Composable
private fun DisputeForm(
    claim: String,
    onClaim: (String) -> Unit,
    state: RecordingModel.State,
    onClose: () -> Unit,
    model: RecordingModel,
    modifier: Modifier,
) {
    // The server counts characters, not the pairs that some of them take in memory.
    val text = claim.trim()
    val length = text.codePointCount(0, text.length)
    BackHandler(onBack = onClose)
    ScreenWithActions(
        modifier.imePadding(),
        actions = {
            PrimaryButton(
                stringResource(R.string.production_dispute_send), { model.dispute(text) },
                enabled = length in QaApi.CLAIM_LENGTH && state.confirmed,
            )
        },
    ) {
        BackHeader(stringResource(R.string.production_dispute), onClose)
        state.error?.let { ErrorNotice(it, model::refresh) }
        state.actionError?.let { ErrorNotice(it, {}, actionLabel = null) }
        OutlinedTextField(
            value = claim,
            onValueChange = { if (it.codePointCount(0, it.length) <= QaApi.CLAIM_LENGTH.last) onClaim(it) },
            label = { Text(stringResource(R.string.production_dispute_claim)) },
            supportingText = { Text(stringResource(R.string.production_dispute_note, QaApi.CLAIM_LENGTH.first.toString())) },
            minLines = 5,
            enabled = state.action == null,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

private const val DISPUTE_DECISION = "dispute_decision"
