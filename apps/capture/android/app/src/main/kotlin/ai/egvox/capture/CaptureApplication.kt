package ai.egvox.capture

import ai.egvox.capture.core.auth.SealedSessionStore
import ai.egvox.capture.core.config.CaptureConfig
import ai.egvox.capture.core.crypto.AesGcmSealer
import ai.egvox.capture.core.crypto.SealedFile
import ai.egvox.capture.data.DatabaseProvider
import ai.egvox.capture.device.DeviceDescription
import ai.egvox.capture.device.InstallId
import ai.egvox.capture.device.PhoneHardware
import ai.egvox.capture.device.PhoneMonitor
import ai.egvox.capture.security.KeystoreKey
import android.app.Application
import android.content.Context
import androidx.core.content.edit
import java.io.File
import java.time.Duration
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

private class AndroidPlatform(context: Context) : Platform {
    private val sessionKey = KeystoreKey(context, "egvox.capture.session.v1")
    private val databaseKey = KeystoreKey(context, "egvox.capture.database.v1")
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
    override var mountingTutorialSeen: Boolean
        get() = preferences.getBoolean(TUTORIAL_SEEN, false)
        set(value) = preferences.edit { putBoolean(TUTORIAL_SEEN, value) }

    private companion object {
        const val TUTORIAL_SEEN = "mounting_tutorial_seen"
    }
}
