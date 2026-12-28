package ai.egvox.capture.core.model

import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.net.ApiClient
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.net.HttpMethod
import ai.egvox.capture.core.net.isStorageOf
import java.io.IOException
import java.time.Duration
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.coroutines.executeAsync

/** Delivers signed models to this phone and stops using revoked ones (FR-C-41, FR-C-45). */
class Models(
    private val api: ApiClient,
    private val device: DeviceSession,
    http: OkHttpClient,
    private val project: HttpUrl,
    private val store: ModelStore,
    private val phone: ModelDevice,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    private val http = http.newBuilder()
        .callTimeout(Duration.ZERO)
        .readTimeout(Duration.ofSeconds(60))
        .followRedirects(false)
        .build()

    /** Fetches the full list. A failure changes nothing. [inUse] are models that an unfinished recording has loaded. */
    suspend fun sync(inUse: Set<String>) = withContext(io) {
        try {
            val list = device.command {
                api.call(HttpMethod.GET, "capture/model-revocations", Revocations.serializer())
            }
            store.replaceRevoked(list.revoked)
            store.deleteRevoked(inUse)
        } catch (_: ApiException) {
            // The last list stays in force.
        } catch (_: IOException) {
            // The same: the list on the disk is replaced as a whole or not at all.
        }
    }

    /**
     * The model for one [role] with its files checked, or null when there is none to use. Files are fetched only while
     * [mayDownload]; one that is already here needs no network.
     */
    suspend fun prepare(bundle: ModelBundle, role: DetectionModel.Role, mayDownload: () -> Boolean): UsableModel? = withContext(io) {
        val usable = store.revoked?.let { bundle.usable(role, phone, it) } ?: return@withContext null
        try {
            store.claim(bundle, usable.model)
            for (file in usable.model.files) {
                if (store.has(file)) continue
                if (!mayDownload()) return@withContext null
                download(file, mayDownload)
            }
            // The list may have changed during the download.
            usable.takeIf { store.revoked?.let { now -> bundle.usable(role, phone, now) } == it }
        } catch (_: ApiException) {
            // Includes `model_revoked`. The next list says so too.
            null
        } catch (_: IOException) {
            null
        }
    }

    private suspend fun download(file: ModelFile, mayDownload: () -> Boolean) {
        // An address may end between the answer and its use, so one more is asked for.
        if (!fetch(file, mayDownload) && !fetch(file, mayDownload)) throw IOException("The model file is not available")
    }

    /** False when the address is no longer accepted. It is used once and never kept or logged. */
    private suspend fun fetch(file: ModelFile, mayDownload: () -> Boolean): Boolean {
        val address = device.command {
            api.call(HttpMethod.GET, "capture/model-files/${file.sha256}", Address.serializer())
        }
        val url = address.url.toHttpUrlOrNull()
        if (url == null || !url.isStorageOf(project) || address.sha256 != file.sha256 || address.bytes != file.bytes) {
            throw ApiException.MalformedResponse(null)
        }
        val context = coroutineContext
        http.newCall(Request.Builder().url(url).build()).executeAsync().use { response ->
            if (response.code in 400..499) return false
            if (response.code != 200) throw IOException("The storage answered ${response.code}")
            store.receive(file, response.body.byteStream()) {
                context.ensureActive()
                if (!mayDownload()) throw IOException("The network may not be used any more")
            }
        }
        return true
    }

    @Serializable
    private data class Address(
        val sha256: String,
        @SerialName("size_bytes") val bytes: Long,
        val url: String,
        @SerialName("expires_at") val expiresAt: String,
    )

    @Serializable
    private data class Revocations(@SerialName("checked_at") val checkedAt: String, val revoked: Set<String>)
}
