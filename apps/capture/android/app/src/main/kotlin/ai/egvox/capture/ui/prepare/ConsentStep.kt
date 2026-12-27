package ai.egvox.capture.ui.prepare

import ai.egvox.capture.R
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.task.LegalDocument
import ai.egvox.capture.core.task.LegalReference
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.ui.components.BackHeader
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.ErrorNotice
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.components.SecondaryButton
import ai.egvox.capture.ui.countryName
import ai.egvox.capture.ui.tasks.CountryRulesMissing
import ai.egvox.capture.ui.tasks.ReleaseButton
import ai.egvox.capture.ui.tasks.SecondaryText
import ai.egvox.capture.ui.tasks.Section
import ai.egvox.capture.ui.tasks.TaskModel
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role

/** Both boxes always start empty, and empty again whenever the rules or documents change. */
@Composable
fun ConsentStep(task: Task, state: TaskModel.State, model: TaskModel, onBack: () -> Unit, onChooseTask: () -> Unit, modifier: Modifier) {
    LaunchedEffect(task.consent, task.bindingVersion) { model.loadLegal(task) }
    val legal = state.legal
    val age = task.consent.minimumAge
    val agreeable = (legal as? TaskModel.Legal.Ready)?.takeIf { age != null }
    var agreed by remember(task.consent, task.bindingVersion) { mutableStateOf(false) }
    var oldEnough by remember(task.consent, task.bindingVersion) { mutableStateOf(false) }

    ScreenWithActions(
        modifier,
        actions = {
            if (agreeable != null && age != null) {
                if (state.action == TaskModel.Action.CONSENT) ProgressRow(stringResource(R.string.consent_progress))
                CheckRow(stringResource(R.string.consent_checkbox), agreed) { agreed = it }
                CheckRow(stringResource(R.string.consent_age_checkbox, age.toString()), oldEnough) { oldEnough = it }
                PrimaryButton(
                    stringResource(R.string.consent_action),
                    { model.consent(task, agreeable) },
                    enabled = agreed && oldEnough && state.confirmed && state.action == null,
                )
            } else if (age == null || legal == TaskModel.Legal.Missing) {
                SecondaryButton(stringResource(R.string.record_no_task_action), onChooseTask, Modifier.fillMaxWidth())
                if (task.reservation?.state == "HELD") {
                    ReleaseButton(state.confirmed && state.action == null, model::release)
                }
            }
        },
    ) {
        BackHeader(stringResource(R.string.consent_title), onBack)
        val problem = state.error ?: state.actionError
        when {
            problem is ApiException.Offline ->
                Notice(
                    stringResource(R.string.error_network_title),
                    body = stringResource(R.string.task_offline_check),
                    actionLabel = stringResource(R.string.action_retry),
                    onAction = model::refresh,
                )
            problem != null -> ErrorNotice(problem, model::refresh)
        }
        if (state.rulesChanged) {
            Notice(
                stringResource(R.string.consent_changed_title),
                body = stringResource(R.string.consent_changed_body),
                tone = CaptureTheme.colors.warning,
            )
        }
        CaptureCard {
            Text(stringResource(R.string.consent_people), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(R.string.consent_people_body))
            Text(stringResource(R.string.consent_screens), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(R.string.consent_screens_body))
        }
        task.sop?.let { sop ->
            CaptureCard {
                Text(stringResource(R.string.consent_task_rules), style = MaterialTheme.typography.titleMedium)
                SecondaryText(stringResource(R.string.consent_sop_version, sop.version.toString()))
                Text(sop.title, style = MaterialTheme.typography.titleSmall)
                Text(sop.body)
            }
        }
        when {
            age == null || legal == TaskModel.Legal.Missing -> CountryRulesMissing(task)
            legal is TaskModel.Legal.Ready -> Documents(task, legal)
            legal is TaskModel.Legal.Failed -> ErrorNotice(legal.error, { model.loadLegal(task) })
            else -> LoadingCard()
        }
    }
}

@Composable
private fun Documents(task: Task, legal: TaskModel.Legal.Ready) = CaptureCard {
    val country = task.consent.consentDocument?.countryCode ?: return@CaptureCard
    Text(stringResource(R.string.consent_documents, countryName(country)), style = MaterialTheme.typography.titleMedium)
    Document(task.consent.prohibitedScenesDocument, legal.scenes)
    Document(task.consent.consentDocument, legal.consent)
}

@Composable
private fun Document(reference: LegalReference?, document: LegalDocument) = Section(document.title, initiallyOpen = true) {
    if (reference != null) SecondaryText(stringResource(R.string.consent_document_version, reference.version))
    Text(document.body)
}

@Composable
private fun CheckRow(text: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth()
            .toggleable(checked, role = Role.Checkbox, onValueChange = onChange)
            .heightIn(min = EgvoxTokens.Size.TouchTarget),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        Checkbox(checked, onCheckedChange = null)
        Text(text, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
    }
}
