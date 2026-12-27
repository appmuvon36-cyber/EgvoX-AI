package ai.egvox.capture.ui.shell

import ai.egvox.capture.AccountScope
import ai.egvox.capture.AppContainer
import ai.egvox.capture.BuildConfig
import ai.egvox.capture.R
import ai.egvox.capture.ui.account.AccountScreen
import ai.egvox.capture.ui.account.DevicesScreen
import ai.egvox.capture.ui.account.DevicesViewModel
import ai.egvox.capture.ui.components.MessageScreen
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import kotlinx.coroutines.launch

private enum class Tab(val route: String, @param:StringRes val label: Int, val icon: ImageVector) {
    HOME("home", R.string.nav_home, CaptureIcons.Home),
    TASKS("tasks", R.string.nav_tasks, CaptureIcons.Tasks),
    RECORD("record", R.string.nav_record, CaptureIcons.Record),
    PRODUCTION("production", R.string.nav_production, CaptureIcons.Production),
    EARNINGS("earnings", R.string.nav_earnings, CaptureIcons.Earnings),
}

private const val ACCOUNT = "account"
private const val DEVICES = "devices"

@Composable
fun Shell(container: AppContainer, account: AccountScope, email: String) {
    val navigation = rememberNavController()
    val current = navigation.currentBackStackEntryAsState().value?.destination?.route
    val scope = rememberCoroutineScope()
    val device by container.devices.state.collectAsStateWithLifecycle()

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = { if (Tab.entries.any { it.route == current }) TabBar(current, navigation) },
    ) { padding ->
        val inset = Modifier.padding(padding).consumeWindowInsets(padding)
        NavHost(navigation, startDestination = Tab.HOME.route) {
            composable(Tab.HOME.route) {
                HomeScreen(account.home, email, device, container::registerDevice, { navigation.navigate(ACCOUNT) }, inset)
            }
            // These sections get their API in C3, C4, C5 and C11. Until then the app cannot know whether data exists.
            for (tab in Tab.entries - Tab.HOME) {
                composable(tab.route) {
                    Column(inset) {
                        // Also the only visible name of the section when large text hides the tab labels.
                        Text(
                            stringResource(tab.label),
                            style = MaterialTheme.typography.titleLarge,
                            modifier = Modifier.padding(EgvoxTokens.Space.Lg).semantics { heading() },
                        )
                        MessageScreen(
                            stringResource(R.string.feature_unavailable_title),
                            stringResource(R.string.feature_unavailable_body),
                        )
                    }
                }
            }
            composable(ACCOUNT) {
                AccountScreen(
                    email = email,
                    version = BuildConfig.VERSION_NAME,
                    onBack = navigation::popBackStack,
                    onDevices = { navigation.navigate(DEVICES) },
                    onSignOut = { scope.launch { container.sessions.signOut() } },
                    modifier = inset,
                )
            }
            composable(DEVICES) {
                DevicesScreen(viewModel { DevicesViewModel(container.deviceApi) }, device, navigation::popBackStack, inset)
            }
        }
    }
}

/** Labels are never cut: when the longest one does not fit its tab, every tab shows only its icon. */
@Composable
private fun TabBar(current: String?, navigation: NavHostController) {
    val labels = Tab.entries.map { stringResource(it.label) }
    val style = MaterialTheme.typography.labelSmall
    val measurer = rememberTextMeasurer()
    BoxWithConstraints {
        val tabWidth = constraints.maxWidth / labels.size
        val showLabels = labels.maxOf { measurer.measure(it, style, softWrap = false).size.width } <= tabWidth
        NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
            // One row of its own: the bar would add gaps that "Pendapatan" needs on a 360 dp screen.
            Row(Modifier.fillMaxWidth()) {
                Tab.entries.forEachIndexed { index, tab ->
                    NavigationBarItem(
                        selected = tab.route == current,
                        onClick = {
                            navigation.navigate(tab.route) {
                                popUpTo(navigation.graph.findStartDestination().id) { saveState = true }
                                launchSingleTop = true
                                restoreState = true
                            }
                        },
                        icon = {
                            val name = labels[index].takeUnless { showLabels }
                            // Every icon gets the height of the record circle, so the labels share one line.
                            Box(Modifier.height(EgvoxTokens.Space.Xxl), contentAlignment = Alignment.Center) {
                                if (tab == Tab.RECORD) RecordIcon(name) else Icon(tab.icon, contentDescription = name)
                            }
                        },
                        label = if (showLabels) ({ Text(labels[index], style = style, maxLines = 1, softWrap = false) }) else null,
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = MaterialTheme.colorScheme.primary,
                            selectedTextColor = MaterialTheme.colorScheme.primary,
                            indicatorColor = MaterialTheme.colorScheme.surfaceVariant,
                        ),
                    )
                }
            }
        }
    }
}

@Composable
private fun RecordIcon(name: String?) {
    Box(
        Modifier.size(EgvoxTokens.Space.Xxl).background(CaptureTheme.colors.accent, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(CaptureIcons.Record, contentDescription = name, tint = CaptureTheme.colors.onAccent)
    }
}
