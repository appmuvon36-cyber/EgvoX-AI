package ai.egvox.capture.ui.components

import ai.egvox.capture.R
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp

/** The EgvoX logo with the word "Capture". Its colours need a white ground, so it brings its own panel in every theme. */
@Composable
fun BrandLockup(modifier: Modifier = Modifier) {
    val name = stringResource(R.string.app_name)
    Row(
        modifier
            .background(EgvoxTokens.Light.SurfaceCard, MaterialTheme.shapes.medium)
            .padding(horizontal = EgvoxTokens.Space.Md, vertical = EgvoxTokens.Space.Sm)
            .clearAndSetSemantics { contentDescription = name },
        horizontalArrangement = Arrangement.spacedBy(EgvoxTokens.Space.Sm),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Image(painterResource(R.drawable.capture_brand_mark), contentDescription = null, modifier = Modifier.size(MARK_SIZE))
        Text(WORDMARK, style = MaterialTheme.typography.headlineSmall, color = EgvoxTokens.Light.ActionPrimary)
    }
}

private val MARK_SIZE = 56.dp

/** Part of the logo, so it is not translated. */
private const val WORDMARK = "Capture"
