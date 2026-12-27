package ai.egvox.capture.ui.signin

import ai.egvox.capture.R
import ai.egvox.capture.core.auth.AuthFailure
import ai.egvox.capture.core.auth.SignOutReason
import ai.egvox.capture.ui.WebLinks
import ai.egvox.capture.ui.components.BrandLockup
import ai.egvox.capture.ui.components.MessageScreen
import ai.egvox.capture.ui.components.Notice
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ProgressRow
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation

@Composable
fun SignInScreen(viewModel: SignInViewModel, reason: SignOutReason) {
    var revocationRead by rememberSaveable { mutableStateOf(false) }
    if (reason == SignOutReason.DEVICE_REVOKED && !revocationRead) {
        DeviceRevokedScreen(onSignIn = { revocationRead = true })
        return
    }
    val links = LocalUriHandler.current
    var passwordVisible by remember { mutableStateOf(false) }
    val emailError = viewModel.fieldError == SignInViewModel.FieldError.EMAIL_FORMAT
    val passwordError = viewModel.fieldError == SignInViewModel.FieldError.PASSWORD_EMPTY

    FormColumn(stringResource(R.string.signin_title), stringResource(R.string.signin_subtitle), { BrandLockup() }) {
        val failure = viewModel.failure
        when {
            failure != null -> FailureNotice(failure)
            reason == SignOutReason.SESSION_EXPIRED -> Notice(
                stringResource(R.string.session_expired_title),
                body = stringResource(R.string.session_expired_body),
                tone = CaptureTheme.colors.info,
            )
        }
        OutlinedTextField(
            value = viewModel.email,
            onValueChange = viewModel::changeEmail,
            label = { Text(stringResource(R.string.signin_email_label)) },
            isError = emailError,
            supportingText = if (emailError) ({ Text(stringResource(R.string.signin_error_email_format)) }) else null,
            singleLine = true,
            enabled = !viewModel.busy,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth().semantics { contentType = ContentType.Username + ContentType.EmailAddress },
        )
        OutlinedTextField(
            value = viewModel.password,
            onValueChange = viewModel::changePassword,
            label = { Text(stringResource(R.string.signin_password_label)) },
            isError = passwordError,
            supportingText = if (passwordError) ({ Text(stringResource(R.string.signin_error_password_empty)) }) else null,
            singleLine = true,
            enabled = !viewModel.busy,
            visualTransformation = if (passwordVisible) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { viewModel.signIn() }),
            modifier = Modifier.fillMaxWidth().semantics { contentType = ContentType.Password },
        )
        TextButton(onClick = { passwordVisible = !passwordVisible }) {
            Text(stringResource(if (passwordVisible) R.string.signin_password_hide else R.string.signin_password_show))
        }
        PrimaryButton(stringResource(R.string.signin_action), viewModel::signIn, enabled = !viewModel.busy)
        if (viewModel.busy) ProgressRow(stringResource(R.string.signin_progress))
        TextButton(onClick = { links.openUri(WebLinks.FORGOT_PASSWORD) }) { Text(stringResource(R.string.signin_forgot)) }
        TextButton(onClick = { links.openUri(WebLinks.REGISTER) }) { Text(stringResource(R.string.signin_register)) }
    }
}

@Composable
private fun DeviceRevokedScreen(onSignIn: () -> Unit) {
    val links = LocalUriHandler.current
    MessageScreen(
        stringResource(R.string.device_revoked_title),
        stringResource(R.string.device_revoked_body),
        Modifier.safeDrawingPadding(),
    ) {
        PrimaryButton(stringResource(R.string.signin_action), onSignIn)
        TextButton(onClick = { links.openUri(WebLinks.HELP) }) { Text(stringResource(R.string.settings_help)) }
    }
}

@Composable
fun MfaScreen(viewModel: SignInViewModel) {
    val codeField = remember { FocusRequester() }
    // Typing starts in the code field, also after a refused code, which the view model has cleared.
    LaunchedEffect(viewModel.busy) { if (!viewModel.busy) codeField.requestFocus() }
    FormColumn(stringResource(R.string.mfa_title), stringResource(R.string.mfa_body)) {
        viewModel.failure?.let { FailureNotice(it) }
        OutlinedTextField(
            value = viewModel.code,
            onValueChange = viewModel::changeCode,
            label = { Text(stringResource(R.string.mfa_label)) },
            singleLine = true,
            enabled = !viewModel.busy,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { viewModel.submitCode() }),
            modifier = Modifier.fillMaxWidth().focusRequester(codeField).semantics { contentType = ContentType.SmsOtpCode },
        )
        PrimaryButton(
            stringResource(R.string.mfa_action),
            viewModel::submitCode,
            enabled = viewModel.codeComplete && !viewModel.busy,
        )
        if (viewModel.busy) ProgressRow(stringResource(R.string.signin_progress))
        TextButton(onClick = viewModel::cancelMfa, enabled = !viewModel.busy) { Text(stringResource(R.string.action_cancel)) }
    }
}

@Composable
private fun FailureNotice(failure: AuthFailure) = when (failure) {
    AuthFailure.INVALID_CREDENTIALS -> Notice(stringResource(R.string.signin_error_credentials))
    AuthFailure.EMAIL_NOT_CONFIRMED -> Notice(stringResource(R.string.signin_error_email_unconfirmed))
    AuthFailure.INVALID_MFA_CODE -> Notice(stringResource(R.string.mfa_error))
    AuthFailure.RATE_LIMITED -> Notice(stringResource(R.string.error_rate_limited_wait))
    AuthFailure.NETWORK ->
        Notice(stringResource(R.string.error_network_title), body = stringResource(R.string.error_network_body))
    AuthFailure.SERVER -> Notice(stringResource(R.string.error_server_title))
}

@Composable
private fun FormColumn(
    title: String,
    subtitle: String,
    header: @Composable () -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        Modifier
            .fillMaxSize()
            .semantics { paneTitle = title }
            .safeDrawingPadding()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(EgvoxTokens.Space.Lg),
        verticalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Md),
    ) {
        Spacer(Modifier.height(EgvoxTokens.Space.Xl))
        header()
        Text(
            title,
            style = MaterialTheme.typography.headlineSmall,
            modifier = Modifier.semantics { heading() },
        )
        Text(subtitle, style = MaterialTheme.typography.bodyLarge, color = CaptureTheme.colors.textSecondary)
        content()
    }
}
