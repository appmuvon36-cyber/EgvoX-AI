package ai.egvox.capture.ui.shell

import ai.egvox.capture.AccountScope
import ai.egvox.capture.AppContainer
import ai.egvox.capture.BuildConfig
import ai.egvox.capture.R
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.ui.account.AccountScreen
import ai.egvox.capture.ui.account.DevicesScreen
import ai.egvox.capture.ui.account.DevicesViewModel
import ai.egvox.capture.ui.account.PhonesScreen
import ai.egvox.capture.ui.account.PhonesViewModel
import ai.egvox.capture.ui.account.hasPhoneList
import ai.egvox.capture.ui.components.CaptureCard
import ai.egvox.capture.ui.components.LoadingCard
import ai.egvox.capture.ui.components.PrimaryButton
import ai.egvox.capture.ui.components.ScreenWithActions
import ai.egvox.capture.ui.earnings.EarningScreen
import ai.egvox.capture.ui.earnings.EarningsScreen
import ai.egvox.capture.ui.earnings.WithdrawScreen
import ai.egvox.capture.ui.prepare.MountingTutorial
import ai.egvox.capture.ui.prepare.PrepareScreen
import ai.egvox.capture.ui.production.ProductionScreen
import ai.egvox.capture.ui.production.RecordingDetailScreen
import ai.egvox.capture.ui.tasks.ActiveTask
import ai.egvox.capture.ui.tasks.ListProblem
import ai.egvox.capture.ui.tasks.TaskDetailScreen
import ai.egvox.capture.ui.tasks.TasksModel
import ai.egvox.capture.ui.tasks.TasksScreen
import ai.egvox.capture.ui.tasks.rememberNow
import ai.egvox.capture.ui.theme.CaptureIcons
import ai.egvox.capture.ui.theme.CaptureTheme
import ai.egvox.capture.ui.theme.EgvoxTokens
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.runtime.LaunchedEffect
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
private const val PHONES = "phones"
private const val TUTORIAL = "mounting-tutorial"

/** In-app routes only; the app opens no link from outside (SEC-APP-10). */
private const val TASK = "task/{id}"
private const val PREPARE = "prepare/{id}"
private const val RECORDING = "recording/{id}"
private const val EARNING = "earning/{id}"
private const val WITHDRAW = "withdraw/{region}"

@Composable
fun Shell(container: AppContainer, account: AccountScope, email: String) {
    val navigation = rememberNavController()
    val current = navigation.currentBackStackEntryAsState().value?.destination?.route
    val scope = rememberCoroutineScope()
    val device by container.devices.state.collectAsStateWithLifecycle()

    val recorder by account.recorder.state.collectAsStateWithLifecycle()
    LaunchedEffect(recorder.loaded) {
        // A recording that the end of the app cut short is shown first, so nobody has to look for it.
        recorder.recordings.firstOrNull { it.state != RecordingState.STAGED_ENCRYPTED && !it.state.sent }
            ?.let { navigation.navigate("prepare/${it.terms.taskId}") }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = { if (Tab.entries.any { it.route == current }) TabBar(current, navigation) },
    ) { padding ->
        val inset = Modifier.padding(padding).consumeWindowInsets(padding)
        NavHost(navigation, startDestination = Tab.HOME.route) {
            composable(Tab.HOME.route) {
                HomeScreen(account.home, email, device, container::registerDevice, { navigation.navigate(ACCOUNT) }, inset,
                    account.taskList, { navigation.navigate("task/$it") }, { navigation.navigate("prepare/$it") },
                    recorder.recordings, account.uploads, account.justSignedIn, { navigation.openTab(Tab.PRODUCTION) },
                    { navigation.navigate("recording/$it") },
                    account.earnings, { navigation.openTab(Tab.EARNINGS) })
            }
            composable(Tab.TASKS.route) {
                TasksScreen(account.taskList, { navigation.navigate("task/$it") }, inset)
            }
            composable(Tab.RECORD.route) {
                RecordTab(account.taskList, { navigation.navigate("prepare/$it") }, { navigation.openTab(Tab.TASKS) }, inset)
            }
            composable(TASK) { entry ->
                val id = entry.arguments?.getString("id").orEmpty()
                TaskDetailScreen(
                    account.task(id),
                    onBack = navigation::popBackStack,
                    onPrepare = { navigation.navigate("prepare/$id") },
                    onChooseTask = { navigation.openTab(Tab.TASKS) },
                    onVerification = { navigation.openTab(Tab.HOME) },
                    modifier = inset,
                )
            }
            composable(PREPARE) { entry ->
                PrepareScreen(
                    account.task(entry.arguments?.getString("id").orEmpty()),
                    container.platform,
                    account.recorder,
                    account.uploads,
                    account.detection,
                    onBack = navigation::popBackStack,
                    onSent = { navigation.openTab(Tab.PRODUCTION) },
                    onChooseTask = { navigation.openTab(Tab.TASKS) },
                    onPhones = if (device.hasPhoneList) ({ navigation.navigate(PHONES) }) else null,
                    modifier = inset,
                )
            }
            composable(RECORDING) { entry ->
                RecordingDetailScreen(
                    account.recording(entry.arguments?.getString("id").orEmpty()),
                    onBack = navigation::popBackStack,
                    onPrepare = { navigation.navigate("prepare/$it") },
                    modifier = inset,
                )
            }
            composable(TUTORIAL) { MountingTutorial(navigation::popBackStack, navigation::popBackStack, inset) }
            composable(Tab.PRODUCTION.route) {
                ProductionScreen(account.uploads, account.recorder, { navigation.navigate("prepare/$it") }, { navigation.navigate("recording/$it") }, inset)
            }
            composable(Tab.EARNINGS.route) {
                EarningsScreen(account.earnings, { navigation.navigate("earning/$it") }, { navigation.navigate("withdraw/$it") }, inset)
            }
            composable(EARNING) { entry ->
                EarningScreen(
                    account.earnings,
                    entry.arguments?.getString("id").orEmpty(),
                    onBack = navigation::popBackStack,
                    onRecording = { navigation.navigate("recording/$it") },
                    modifier = inset,
                )
            }
            composable(WITHDRAW) { entry ->
                WithdrawScreen(account.withdrawals(entry.arguments?.getString("region").orEmpty()), navigation::popBackStack, inset)
            }
            composable(ACCOUNT) {
                AccountScreen(
                    email = email,
                    version = BuildConfig.VERSION_NAME,
                    onBack = navigation::popBackStack,
                    onDevices = { navigation.navigate(DEVICES) },
                    onMountingTutorial = { navigation.navigate(TUTORIAL) },
                    recordings = recorder.recordings,
                    uploads = account.uploads,
                    usedBytes = account.recorder::usedBytes,
                    voice = container.platform.voice,
                    onUploads = { navigation.openTab(Tab.PRODUCTION) },
                    onSignOut = { delete -> scope.launch { container.signOut(delete) } },
                    modifier = inset,
                )
            }
            composable(DEVICES) {
                DevicesScreen(
                    viewModel { DevicesViewModel(container.deviceApi) }, device, navigation::popBackStack, { navigation.navigate(PHONES) }, inset,
                )
            }
            composable(PHONES) {
                PhonesScreen(viewModel { PhonesViewModel(container.deviceApi) }, device, navigation::popBackStack, inset)
            }
        }
    }
}

/** Switches tabs and keeps each tab's own place. */
private fun NavHostController.navigateTab(tab: Tab) {
    val start = graph.findStartDestination().id
    // Restoring the first tab could bring back the one just left, because the library files its state under both names.
    if (tab == Tab.HOME && popBackStack(start, inclusive = false, saveState = true)) return
    navigate(tab.route) {
        popUpTo(start) { saveState = true }
        launchSingleTop = true
        restoreState = true
    }
}

/** Leaves a detail screen for the start of a tab. */
private fun NavHostController.openTab(tab: Tab) = navigate(tab.route) {
    popUpTo(graph.findStartDestination().id)
    launchSingleTop = true
}

/** The camera is reached only through a reservation (FR-C-12). */
@Composable
private fun RecordTab(tasks: TasksModel, onPrepare: (String) -> Unit, onChooseTask: () -> Unit, modifier: Modifier) {
    val state by tasks.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { tasks.refresh() }
    val now by rememberNow()
    val reserved = state.reserved(now)
    ScreenWithActions(
        modifier,
        actions = when {
            reserved != null -> ({ PrimaryButton(stringResource(R.string.task_prepare), { onPrepare(reserved.id) }) })
            state.saved != null -> ({ PrimaryButton(stringResource(R.string.record_no_task_action), onChooseTask) })
            else -> null
        },
    ) {
        Text(
            stringResource(R.string.nav_record),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.semantics { heading() },
        )
        ListProblem(state, tasks::refresh)
        when {
            reserved != null -> ActiveTask(reserved)
            state.saved != null -> CaptureCard {
                Text(stringResource(R.string.record_no_task_title), style = MaterialTheme.typography.titleMedium)
                Text(stringResource(R.string.record_no_task_body))
            }
            state.refreshing -> LoadingCard()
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
                        onClick = { navigation.navigateTab(tab) },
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
