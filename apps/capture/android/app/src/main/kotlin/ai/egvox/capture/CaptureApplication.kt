package ai.egvox.capture

import ai.egvox.capture.core.auth.SealedSessionStore
import ai.egvox.capture.core.config.CaptureConfig
import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import ai.egvox.capture.core.model.Accelerator
import ai.egvox.capture.core.model.BoxesScoresV1
import ai.egvox.capture.core.model.DetectionModel
import ai.egvox.capture.core.model.ModelDevice
import ai.egvox.capture.core.model.ModelStore
import ai.egvox.capture.core.record.RecordingStore
import ai.egvox.capture.data.DatabaseProvider
import ai.egvox.capture.device.DeviceDescription
import ai.egvox.capture.device.InstallId
import ai.egvox.capture.device.PhoneHardware
import ai.egvox.capture.device.PhoneMonitor
import ai.egvox.capture.record.PhoneCamera
import ai.egvox.capture.record.PhoneClock
import ai.egvox.capture.record.PhoneFinalizer
import ai.egvox.capture.record.PhonePrompter
import ai.egvox.capture.record.Recorder
import ai.egvox.capture.record.VoiceSettings
import ai.egvox.capture.security.KeystoreKey
import ai.egvox.capture.upload.UploadWorker
import android.app.Application
import android.content.Context
import android.os.Build
import androidx.core.content.edit
import java.io.File
import java.time.Duration
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import okhttp3.OkHttpClient

class CaptureApplication : Application() {
    /** Null when the build has no valid public configuration; the UI then explains it instead of calling anything. */
    var container: AppContainer? = null
        private set

    override fun onCreate() {
        super.onCreate()
        val config = CaptureConfig.parse(BuildConfig.API_URL, BuildConfig.SUPABASE_URL, BuildConfig.SUPABASE_KEY)
        if (config is CaptureConfig.Result.Valid) {
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            container = AppContainer(config.config, httpClient(), AndroidPlatform(this), signingKeys(), scope).also { it.start() }
        }
    }

    /** Written into the app when it is built; a key is never accepted from the network. */
    private fun signingKeys(): Map<String, ByteArray> = BuildConfig.SIGNING_KEYS.split(',').filter { it.isNotEmpty() }
        .associate { entry -> entry.substringBefore('=') to entry.substringAfter('=').hexToByteArray() }

    /** No logging interceptor and no disk cache: requests carry tokens and personal data. */
    private fun httpClient() = OkHttpClient.Builder()
        .callTimeout(Duration.ofSeconds(30))
        .followRedirects(false)
        .build()
}

private class AndroidPlatform(private val context: Context) : Platform {
    private val sessionKey = KeystoreKey(context, "egvox.capture.session.v1")
    private val databaseKey = KeystoreKey(context, "egvox.capture.database.v1")
    private val recordingKey = KeystoreKey(context, "egvox.capture.recordings.v1")
    private val databases = DatabaseProvider(context, databaseKey::getOrCreate)
    private val installId = InstallId(File(context.noBackupFilesDir, "install-id"))
    override val hardware = PhoneHardware(context)
    private val description = DeviceDescription(hardware, BuildConfig.VERSION_NAME)
    private val monitor = PhoneMonitor(context)
    private val preferences = context.getSharedPreferences("phone", Context.MODE_PRIVATE)

    override val sessionStore = SealedSessionStore(
        SealedFile(File(context.noBackupFilesDir, "session.bin"), AesGcmSealer("session", sessionKey::getOrCreate)),
    )

    override fun openDatabase(userId: String) = databases.open(userId)
    override fun deleteDatabasesExcept(userId: String?) = databases.deleteExcept(userId)
    override fun describeDevice() = description.describe(installId.get())
    override fun renewInstallId() = installId.renew()
    override fun readPhone() = monitor.read()
    override fun openRecorder(userId: String, scope: CoroutineScope, io: CoroutineDispatcher): Recorder {
        val store = RecordingStore(File(context.noBackupFilesDir, "recordings"), userId, recordingKey::getOrCreate)
        return Recorder(
            store, PhoneCamera(context), PhoneFinalizer(store), PhoneClock(context), ::readPhone, PhonePrompter(context, voice),
            testFile = File(context.noBackupFilesDir, "test-recording"), scope, io,
        )
    }

    override var mountingTutorialSeen: Boolean
        get() = preferences.getBoolean(TUTORIAL_SEEN, false)
        set(value) = preferences.edit { putBoolean(TUTORIAL_SEEN, value) }

    override var uploadOverMobile: Boolean
        get() = preferences.getBoolean(UPLOAD_OVER_MOBILE, false)
        set(value) = preferences.edit { putBoolean(UPLOAD_OVER_MOBILE, value) }

    override val voice = object : VoiceSettings {
        override var voiceOn: Boolean
            get() = preferences.getBoolean(VOICE_ON, true)
            set(value) = preferences.edit { putBoolean(VOICE_ON, value) }
        override var voiceVolume: Float
            get() = preferences.getFloat(VOICE_VOLUME, 1f)
            set(value) = preferences.edit { putFloat(VOICE_VOLUME, value) }
    }

    override val modelStore by lazy { ModelStore(File(context.noBackupFilesDir, "models")) }

    /** No runtime is part of the app until one has been evaluated (OD-C1). Until then no model can be used or fetched. */
    override val modelDevice = ModelDevice(
        DetectionModel.Platform.ANDROID, Build.VERSION.SDK_INT, runtimes = emptyMap(), setOf(BoxesScoresV1.NAME), setOf(Accelerator.CPU),
    )

    override fun scheduleUploads(overMobile: Boolean) = UploadWorker.schedule(context, overMobile)
    override fun cancelUploads() = UploadWorker.cancel(context)

    private companion object {
        const val TUTORIAL_SEEN = "mounting_tutorial_seen"
        const val UPLOAD_OVER_MOBILE = "upload_over_mobile"
        const val VOICE_ON = "voice_guidance"
        const val VOICE_VOLUME = "voice_guidance_volume"
    }
}
