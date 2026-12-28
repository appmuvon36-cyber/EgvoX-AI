package ai.egvox.capture.core.upload

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.crypto.StagedFile
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.json
import ai.egvox.capture.core.net.ApiException
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.EventContent
import ai.egvox.capture.core.record.Clock
import ai.egvox.capture.core.record.RecordingLog
import ai.egvox.capture.core.record.RecordingState
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.record.StagedResult
import ai.egvox.capture.core.record.Upload
import ai.egvox.capture.core.record.UploadKind
import ai.egvox.capture.core.record.UploadProblem
import ai.egvox.capture.core.signing.sha256Hex
import java.io.File
import java.nio.ByteBuffer
import java.time.Instant
import java.util.concurrent.CopyOnWriteArrayList
import javax.crypto.spec.SecretKeySpec
import kotlin.random.Random
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest
import mockwebserver3.SocketEffect
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The whole hand-over against an API and a storage that behave as the contract and TUS 1.0 say. */
class RecordingUploaderTest {
    @get:Rule val fixture = ApiFixture()
    @get:Rule val folder = TemporaryFolder()

    private val key = SecretKeySpec(ByteArray(32) { 7 }, "AES")
    private val content = mapOf(UploadKind.VIDEO to Random(1).nextBytes(250_000), UploadKind.SIDECAR to Random(2).nextBytes(3_000))
    private val server by lazy { FakeServer(fixture.server.url("/").toString().trimEnd('/')) }
    private val progress = CopyOnWriteArrayList<Long>()

    private val uploader by lazy {
        val registrar = DeviceRegistrar(DeviceApi(fixture.api)) {
            DeviceInput("i", "android", "m", "16", "0.1.0", DeviceCapabilities(emptyList(), false, emptyList()))
        }
        RecordingUploader(
            RecordingApi(fixture.api, DeviceSession(registrar)),
            TusClient(OkHttpClient(), fixture.server.url("/")),
        ) { _, kind -> StagedFile.Reader(file(kind), key) }
    }

    private var log = RecordingLog(
        "00000000-0000-4000-8000-000000000001",
        RecordingTerms("task", "res", "profile", "spec", true, 1, 2),
        CaptureSettings(1920, 1080, 30, "h264", false, true, 1, true),
        RecordingState.PREFLIGHT_PASSED,
    ).begin(0, CLOCK).record(EventContent.StorageLow(5), CLOCK).finish(1_000, CLOCK).to(RecordingState.STAGED_ENCRYPTED).copy(
        result = StagedResult(
            1_000, 1920, 1080, 30_000, "h264",
            sha256Hex(content.getValue(UploadKind.VIDEO)), 250_000, sha256Hex(content.getValue(UploadKind.SIDECAR)), 3_000,
        ),
    ).send("res")

    private fun file(kind: UploadKind) = File(folder.root, kind.wire)

    @Before
    fun stage() {
        for ((kind, bytes) in content) StagedFile.Writer(file(kind).outputStream(), key).use { it.write(ByteBuffer.wrap(bytes)) }
        fixture.server.dispatcher = server
        runBlocking { fixture.sessions.restore() }
    }

    private fun run(): RecordingUploader.Outcome = runBlocking {
        uploader.run(log, { change -> change(log.upload!!).also { log = log.copy(upload = it) } }, { progress += it })
    }

    @Test
    fun `a recording is registered, its events and both files arrive, and the server confirms`() {
        assertEquals(RecordingUploader.Outcome.Waiting, run())
        assertEquals(3, server.events)
        assertArrayEquals(content.getValue(UploadKind.VIDEO), server.stored("video"))
        assertArrayEquals(content.getValue(UploadKind.SIDECAR), server.stored("sidecar"))
        assertEquals(253_000L, progress.last())
        assertEquals(progress.sorted(), progress.toList())
        assertEquals("res", server.registered!!["reservation_id"]!!.jsonPrimitive.content)
        assertEquals("landscape", server.registered!!["orientation"]!!.jsonPrimitive.content)

        server.verified = true
        assertEquals(RecordingUploader.Outcome.Confirmed, runBlocking { uploader.check(log) })
        val before = server.requests.size
        assertEquals(RecordingUploader.Outcome.Confirmed, run())
        assertEquals("Nothing is sent twice", listOf("GET /api/v1/capture/recordings"), server.requests.drop(before))
    }

    @Test
    fun `a dropped connection continues from what the storage has`() {
        server.dropAfterChunks = 2
        assertThrows(ApiException.Offline::class.java) { run() }
        val sent = server.stored("video")!!.size
        assertEquals(CHUNK * 1, sent)
        assertEquals(sent.toLong(), log.upload!!.files.getValue(UploadKind.VIDEO).sent)
        server.dropAfterChunks = null
        run()
        assertArrayEquals(content.getValue(UploadKind.VIDEO), server.stored("video"))
        assertEquals("One session for each file", 2, server.sessions.size)
        assertEquals(1, server.requests.count { it == "POST /api/v1/capture/recordings" })
    }

    @Test
    fun `an upload the storage has forgotten starts over in a new session`() {
        server.dropAfterChunks = 2
        assertThrows(ApiException.Offline::class.java) { run() }
        val key = log.upload!!.files.getValue(UploadKind.VIDEO).sessionKey
        server.dropAfterChunks = null
        server.files.clear()
        run()
        assertNotEquals(key, log.upload!!.files.getValue(UploadKind.VIDEO).sessionKey)
        assertArrayEquals(content.getValue(UploadKind.VIDEO), server.stored("video"))
    }

    @Test
    fun `an expired session is replaced`() {
        server.replies["complete"] = 410 to refusal("upload_session_expired")
        run()
        assertArrayEquals(content.getValue(UploadKind.VIDEO), server.stored("video"))
        assertEquals(3, server.sessions.size)
    }

    @Test
    fun `a refusal carries its reasons, changes nothing and can be repeated for a new reservation`() {
        server.replies["recordings"] = 403 to refusal("task_not_eligible", """"reasons":["window_not_open"]""")
        val problem = (run() as RecordingUploader.Outcome.Refused).problem
        assertEquals("task_not_eligible", problem.code)
        assertEquals(listOf("window_not_open"), problem.reasons)
        assertNull(log.upload!!.recordingId)

        log = log.to(RecordingState.UPLOAD_FAILED).copy(upload = log.upload!!.copy(problem = problem))
        assertTrue(log.canDiscard)
        val before = log.upload!!.registerKey
        assertEquals("The same command keeps its key", before, log.retry("res").upload!!.registerKey)
        log = log.retry("new")
        assertNotEquals(before, log.upload!!.registerKey)
        assertNull(log.upload!!.problem)
        assertEquals(RecordingUploader.Outcome.Waiting, run())
        assertEquals("new", server.registered!!["reservation_id"]!!.jsonPrimitive.content)
        assertFalse(log.to(RecordingState.UPLOAD_FAILED).canDiscard)
    }

    @Test
    fun `a recording that the server ended can be thrown away and is not sent again`() {
        run()
        log = log.to(RecordingState.UPLOADING).to(RecordingState.UPLOADED)
        assertFalse(log.canDiscard)
        for (state in listOf("REJECTED", "POLICY_BLOCKED", "PROCESSING_FAILED", "DISCARDED_BY_USER")) {
            server.state = state
            val problem = (runBlocking { uploader.check(log) } as RecordingUploader.Outcome.Refused).problem
            assertEquals(UploadProblem.ENDED, problem.code)
            assertTrue(log.to(RecordingState.UPLOAD_FAILED).let { it.copy(upload = it.upload!!.copy(problem = problem)) }.canDiscard)
        }
    }

    @Test
    fun `only a refusal that may pass can be tried again`() {
        fun failed(code: String?, recordingId: String? = null) = log.to(RecordingState.UPLOAD_FAILED).let {
            it.copy(upload = it.upload!!.copy(recordingId = recordingId, problem = UploadProblem(code)))
        }
        for (code in listOf("reservation_expired", "task_expired", UploadProblem.ENDED, UploadProblem.FILE_DAMAGED)) {
            assertFalse(code, failed(code).canRetry)
        }
        assertTrue(failed("task_not_eligible").canRetry)
        assertTrue(failed(null, "rec").canRetry)
        assertTrue(failed(UploadProblem.FILE_DAMAGED).canDiscard)
        assertTrue(failed(UploadProblem.FILE_DAMAGED, "rec").canGiveUp)
        assertTrue(failed(UploadProblem.REGISTERED).canGiveUp)
    }

    @Test
    fun `a busy server is tried again later, not reported as a refusal`() {
        server.replies["recordings"] = 503 to refusal("HTTP_ERROR")
        assertThrows(ApiException.Rejected::class.java) { run() }
        assertNull(log.upload!!.problem)
    }

    @Test
    fun `events continue where the server stopped`() {
        server.replies["events"] = 409 to refusal("event_sequence_conflict", """"last_seq":1""")
        server.events = 1
        server.reported = 0
        run()
        assertEquals(3, server.events)
        assertEquals(3, log.upload!!.lastEventSeq)
    }

    @Test
    fun `a damaged arrival is sent again only when the person says so`() {
        server.replies["complete"] = 422 to refusal("checksum_mismatch")
        val mismatch = run() as RecordingUploader.Outcome.Mismatch
        assertEquals(setOf(UploadKind.SIDECAR), mismatch.files)
        val before = log.upload!!.files
        log = log.to(RecordingState.UPLOADING).mismatch(mismatch.files)
        assertEquals(RecordingState.CHECKSUM_MISMATCH, log.state)
        assertNotEquals(before[UploadKind.SIDECAR], log.upload!!.files[UploadKind.SIDECAR])
        log = log.retry(null)
        assertEquals(RecordingUploader.Outcome.Waiting, run())
    }

    @Test
    fun `an altered file on the phone is never sent as if it were whole`() {
        val video = file(UploadKind.VIDEO)
        video.writeBytes(video.readBytes().also { it[100] = (it[100] + 1).toByte() })
        assertEquals(UploadProblem.FILE_DAMAGED, (run() as RecordingUploader.Outcome.Refused).problem.code)
    }

    @Test
    fun `files go to the storage of the project only`() {
        server.endpoint = "https://storage.example.invalid/upload"
        assertThrows(ApiException.MalformedResponse::class.java) { run() }
        val tus = TusClient(OkHttpClient(), "https://abc.supabase.co/".toHttpUrl())
        val headers = mapOf("x-signature" to "t")
        for (other in listOf("https://xyz.storage.supabase.co/a", "http://abc.supabase.co/a", "https://abc.supabase.co.invalid/a")) {
            assertThrows(ApiException.MalformedResponse::class.java) {
                runBlocking { tus.create(UploadTarget("tus", other, headers, emptyMap(), CHUNK), 1) }
            }
        }
    }

    private class FakeServer(private val origin: String) : Dispatcher() {
        class Stored(val length: Int, val kind: String, var bytes: ByteArray = ByteArray(0))

        var endpoint = "$origin/storage/v1/upload/resumable/sign"
        val replies = mutableMapOf<String, Pair<Int, String>>()
        val requests = CopyOnWriteArrayList<String>()
        val sessions = linkedMapOf<String, String>()
        val files = linkedMapOf<String, Stored>()
        var registered: JsonObject? = null
        var events = 0
        var reported: Int? = null
        var verified = false
        var state = "UPLOADED"
        var dropAfterChunks: Int? = null

        fun stored(kind: String) = files.values.lastOrNull { it.kind == kind }?.bytes

        private fun recording() = """{"id":"rec","client_recording_id":"c","task_id":"task","state":"$state","sha256_verified":$verified,
            "pending_uploads":[],"last_event_seq":${reported ?: events},"created_at":"2027-01-01T00:00:00.000Z"}"""

        @Synchronized
        override fun dispatch(request: RecordedRequest): MockResponse {
            val path = request.url.encodedPath
            requests += "${request.method} $path"
            if (path.startsWith("/storage")) return storage(request, path)
            replies.remove(path.substringAfterLast('/'))?.takeIf { request.method == "POST" }?.let { return json(it.first, it.second) }
            val body = request.body?.utf8()?.takeIf { it.isNotEmpty() }?.let { Json.parseToJsonElement(it).jsonObject }
            return when (path.substringAfterLast('/')) {
                "devices" -> json(200, """{"id":"d1","install_id":"i","model":"m","last_seen_at":"x"}""")
                "recordings" -> {
                    if (request.method == "GET") return json(200, """{"items":[${recording()}],"next_cursor":null}""")
                    registered = body
                    json(201, recording())
                }
                "events" -> {
                    val list = body!!["events"]!!.jsonArray.map { it.jsonObject["seq"]!!.jsonPrimitive.content.toInt() }
                    assertEquals(events + 1, list.first())
                    events = list.last()
                    json(200, """{"accepted":${list.size},"duplicates":0,"last_seq":$events}""")
                }
                "upload-session" -> {
                    val kind = body!!["kind"]!!.jsonPrimitive.content
                    val id = sessions.getOrPut(request.headers["Idempotency-Key"]!!) { "$kind-${sessions.size}" }
                    json(
                        201,
                        """{"id":"$id","status":"created","expires_at":"2027-01-01T00:00:00.000Z","upload":{"protocol":"tus",
                            "endpoint":"$endpoint","headers":{"x-signature":"token"},"metadata":{"objectName":"$kind"},"chunk_size":$CHUNK}}""",
                    )
                }
                "complete" -> json(200, recording())
                else -> error("Unexpected $path")
            }
        }

        private fun storage(request: RecordedRequest, path: String): MockResponse {
            assertEquals("1.0.0", request.headers["Tus-Resumable"])
            assertEquals("token", request.headers["x-signature"])
            if (request.method == "POST") {
                val kind = String(java.util.Base64.getDecoder().decode(request.headers["Upload-Metadata"]!!.substringAfter(' ')))
                val location = "/storage/v1/upload/resumable/sign/${files.size}-${requests.size}"
                files[location] = Stored(request.headers["Upload-Length"]!!.toInt(), kind)
                return MockResponse.Builder().code(201).addHeader("Location", location).build()
            }
            val file = files[path] ?: return MockResponse.Builder().code(404).build()
            if (request.method == "PATCH") {
                dropAfterChunks?.let {
                    if (it == 0) return MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build()
                    dropAfterChunks = it - 1
                }
                if (request.headers["Upload-Offset"] != "${file.bytes.size}") return MockResponse.Builder().code(409).build()
                file.bytes += request.body!!.toByteArray()
                assertTrue(file.bytes.size <= file.length)
            }
            return MockResponse.Builder().code(if (request.method == "HEAD") 200 else 204)
                .addHeader("Upload-Offset", "${file.bytes.size}").build()
        }
    }

    private companion object {
        const val CHUNK = 100_000
        val CLOCK = object : Clock {
            override fun elapsedUs() = 1_000_000L
            override fun bootCount() = 1
            override fun now(): Instant = Instant.parse("2027-01-01T00:00:00Z")
        }

        fun refusal(code: String, details: String = "") =
            """{"error":{"code":"HTTP_ERROR","message":"m","details":{"code":"$code"${if (details.isEmpty()) "" else ",$details"}}},"request_id":"r"}"""
    }
}
