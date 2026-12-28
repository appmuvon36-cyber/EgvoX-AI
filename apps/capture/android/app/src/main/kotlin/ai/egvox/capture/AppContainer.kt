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
import ai.egvox.capture.core.model.ModelDevice
import ai.egvox.capture.core.model.ModelStore
import ai.egvox.capture.core.model.Models
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.qa.QaApi
import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.TaskApi
import ai.egvox.capture.core.task.TaskBundleVerifier
import ai.egvox.capture.core.upload.RecordingApi
import ai.egvox.capture.core.upload.TusClient
import ai.egvox.capture.data.AccountRepository
import ai.egvox.capture.data.CaptureDatabase
import ai.egvox.capture.data.EarningsRepository
import ai.egvox.capture.data.RecordingRepository
import ai.egvox.capture.core.earnings.EarningsApi
import ai.egvox.capture.core.earnings.PayoutApi
import ai.egvox.capture.ui.earnings.EarningsModel
import ai.egvox.capture.ui.earnings.WithdrawModel
import ai.egvox.capture.data.TaskRepository
import ai.egvox.capture.detect.Detection
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.record.VoiceSettings
import ai.egvox.capture.ui.production.RecordingModel
import ai.egvox.capture.ui.shell.HomeModel
import ai.egvox.capture.ui.tasks.TaskModel
import ai.egvox.capture.ui.tasks.TasksModel
import ai.egvox.capture.upload.Uploads
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient

/** Everything that exists only while one account is signed in. [work] ends before its database is closed. */
class AccountScope(
    val userId: String,
    accounts: AccountRepository,
    private val tasks: TaskRepository,
    private val recordings: RecordingRepository,
    earnings: EarningsRepository,
    private val payouts: PayoutApi,
    private val platform: Platform,
    private val device: StateFlow<DeviceState>,
    private val work: CoroutineScope,
    private val database: CaptureDatabase,
    val recorder: Recorder,
    val uploads: Uploads,
    val detection: Detection,
    /** The person has just signed in, as opposed to the app being opened again. */
    val justSignedIn: Boolean,
) {
    val home = HomeModel(accounts, work)
    val taskList = TasksModel(tasks, work)
    val earnings = EarningsModel(earnings, work)
    private val openTasks = ConcurrentHashMap<String, TaskModel>()

    fun task(id: String): TaskModel = openTasks.getOrPut(id) {
        TaskModel(id, tasks, platform.hardware, device, work, taskList::refresh, detection::prepare)
    }

    private val openRecordings = ConcurrentHashMap<String, RecordingModel>()

    fun recording(id: String): RecordingModel = openRecordings.getOrPut(id) {
        RecordingModel(id, recordings, tasks, work, uploads::refresh)
    }

    private val openWithdrawals = ConcurrentHashMap<String, WithdrawModel>()

    fun withdrawals(region: String): WithdrawModel = openWithdrawals.getOrPut(region) {
        WithdrawModel(region, payouts, work, earnings::refresh)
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

    /** Whether recordings may be sent over any network, or over Wi-Fi only. A setting of the phone, not of an account. */
    var uploadOverMobile: Boolean

    /** Lets the system start the app again to go on with uploads, once a network of the allowed kind is there. */
    fun scheduleUploads(overMobile: Boolean)
    fun cancelUploads()

    /** The voice of the prompts, a setting of the phone. */
    val voice: VoiceSettings

    /** Where model files are kept, apart from any account. */
    val modelStore: ModelStore
    val modelDevice: ModelDevice

    /** Whether this phone has shown the mounting tutorial; not personal, so it survives a sign-out. */
    var mountingTutorialSeen: Boolean
}

/** Wires the app together and ties local data to the account lifecycle. */
class AppContainer(
    private val config: CaptureConfig,
    private val http: OkHttpClient,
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

    private val deviceSession = DeviceSession(devices)
    private val taskApi = TaskApi(api, deviceSession) { AppLanguage.current().tag }
    private val recordingApi = RecordingApi(api, deviceSession)
    private val qaApi = QaApi(api, deviceSession)
    private val earningsApi = EarningsApi(api, deviceSession)
    private val payoutApi = PayoutApi(api)
    private val storage = TusClient(http, config.supabaseUrl, io)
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

    /** Recordings leave the phone with the session only if the person has said so (SEC-APP-9). */
    suspend fun signOut(deleteRecordings: Boolean) = withContext(NonCancellable) {
        if (deleteRecordings) mutableAccount.value?.uploads?.deleteAll()
        sessions.signOut()
    }

    /** Lets the uploads of a restored session run while the app is in the background. Returns when nothing is left to do. */
    suspend fun finishUploads() {
        sessions.state.first { it != AuthState.Loading }
        val state = sessions.state.value
        if (state is AuthState.SignedIn) account.first { it?.userId == state.userId }?.uploads?.awaitIdle()
    }

    private var signedOutBefore = false

    private suspend fun onAuthState(state: AuthState) {
        if (state !is AuthState.SignedIn && state != AuthState.Loading) signedOutBefore = true
        when (state) {
            is AuthState.SignedIn -> if (mutableAccount.value?.userId != state.userId) {
                closeAccount(next = state.userId)
                openAccount(state.userId)
                registerDevice()
            }
            // Cached data never outlives its session, whatever ended it (SEC-APP-9).
            is AuthState.SignedOut -> {
                closeAccount(next = null)
                platform.cancelUploads()
                if (state.reason == SignOutReason.DEVICE_REVOKED) withContext(io) { platform.renewInstallId() }
            }
            AuthState.Loading, AuthState.MfaRequired -> Unit
        }
    }

    private suspend fun openAccount(userId: String) {
        val database = withContext(io) { platform.openDatabase(userId) }
        val accounts = AccountRepository(userId, AccountApi(api), database.accountSnapshots())
        val work = CoroutineScope(scope.coroutineContext + SupervisorJob(scope.coroutineContext[Job]))
        val recorder = platform.openRecorder(userId, work, io)
        val tasks = TaskRepository(taskApi, database.cachedDocuments(), bundles)
        val recordings = RecordingRepository(recordingApi, qaApi, database.cachedDocuments())
        val uploads = Uploads(
            recorder, recordingApi, storage, platform, work, io,
            currentReservation = { taskId -> taskApi.detail(taskId).reservation?.takeIf { it.holdsSlot(Instant.now()) }?.id },
            savedReservation = { taskId -> tasks.task(taskId).map { it?.value?.reservation } },
            recordings = recordings,
        )
        val models = withContext(io) { Models(api, deviceSession, http, config.supabaseUrl, platform.modelStore, platform.modelDevice, io) }
        val detection = Detection(models, recorder, platform, work)
        mutableAccount.value = AccountScope(
            userId, accounts, tasks, recordings, EarningsRepository(earningsApi, database.cachedDocuments()), payoutApi,
            platform, devices.state, work, database, recorder, uploads, detection, signedOutBefore,
        )
        detection.sync()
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
