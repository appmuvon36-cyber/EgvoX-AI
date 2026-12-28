package ai.egvox.capture

import ai.egvox.capture.core.account.AccountApi
import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.auth.GoTrueClient
import ai.egvox.capture.core.auth.SessionManager
import ai.egvox.capture.core.auth.SessionStore
import ai.egvox.capture.core.auth.SignOutReason
import ai.egvox.capture.core.config.CaptureConfig
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.device.DeviceState
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.TaskApi
import ai.egvox.capture.core.task.TaskBundleVerifier
import ai.egvox.capture.data.AccountRepository
import ai.egvox.capture.data.CaptureDatabase
import ai.egvox.capture.data.TaskRepository
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.ui.shell.HomeModel
import ai.egvox.capture.ui.tasks.TaskModel
import ai.egvox.capture.ui.tasks.TasksModel
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient

/** Everything that exists only while one account is signed in. [work] ends before its database is closed. */
class AccountScope(
    val userId: String,
    accounts: AccountRepository,
    private val tasks: TaskRepository,
    private val platform: Platform,
    private val device: StateFlow<DeviceState>,
    private val work: CoroutineScope,
    private val database: CaptureDatabase,
    val recorder: Recorder,
) {
    val home = HomeModel(accounts, work)
    val taskList = TasksModel(tasks, work)
    private val openTasks = ConcurrentHashMap<String, TaskModel>()

    fun task(id: String): TaskModel = openTasks.getOrPut(id) {
        TaskModel(id, tasks, platform.hardware, device, work, onReservationChanged = taskList::refresh)
    }

    internal suspend fun close() {
        recorder.close()
        work.coroutineContext.job.cancelAndJoin()
        database.close()
    }
}

/** Android-specific pieces, replaced in tests. */
interface Platform {
    val sessionStore: SessionStore
    fun openDatabase(userId: String): CaptureDatabase
    /** Removes the cached data of every account except [userId], including leftovers of an interrupted sign-out. */
    fun deleteDatabasesExcept(userId: String?)
    fun describeDevice(): DeviceInput
    fun renewInstallId()
    val hardware: CaptureHardware
    fun readPhone(): PhoneReadings

    /** The recordings of [userId] on this phone. They stay, encrypted, when the session ends (SEC-APP-9). */
    fun openRecorder(userId: String, scope: CoroutineScope, io: CoroutineDispatcher): Recorder

    /** Whether this phone has shown the mounting tutorial; not personal, so it survives a sign-out. */
    var mountingTutorialSeen: Boolean
}

/** Wires the app together and ties local data to the account lifecycle. */
class AppContainer(
    config: CaptureConfig,
    http: OkHttpClient,
    val platform: Platform,
    signingKeys: Map<String, ByteArray>,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    val sessions = SessionManager(GoTrueClient(config, http), platform.sessionStore)
    private val api: ApiClient = ApiClient(
        config, http, sessions,
        languageTag = { AppLanguage.current().tag },
        deviceId = { (devices.state.value as? DeviceState.Registered)?.deviceId },
    )
    val deviceApi = DeviceApi(api)
    val devices: DeviceRegistrar = DeviceRegistrar(deviceApi) { withContext(io) { platform.describeDevice() } }

    private val taskApi = TaskApi(api, DeviceSession(devices)) { AppLanguage.current().tag }
    private val bundles = TaskBundleVerifier(SignedArtifactVerifier(signingKeys))

    private val mutableAccount = MutableStateFlow<AccountScope?>(null)
    val account: StateFlow<AccountScope?> = mutableAccount.asStateFlow()

    fun start() {
        scope.launch { sessions.state.collect(::onAuthState) }
        scope.launch { sessions.restore() }
    }

    fun registerDevice() {
        scope.launch { devices.register() }
    }

    private suspend fun onAuthState(state: AuthState) {
        when (state) {
            is AuthState.SignedIn -> if (mutableAccount.value?.userId != state.userId) {
                closeAccount(next = state.userId)
                openAccount(state.userId)
                registerDevice()
            }
            // Cached data never outlives its session, whatever ended it (SEC-APP-9).
            is AuthState.SignedOut -> {
                closeAccount(next = null)
                if (state.reason == SignOutReason.DEVICE_REVOKED) withContext(io) { platform.renewInstallId() }
            }
            AuthState.Loading, AuthState.MfaRequired -> Unit
        }
    }

    private suspend fun openAccount(userId: String) {
        val database = withContext(io) { platform.openDatabase(userId) }
        val accounts = AccountRepository(userId, AccountApi(api), database.accountSnapshots())
        val work = CoroutineScope(scope.coroutineContext + SupervisorJob(scope.coroutineContext[Job]))
        mutableAccount.value = AccountScope(
            userId, accounts, TaskRepository(taskApi, database.cachedDocuments(), bundles),
            platform, devices.state, work, database, platform.openRecorder(userId, work, io),
        )
    }

    private suspend fun closeAccount(next: String?) {
        devices.reset()
        val closing = mutableAccount.value
        mutableAccount.value = null
        withContext(io) {
            closing?.close()
            platform.deleteDatabasesExcept(next)
        }
    }
}
