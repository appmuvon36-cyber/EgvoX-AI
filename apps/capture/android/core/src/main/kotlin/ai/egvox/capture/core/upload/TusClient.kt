package ai.egvox.capture.core.upload

import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.net.ApiException
import java.io.IOException
import java.time.Duration
import java.util.Base64
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.coroutines.executeAsync
import okio.BufferedSink

/** The storage no longer knows this upload, or its token has ended. The file needs a new session. */
class UploadGoneException : Exception("The upload no longer exists")

/** The storage will never take this file. */
class UploadRefusedException(val status: Int) : Exception("The storage refused the file with status $status")

/** The encrypted copy on this phone cannot be read. */
class StagedFileException : Exception("The staged file cannot be read")

/**
 * The resumable part of TUS 1.0 that the storage needs. Files go straight from their encrypted copy into the connection;
 * nothing plain is written. Only the storage of our own project is ever contacted, whatever the answer of the API says.
 */
class TusClient(http: OkHttpClient, private val project: HttpUrl, private val io: CoroutineDispatcher = Dispatchers.IO) {
    // One chunk may take minutes on a slow network. A connection that stands still ends after the write timeout.
    private val http = http.newBuilder()
        .callTimeout(Duration.ZERO)
        .writeTimeout(Duration.ofSeconds(60))
        .readTimeout(Duration.ofSeconds(60))
        .followRedirects(false)
        .build()

    /** Returns the address that takes the content. */
    suspend fun create(target: UploadTarget, bytes: Long): String {
        val endpoint = trusted(target.endpoint.toHttpUrlOrNull())
        val metadata = target.metadata.entries.joinToString(",") { (name, value) ->
            "$name ${Base64.getEncoder().encodeToString(value.toByteArray())}"
        }
        return send(request(endpoint, target).post(ByteArray(0).toRequestBody()).header("Upload-Length", "$bytes").header("Upload-Metadata", metadata)) {
            if (it.code != 201) throw failure(it.code)
            trusted(it.header("Location")?.let(endpoint::resolve)).toString()
        }
    }

    /** How much the storage has. */
    suspend fun offset(target: UploadTarget, location: String): Long =
        send(request(trusted(location.toHttpUrlOrNull()), target).head()) {
            if (!it.isSuccessful) throw failure(it.code)
            offsetOf(it)
        }

    /** Sends the chunk that starts at [offset] and returns where the next one starts. */
    suspend fun append(
        target: UploadTarget,
        location: String,
        file: StagedFile.Reader,
        offset: Long,
        onProgress: (Long) -> Unit,
    ): Long {
        val length = minOf(target.chunkSize.toLong(), file.size - offset)
        val body = Chunk(file, offset, length, onProgress)
        val request = request(trusted(location.toHttpUrlOrNull()), target).patch(body).header("Upload-Offset", "$offset")
        return try {
            send(request) {
                when {
                    it.isSuccessful -> offsetOf(it)
                    // Another attempt got further, or not as far, as this phone thought.
                    it.code == 409 -> offset(target, location)
                    else -> throw failure(it.code)
                }
            }
        } catch (e: ApiException.Offline) {
            throw if (body.unreadable) StagedFileException() else e
        }
    }

    private class Chunk(
        private val file: StagedFile.Reader,
        private val offset: Long,
        private val length: Long,
        private val onProgress: (Long) -> Unit,
    ) : RequestBody() {
        @Volatile var unreadable = false
            private set

        override fun contentType() = "application/offset+octet-stream".toMediaType()
        override fun contentLength() = length
        // The reader is not thread-safe, and the caller repeats a failed chunk after asking for the offset.
        override fun isOneShot() = true

        override fun writeTo(sink: BufferedSink) {
            val buffer = ByteArray(StagedFile.CHUNK_BYTES)
            var done = 0L
            while (done < length) {
                val count = try {
                    file.read(offset + done, buffer, 0, minOf(buffer.size.toLong(), length - done).toInt())
                } catch (e: IOException) {
                    unreadable = true
                    throw e
                }
                sink.write(buffer, 0, count)
                done += count
                onProgress(offset + done)
            }
        }
    }

    private fun request(url: HttpUrl, target: UploadTarget) = Request.Builder().url(url)
        .apply { target.headers.forEach { (name, value) -> header(name, value) } }
        .header("Tus-Resumable", "1.0.0")

    private suspend fun <T> send(request: Request.Builder, read: suspend (Response) -> T): T = withContext(io) {
        val response = try {
            http.newCall(request.build()).executeAsync()
        } catch (_: IOException) {
            throw ApiException.Offline()
        }
        response.use { read(it) }
    }

    private fun offsetOf(response: Response): Long =
        response.header("Upload-Offset")?.toLongOrNull() ?: throw ApiException.MalformedResponse(null)

    private fun failure(status: Int): Exception = when (status) {
        400, 401, 403, 404, 410 -> UploadGoneException()
        408, 423, 425, 429, in 500..599 -> ApiException.Rejected(status, null, null, null)
        else -> UploadRefusedException(status)
    }

    /** `project.supabase.co`, or the host next to it that the storage recommends for large files. */
    private fun trusted(url: HttpUrl?): HttpUrl {
        val direct = project.host.replaceFirst(".", ".storage.")
        val known = url != null && url.scheme == project.scheme && url.port == project.port &&
            (url.host == project.host || url.host == direct && project.host.endsWith(".supabase.co"))
        if (!known) throw ApiException.MalformedResponse(null)
        return url
    }
}
