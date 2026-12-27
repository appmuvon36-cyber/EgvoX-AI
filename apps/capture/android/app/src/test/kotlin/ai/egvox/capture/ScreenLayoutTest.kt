package ai.egvox.capture

import ai.egvox.capture.ui.CaptureRoot
import ai.egvox.capture.ui.theme.CaptureTheme
import android.app.Application
import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.ParameterizedRobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Draws every C2 screen in both languages, light and dark, and at 200% text. Images go to build/screens. */
@RunWith(ParameterizedRobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenLayoutTest(private val name: String, private val qualifiers: String, private val fontScale: Float) {
    @get:Rule val compose = createComposeRule()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
    private val container by lazy { testContainer(backend, FakePlatform(), scope) }

    @Before
    fun configure() {
        RuntimeEnvironment.setQualifiers(qualifiers)
        RuntimeEnvironment.setFontScale(fontScale)
    }

    @After fun stop() = scope.cancel()

    private fun text(id: Int) = ApplicationProvider.getApplicationContext<Application>().getString(id)

    private fun waitFor(id: Int) =
        compose.waitUntil(10_000) { compose.onAllNodes(hasText(text(id))).fetchSemanticsNodes().isNotEmpty() }

    private fun draw(screen: String, node: SemanticsNodeInteraction = compose.onRoot()) {
        val file = File("build/screens/$name-$screen.png").apply { parentFile!!.mkdirs() }
        file.outputStream().use {
            node.captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun signIn(drawing: Boolean = false) {
        container.start()
        compose.setContent { CaptureTheme { CaptureRoot(container) } }
        waitFor(R.string.signin_subtitle)
        if (drawing) draw("1-signin")
        compose.onNodeWithText(text(R.string.signin_email_label)).performScrollTo().performTextInput("user-a@example.com")
        compose.onNodeWithText(text(R.string.signin_password_label)).performScrollTo().performTextInput("password")
        val button = hasText(text(R.string.signin_action)) and
            SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button) and
            SemanticsMatcher.keyIsDefined(SemanticsActions.OnClick)
        compose.onNode(button).performScrollTo().assertIsDisplayed().performClick()
    }

    @Test
    fun `security code screen`() {
        backend.signInAs("user-a", factors = """[{"id":"f1","factor_type":"totp","status":"verified"}]""")
        signIn()
        waitFor(R.string.mfa_title)
        draw("5-mfa")
        compose.onNodeWithText(text(R.string.action_cancel)).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `revoked phone screen`() {
        backend.replies["POST /api/v1/capture/devices"] = 409 to """{"error":{"code":"device_revoked","message":"Revoked"}}"""
        signIn()
        waitFor(R.string.device_revoked_title)
        draw("6-revoked")
        compose.onNodeWithText(text(R.string.settings_help)).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `registered phones and their confirmation`() {
        signIn()
        waitFor(R.string.device_registered)
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        compose.onNodeWithText(text(R.string.settings_devices)).performScrollTo().performClick()
        waitFor(R.string.settings_device_this)
        draw("7-devices")
        compose.onNodeWithText(text(R.string.settings_device_revoke)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.settings_device_revoke_body)).assertIsDisplayed()
        draw("8-revoke-dialog", compose.onNode(isDialog()))
    }

    @Test
    fun `every action stays reachable`() {
        signIn(drawing = true)
        waitFor(R.string.device_registered)
        waitFor(R.string.verification_not_started)
        draw("2-home")
        compose.onNodeWithText(text(R.string.verification_action_web)).performScrollTo().assertIsDisplayed()

        val earnings = text(R.string.nav_earnings)
        // Tabs carry a text label or, when it does not fit, the same name for screen readers.
        val labelled = compose.onAllNodes(hasText(earnings)).fetchSemanticsNodes().isNotEmpty()
        (if (labelled) compose.onNodeWithText(earnings) else compose.onNodeWithContentDescription(earnings)).performClick()
        compose.onNodeWithText(text(R.string.feature_unavailable_title)).assertIsDisplayed()
        draw("3-unavailable")
        val home = text(R.string.nav_home)
        (if (labelled) compose.onNodeWithText(home) else compose.onNodeWithContentDescription(home)).performClick()
        compose.onNodeWithContentDescription(text(R.string.nav_account)).performClick()
        waitFor(R.string.profile_title)
        draw("4-account")
        compose.onNodeWithText(text(R.string.signout_action)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.signout_title)).assertIsDisplayed()
        draw("9-signout-dialog", compose.onNode(isDialog()))
    }

    companion object {
        @JvmStatic
        @ParameterizedRobolectricTestRunner.Parameters(name = "{0}")
        fun cases() = listOf(
            arrayOf<Any>("id-light", "in-w360dp-h780dp-notnight-xhdpi", 1f),
            arrayOf<Any>("en-dark", "en-w360dp-h780dp-night-xhdpi", 1f),
            arrayOf<Any>("id-large", "in-w360dp-h780dp-notnight-xhdpi", 2f),
        )
    }
}
