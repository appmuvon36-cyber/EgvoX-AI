package ai.egvox.capture

import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import androidx.annotation.StringRes
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.AnnotatedString
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class, qualifiers = "w411dp-h891dp")
class CaptureUiTest {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val container = testContainer(backend, FakePlatform(), scope)

    @After fun stop() = scope.cancel()

    private fun text(@StringRes id: Int) = ApplicationProvider.getApplicationContext<Application>().getString(id)

    private fun show(app: AppContainer? = container) {
        app?.start()
        compose.setContent { CaptureTheme { CaptureRoot(app) } }
    }

    private fun waitFor(@StringRes id: Int) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text(id))).fetchSemanticsNodes().isNotEmpty() }

    private val signInButton = hasText(text(R.string.signin_action)) and
        SemanticsMatcher.expectValue(SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button)

    private fun signIn() {
        waitFor(R.string.signin_subtitle)
        compose.onNodeWithText(text(R.string.signin_email_label)).performTextInput("user-a@example.com")
        compose.onNodeWithText(text(R.string.signin_password_label)).performTextInput("password")
        compose.onNode(signInButton).performClick()
    }

    @Test
    fun `a build without configuration explains itself and calls nothing`() {
        show(null)
        compose.onNodeWithText(text(R.string.config_missing_title)).assertIsDisplayed()
        assertFalse(backend.requests.any())
    }

    @Test
    fun `field mistakes are shown before anything is sent`() {
        show()
        waitFor(R.string.signin_subtitle)
        compose.onNode(signInButton).performClick()
        compose.onNodeWithText(text(R.string.signin_error_email_format), useUnmergedTree = true).assertExists()
        assertFalse(backend.requests.any())
    }

    @Test
    fun `wrong credentials are explained`() {
        backend.replies["POST /auth/v1/token"] = 400 to """{"error_code":"invalid_credentials"}"""
        show()
        signIn()
        waitFor(R.string.signin_error_credentials)
    }

    @Test
    fun `a wrong security code clears the field and returns focus to it`() {
        backend.signInAs("user-a", factors = """[{"id":"f1","factor_type":"totp","status":"verified"}]""")
        backend.replies["POST /auth/v1/factors/f1/challenge"] = 200 to """{"id":"c1"}"""
        backend.replies["POST /auth/v1/factors/f1/verify"] = 422 to """{"error_code":"mfa_verification_failed"}"""
        show()
        signIn()
        waitFor(R.string.mfa_title)
        compose.onNodeWithText(text(R.string.mfa_label)).performTextInput("123456")
        compose.onNodeWithText(text(R.string.mfa_action)).performClick()
        waitFor(R.string.mfa_error)
        val field = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText))
        field.assert(SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("")))
        field.assertIsFocused()
    }

    @Test
    fun `home shows the account, and sections without an API say so`() {
        show()
        signIn()
        waitFor(R.string.device_registered)
        waitFor(R.string.verification_not_started)
        compose.onNodeWithText("Name of user-a").assertIsDisplayed()
        for (tab in listOf(R.string.nav_tasks, R.string.nav_record, R.string.nav_production, R.string.nav_earnings)) {
            compose.onNodeWithText(text(tab)).performClick()
            compose.onNodeWithText(text(R.string.feature_unavailable_title)).assertIsDisplayed()
        }
    }

    @Test
    fun `signing out asks first and returns to sign in`() {
        show()
        signIn()
        waitFor(R.string.device_registered)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        compose.onNodeWithText(text(R.string.signout_action)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.signout_title)).assertIsDisplayed()
        compose.onAllNodes(hasText(text(R.string.signout_action)))[1].performClick()
        waitFor(R.string.signin_subtitle)
    }

    @Test
    fun `a revoked phone shows only sign in and help`() {
        backend.replies["POST /api/v1/capture/devices"] = 409 to """{"error":{"code":"device_revoked","message":"Revoked"}}"""
        show()
        signIn()
        waitFor(R.string.device_revoked_title)
        compose.onNodeWithText(text(R.string.settings_help)).assertIsDisplayed()
        compose.onNodeWithText("Name of user-a").assertDoesNotExist()
        compose.onNode(signInButton).performClick()
        waitFor(R.string.signin_subtitle)
    }
}
