package ai.egvox.capture

import ai.egvox.capture.core.auth.Session
import ai.egvox.capture.core.auth.SessionStore
import ai.egvox.capture.core.config.CaptureConfig
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.VideoMode
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.CaptureHardware
import ai.egvox.capture.core.task.PhoneReadings
import ai.egvox.capture.core.task.ThermalState
import ai.egvox.capture.data.CaptureDatabase
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.io.File
import java.nio.file.Files
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.Interruption
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.record.RecordingStore
import ai.egvox.capture.record.Recorder
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

/** Answers Supabase Auth and FastAPI calls in memory, keyed by "METHOD /path". Exists only in tests. */
class FakeBackend : Interceptor {
    val replies = ConcurrentHashMap<String, Pair<Int, String>>()
    /** Answers that depend on earlier commands; they win over [replies]. */
    val dynamic = ConcurrentHashMap<String, () -> Pair<Int, String>>()
    val requests = CopyOnWriteArrayList<String>()
    val bodies = ConcurrentHashMap<String, String>()
    @Volatile var offline = false

    init {
        signInAs("user-a")
        replies["POST /auth/v1/logout"] = 204 to ""
        replies["GET /api/v1/verification/status"] = 200 to """{"items":[]}"""
        replies["POST /api/v1/capture/devices"] = 200 to device("d1")
        replies["GET /api/v1/capture/tasks"] = 200 to """{"items":[],"next_cursor":null}"""
        replies["GET /api/v1/capture/devices"] = 200 to """{"items":[${device("d1")},${device("d2")}],"next_cursor":null}"""
    }

    fun signInAs(userId: String, factors: String = "[]") {
        replies["POST /auth/v1/token"] = 200 to token(userId, factors)
        replies["GET /api/v1/me"] = 200 to
            """{"user_id":"$userId","email":"$userId@example.com","profile":{"id":"$userId","display_name":"Name of $userId","status":"active"}}"""
    }

    fun token(userId: String, factors: String = "[]") =
        """{"access_token":"access-$userId","refresh_token":"refresh-$userId","expires_in":3600,
           "user":{"id":"$userId","email":"$userId@example.com","factors":$factors}}"""

    fun device(id: String) =
        """{"id":"$id","install_id":"i","model":"Test Model","last_seen_at":"2026-12-27T00:00:00.000Z","revoked_at":null}"""

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val key = "${request.method} ${request.url.encodedPath}"
        requests += key
        if (offline) throw IOException("offline")
        request.body?.let { bodies[key] = Buffer().also(it::writeTo).readUtf8() }
        val (status, body) = dynamic[key]?.invoke() ?: replies[key] ?: (404 to "{}")
        return Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("test")
            .body(body.toResponseBody("application/json".toMediaType())).build()
    }
}

class FakePlatform : Platform {
    var savedSession: Session? = null
    val deletions = CopyOnWriteArrayList<String?>()
    val databases = CopyOnWriteArrayList<CaptureDatabase>()
    @Volatile var renewals = 0

    override val sessionStore = object : SessionStore {
        override suspend fun load() = savedSession
        override suspend fun save(session: Session) {
            savedSession = session
        }
        override suspend fun clear() {
            savedSession = null
        }
    }

    override fun openDatabase(userId: String): CaptureDatabase =
        Room.inMemoryDatabaseBuilder(ApplicationProvider.getApplicationContext(), CaptureDatabase::class.java)
            .build().also(databases::add)

    override fun deleteDatabasesExcept(userId: String?) {
        deletions += userId
    }

    override fun describeDevice() =
        DeviceInput("i", "android", "Test Model", "16", "0.1.0", DeviceCapabilities(emptyList(), false, emptyList()))

    override fun renewInstallId() {
        renewals++
    }

    @Volatile var phone = PhoneReadings(
        cameraAllowed = true, microphoneAllowed = false, freeStorageBytes = 18_000_000_000, batteryPercent = 82,
        thermalState = ThermalState.NOMINAL, network = PhoneReadings.Network.WIFI,
    )
    var modes = listOf(VideoMode(1920, 1080, 30, "h264"))
    override fun readPhone() = phone

    val recordingRoot: File = Files.createTempDirectory("recordings").toFile().apply { deleteOnExit() }
    val camera = FakeCamera()
    val finalizer = FakeFinalizer()
    val clock = FakeClock()
    override fun openRecorder(userId: String, scope: CoroutineScope, io: CoroutineDispatcher) = Recorder(
        RecordingStore(recordingRoot, userId) { SecretKeySpec(ByteArray(32), "AES") },
        camera, finalizer, clock, ::readPhone, File(recordingRoot, "test-recording"), scope, io,
    )

    /** A recording that was interrupted by a call after [savedMs], stored by an earlier run of the app. */
    fun interrupted(userId: String, taskId: String, savedMs: Long = 42_000) {
        val terms = RecordingTerms(taskId, "earlier", "profile", "spec", true, minDurationMs = 60_000, maxDurationMs = 720_000)
        val log = RecordingLog(
            "00000000-0000-4000-8000-0000000000f1", terms,
            CaptureSettings(1920, 1080, 30, "h264", false, true, 1, true), RecordingState.PREFLIGHT_PASSED, timezoneOffsetMinutes = 420)
        val store = RecordingStore(recordingRoot, userId) { SecretKeySpec(ByteArray(32), "AES") }
        store.create(log)
        val running = log.begin(clock.elapsedUs(), clock)
        clock.ms += savedMs
        store.save(running.interrupt(Interruption.INCOMING_CALL, savedMs, clock))
    }

    override var mountingTutorialSeen = false
    override val hardware = object : CaptureHardware {
        override fun modes(fps: Int) = modes.filter { it.fps == fps }
        override fun cameraSizes() = modes.map { it.width to it.height }
        override fun hasMotionSensors() = true
        override fun cameraClockAligned() = true
    }
}

fun testContainer(
    backend: FakeBackend,
    platform: Platform,
    scope: CoroutineScope,
    signingKeys: Map<String, ByteArray> = BundleFixture.keys,
): AppContainer {
    val config = CaptureConfig.parse("https://api.example.com", "https://auth.example.com", "sb_publishable_test")
    val http = OkHttpClient.Builder().addInterceptor(backend).build()
    return AppContainer((config as CaptureConfig.Result.Valid).config, http, platform, signingKeys, scope)
}
