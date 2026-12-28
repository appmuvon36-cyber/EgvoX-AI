package ai.egvox.capture

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

/** Recordings as the C4 and C5 contract describes them, with the storage behind them. Exists only in tests. */
class FakeUploads(backend: FakeBackend) {
    class Recording(val id: String, val body: JsonObject) {
        var state = "CREATED"
        var verified = false
        var events = 0
        val pending = mutableSetOf("sidecar", "video")
    }

    val recordings = CopyOnWriteArrayList<Recording>()

    /** Codes that the next registrations are refused with. */
    val refusals = CopyOnWriteArrayList<Pair<Int, String>>()

    /** The reasons of all discard requests. */
    val discards = CopyOnWriteArrayList<String>()

    /** Discarding is answered with an error that passes. */
    @Volatile var offline = false

    /** Whether the server confirms a file as soon as it has arrived. */
    @Volatile var checks = true

    /** Storage that takes the first chunk of the video and then no more. */
    @Volatile var stalled = false

    /** What C10 adds to a recording in the list, and the answer to its detail. */
    var taskId = "task"
    @Volatile var extras: (Recording) -> String = { "" }
    @Volatile var detail: (Recording) -> Pair<Int, String> = { 404 to "{}" }
    private val sessions = linkedMapOf<String, String>()
    private val files = linkedMapOf<String, Pair<Long, Long>>()

    init {
        backend.uploads = this
    }

    fun answer(chain: Interceptor.Chain): Response? {
        val request = chain.request()
        val path = request.url.encodedPath
        if (path.startsWith("/storage/")) return storage(chain, path)
        if (!path.startsWith("/api/v1/capture/recordings")) return null
        val body = request.body?.let { Json.parseToJsonElement(Buffer().also(it::writeTo).readUtf8()).jsonObject }
        val (status, text) = synchronized(this) { api(request.method, path, request.header("Idempotency-Key"), body) }
        return Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("test")
            .body(text.toResponseBody("application/json".toMediaType())).build()
    }

    private fun api(method: String, path: String, key: String?, body: JsonObject?): Pair<Int, String> {
        val recording = recordings.firstOrNull { it.id in path }
        return when (path.substringAfterLast('/')) {
            "recordings" -> if (method == "GET") {
                200 to """{"items":[${recordings.reversed().joinToString(",", transform = ::json)}],"next_cursor":null}"""
            } else {
                refusals.removeFirstOrNull()?.let { (status, details) ->
                    return status to """{"error":{"code":"HTTP_ERROR","message":"m","details":{$details}},"request_id":"r-1"}"""
                }
                val id = "00000000-0000-4000-9000-00000000000${recordings.size}"
                201 to json(Recording(id, body!!).also(recordings::add))
            }
            "discard" -> {
                if (offline) return 503 to "{}"
                discards += body!!["reason"]!!.jsonPrimitive.content
                if (recording!!.state !in setOf("CREATED", "UPLOADING", "CHECKSUM_MISMATCH", "DISCARDED_BY_USER")) {
                    return 409 to """{"error":{"code":"HTTP_ERROR","message":"m","details":{"code":"recording_not_discardable"}},"request_id":"r-2"}"""
                }
                recording.state = "DISCARDED_BY_USER"
                recording.pending.clear()
                200 to json(recording)
            }
            "events" -> {
                recording!!.events = body!!["events"]!!.jsonArray.size
                200 to """{"accepted":1,"duplicates":0,"last_seq":${recording.events}}"""
            }
            "upload-session" -> {
                val kind = body!!["kind"]!!.jsonPrimitive.content
                val id = sessions.getOrPut(key!!) { "$kind-${sessions.size}" }
                201 to """{"id":"$id","status":"created","expires_at":"2027-01-01T00:00:00.000Z","upload":{"protocol":"tus",
                    "endpoint":"https://auth.example.com/storage/v1/upload/resumable/sign","headers":{"x-signature":"token"},
                    "metadata":{"objectName":"$kind"},"chunk_size":$CHUNK}}"""
            }
            recording?.id -> detail(recording!!)
            else -> {
                val kind = body!!["upload_session_id"]!!.jsonPrimitive.content.substringBefore('-')
                recording!!.state = if (kind == "video") "UPLOADED" else "UPLOADING"
                if (checks) confirm(recording, kind)
                200 to json(recording)
            }
        }
    }

    /** A registration that the phone does not know of. */
    fun register(clientId: String) {
        recordings += Recording("00000000-0000-4000-9000-00000000000${recordings.size}", buildJsonObject { put("client_recording_id", clientId) })
    }

    fun confirm(recording: Recording, vararg kinds: String) {
        recording.pending -= kinds.toSet()
        recording.verified = recording.pending.isEmpty()
        if (recording.verified) recording.state = "SERVER_REGISTERED"
    }

    fun json(it: Recording) = """{"id":"${it.id}","client_recording_id":${it.body["client_recording_id"]},"task_id":"$taskId",
        "state":"${it.state}","sha256_verified":${it.verified},"pending_uploads":[${it.pending.joinToString(",") { name -> "\"$name\"" }}],
        "last_event_seq":${it.events}${extras(it)},"created_at":"2026-12-27T08:30:00.000Z"}"""

    private fun storage(chain: Interceptor.Chain, path: String): Response {
        val request = chain.request()
        val answer = Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("test").body("".toResponseBody())
        if (request.method == "POST") {
            val location = "$path/${files.size}"
            files[location] = request.header("Upload-Length")!!.toLong() to 0L
            return answer.code(201).header("Location", location).build()
        }
        val (length, before) = files.getValue(path)
        if (request.method == "HEAD") return answer.code(200).header("Upload-Offset", "$before").build()
        while (stalled && before > 0) {
            if (chain.call().isCanceled()) throw IOException("cancelled")
            Thread.sleep(10)
        }
        val taken = Buffer().also(request.body!!::writeTo).size
        check(before + taken <= length)
        files[path] = length to before + taken
        return answer.code(204).header("Upload-Offset", "${before + taken}").build()
    }

    private companion object {
        const val CHUNK = 1_000_000
    }
}
