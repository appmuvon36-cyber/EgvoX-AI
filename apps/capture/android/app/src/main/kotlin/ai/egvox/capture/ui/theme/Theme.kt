package ai.egvox.capture.ui.theme

import ai.egvox.capture.R
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.LinearGradientShader
import android.graphics.Shader
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit

/** One status colour set: text and icon, surface, border. */
@Immutable
data class Tone(val text: Color, val surface: Color, val border: Color)

/** EgvoX roles that Material's colour scheme has no slot for. */
@Immutable
data class CaptureColors(
    val textSecondary: Color,
    val borderSubtle: Color,
    val accent: Color,
    val onAccent: Color,
    val actionDisabled: Color,
    val onActionDisabled: Color,
    val success: Tone,
    val warning: Tone,
    val danger: Tone,
    val info: Tone,
)

private val LightColors = with(EgvoxTokens.Light) {
    CaptureColors(
        TextSecondary, BorderSubtle, Accent, OnAccent, ActionDisabled, OnActionDisabled,
        success = Tone(SuccessText, SuccessSurface, SuccessBorder),
        warning = Tone(WarningText, WarningSurface, WarningBorder),
        danger = Tone(DangerText, DangerSurface, DangerBorder),
        info = Tone(InfoText, InfoSurface, InfoBorder),
    )
}

private val DarkColors = with(EgvoxTokens.Dark) {
    CaptureColors(
        TextSecondary, BorderSubtle, Accent, OnAccent, ActionDisabled, OnActionDisabled,
        success = Tone(SuccessText, SuccessSurface, SuccessBorder),
        warning = Tone(WarningText, WarningSurface, WarningBorder),
        danger = Tone(DangerText, DangerSurface, DangerBorder),
        info = Tone(InfoText, InfoSurface, InfoBorder),
    )
}

private val LightScheme = with(EgvoxTokens.Light) {
    lightColorScheme(
        primary = ActionPrimary, onPrimary = OnActionPrimary,
        background = SurfaceBase, onBackground = TextPrimary,
        surface = SurfaceCard, onSurface = TextPrimary,
        surfaceVariant = SurfaceMuted, onSurfaceVariant = TextSecondary,
        surfaceContainerHigh = SurfaceCard,
        outline = BorderControl, outlineVariant = BorderSubtle,
        error = DangerText, onError = SurfaceCard,
    )
}

private val DarkScheme = with(EgvoxTokens.Dark) {
    darkColorScheme(
        primary = ActionPrimary, onPrimary = OnActionPrimary,
        background = SurfaceBase, onBackground = TextPrimary,
        surface = SurfaceCard, onSurface = TextPrimary,
        surfaceVariant = SurfaceMuted, onSurfaceVariant = TextSecondary,
        surfaceContainerHigh = SurfaceCard,
        outline = BorderControl, outlineVariant = BorderSubtle,
        error = DangerText, onError = SurfaceBase,
    )
}

/** The same typeface as the web app, bundled as one variable font. Licence: assets/licenses/Inter-OFL.txt. */
@OptIn(ExperimentalTextApi::class)
private val Inter = FontFamily(
    listOf(400, 500, 600, 700).map { weight ->
        Font(
            R.font.inter,
            FontWeight(weight),
            variationSettings = FontVariation.Settings(FontVariation.weight(weight)),
        )
    },
)

/** Every Material slot is mapped, so no component falls back to the system typeface. */
private val CaptureTypography = with(EgvoxTokens.Type) {
    Typography(
        displayLarge = style(DisplaySize, DisplayLineHeight, DisplayWeight),
        displayMedium = style(DisplaySize, DisplayLineHeight, DisplayWeight),
        displaySmall = style(DisplaySize, DisplayLineHeight, DisplayWeight),
        headlineLarge = style(HeadlineSize, HeadlineLineHeight, HeadlineWeight),
        headlineMedium = style(HeadlineSize, HeadlineLineHeight, HeadlineWeight),
        headlineSmall = style(HeadlineSize, HeadlineLineHeight, HeadlineWeight),
        titleLarge = style(TitleSize, TitleLineHeight, TitleWeight),
        titleMedium = style(BodyStrongSize, BodyStrongLineHeight, BodyStrongWeight),
        titleSmall = style(LabelSize, LabelLineHeight, LabelWeight),
        bodyLarge = style(BodySize, BodyLineHeight, BodyWeight),
        bodyMedium = style(BodySmallSize, BodySmallLineHeight, BodySmallWeight),
        bodySmall = style(CaptionSize, CaptionLineHeight, CaptionWeight),
        labelLarge = style(LabelSize, LabelLineHeight, LabelWeight),
        labelMedium = style(CaptionSize, CaptionLineHeight, CaptionWeight),
        labelSmall = style(CaptionSize, CaptionLineHeight, CaptionWeight),
    )
}

private fun style(size: TextUnit, lineHeight: TextUnit, weight: Int) =
    TextStyle(
        fontFamily = Inter, fontSize = size, lineHeight = lineHeight, fontWeight = FontWeight(weight),
        // Indonesian words are long; at large text sizes they must break with a hyphen instead of being cut.
        hyphens = Hyphens.Auto, lineBreak = LineBreak.Paragraph,
    )

private val CaptureShapes = Shapes(
    small = RoundedCornerShape(EgvoxTokens.Radius.Control),
    medium = RoundedCornerShape(EgvoxTokens.Radius.Card),
    large = RoundedCornerShape(EgvoxTokens.Radius.Sheet),
)

private val LocalCaptureColors = staticCompositionLocalOf { LightColors }

object CaptureTheme {
    val colors: CaptureColors
        @Composable get() = LocalCaptureColors.current
}

@Composable
fun CaptureTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalCaptureColors provides if (dark) DarkColors else LightColors) {
        MaterialTheme(
            colorScheme = if (dark) DarkScheme else LightScheme,
            typography = CaptureTypography,
            shapes = CaptureShapes,
            content = content,
        )
    }
}

/** The single EgvoX gradient, top-left to bottom-right. Allowed places: CAPTURE_UI_UX_SPEC.md §2.3. */
object BrandGradientBrush : ShaderBrush() {
    override fun createShader(size: Size): Shader = LinearGradientShader(
        from = Offset.Zero,
        to = Offset(size.width, size.height),
        colors = EgvoxTokens.BrandGradient.Stops.map { it.second },
        colorStops = EgvoxTokens.BrandGradient.Stops.map { it.first },
    )
}
