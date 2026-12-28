package ai.egvox.capture.core.model

import ai.egvox.capture.core.ApiFixture
import ai.egvox.capture.core.device.DeviceApi
import ai.egvox.capture.core.device.DeviceCapabilities
import ai.egvox.capture.core.device.DeviceInput
import ai.egvox.capture.core.device.DeviceRegistrar
import ai.egvox.capture.core.device.DeviceSession
import ai.egvox.capture.core.json
import ai.egvox.capture.core.signing.sha256Hex
import ai.egvox.capture.core.testConfig
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ModelsTest {
    @get:Rule val fixture = ApiFixture()
    @get:Rule val folder = TemporaryFolder()

    private val content = ByteArray(200_000) { (it % 251).toByte() }
    private val file = ModelFile("main", "tflite", sha256Hex(content), content.size.toLong())
    private val model = DetectionModel(
        "m1", DetectionModel.Role.OBJECTS, DetectionModel.Platform.ANDROID,
        DetectionModel.Runtime("litert", "1.0", 29, listOf(Accelerator.CPU)), listOf(file),
        DetectionModel.Input(320, 320, "float32", "nhwc", "rgb", DetectionModel.Resize.LETTERBOX, 0, listOf(0, 0, 0), listOf(1, 1, 1)),
        BoxesScoresV1.NAME, listOf(DetectionModel.ModelClass(0, "target_component")), "e1",
    )
    private val bundle = ModelBundle("1.0", "model_bundle_manifest", "b1", "test-bundle", 1, listOf(model))
    private val phone = ModelDevice(
        DetectionModel.Platform.ANDROID, 34, mapOf("litert" to "1.4"), setOf(BoxesScoresV1.NAME), setOf(Accelerator.CPU),
    )

    private val root get() = File(folder.root, "models")
    private val stored get() = File(root, file.sha256)
    private lateinit var store: ModelStore
    private lateinit var models: Models

    private val device by lazy {
        fixture.deviceId = "d1"
        DeviceSession(DeviceRegistrar(DeviceApi(fixture.api)) { DeviceInput("i", "android", "m", "16", "1", DeviceCapabilities(emptyList(), false, emptyList())) })
    }

    @Volatile private var revoked: String? = "[]"
    @Volatile private var served = content
    @Volatile private var refusals = 0
    @Volatile private var storage: String? = null
    private val paths = CopyOnWriteArrayList<String>()

    @Before
    fun serve() {
        fixture.server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.url.encodedPath
                paths += path
                return when {
                    path.endsWith("/capture/model-revocations") -> revoked?.let {
                        json(200, """{"checked_at":"2027-01-01T00:00:00.000Z","revoked":$it}""")
                    } ?: json(503, "{}")
                    "/capture/model-files/" in path -> json(
                        200,
                        """{"sha256":"${file.sha256}","size_bytes":${file.bytes},"url":"${storage ?: fixture.server.url("/file")}",
                            "expires_at":"2027-01-01T00:05:00.000Z"}""",
                    )
                    path.endsWith("/capture/devices") -> json(200, """{"id":"d1","install_id":"i","model":"m","last_seen_at":"2027-01-01T00:00:00.000Z","revoked_at":null}""")
                    path == "/file" && refusals > 0 -> json(403, "{}").also { refusals-- }
                    path == "/file" -> {
                        assertNull("no token goes to the storage", request.headers["Authorization"])
                        MockResponse.Builder().body(Buffer().write(served)).build()
                    }
                    else -> json(404, "{}")
                }
            }
        }
        runBlocking { fixture.sessions.restore() }
        open()
    }

    private fun open() {
        store = ModelStore(root)
        models = Models(fixture.api, device, OkHttpClient(), testConfig(fixture.server).supabaseUrl, store, phone)
    }

    private suspend fun prepare(mayDownload: () -> Boolean = { true }) =
        models.prepare(bundle, DetectionModel.Role.OBJECTS, mayDownload)

    @Test
    fun `a model is fetched once, checked and used again without a network`() = runTest {
        assertNull("nothing is used before the first list", prepare())
        models.sync(emptySet())
        assertNull("the network may not be used", prepare { false })
        assertFalse("/file" in paths)
        assertEquals(UsableModel(model, Accelerator.CPU), prepare())
        assertTrue(stored.readBytes().contentEquals(content))
        open()
        assertNotNull(prepare { false })
        assertEquals(1, paths.count { it == "/file" })

        stored.writeBytes(ByteArray(content.size))
        assertNull("a damaged file is not loaded", prepare { false })
        assertFalse(stored.exists())
    }

    @Test
    fun `a wrong or too long file and a foreign address leave nothing behind`() = runTest {
        models.sync(emptySet())
        served = ByteArray(content.size)
        assertNull(prepare())
        served = content + 1
        assertNull(prepare())
        served = content.copyOf(1_000)
        assertNull(prepare())
        storage = "https://files.example.com/file"
        val before = paths.count { it == "/file" }
        assertNull(prepare())
        assertEquals(before, paths.count { it == "/file" })
        assertEquals(listOf("index.json"), root.list()!!.toList())
    }

    @Test
    fun `an address that has ended is asked for once more`() = runTest {
        models.sync(emptySet())
        refusals = 1
        assertNotNull(prepare())
        stored.delete()
        refusals = 2
        assertNull(prepare())
    }

    @Test
    fun `a revoked model is deleted at the next sync, except while a recording uses it`() = runTest {
        models.sync(emptySet())
        prepare()
        revoked = """["m1"]"""
        models.sync(inUse = setOf("m1"))
        assertTrue(stored.exists())
        assertNull("no new recording gets it", prepare())
        models.sync(emptySet())
        assertFalse(stored.exists())

        // Neither a failed call nor a restart brings it back.
        revoked = null
        models.sync(emptySet())
        open()
        assertNull(prepare())
        revoked = "[]"
        models.sync(emptySet())
        assertNotNull(prepare())
    }

    @Test
    fun `a file that a second bundle still needs stays, and an unreadable list stops everything`() = runTest {
        models.sync(emptySet())
        prepare()
        val next = bundle.copy(versionId = "b2", models = listOf(model.copy(versionId = "m2")))
        assertNotNull(models.prepare(next, DetectionModel.Role.OBJECTS) { false })
        revoked = """["b1"]"""
        models.sync(emptySet())
        assertTrue(stored.exists())
        assertNull(prepare())

        File(root, "index.json").writeText("{")
        open()
        assertNull(models.prepare(next, DetectionModel.Role.OBJECTS) { true })
    }

    @Test
    fun `a model revoked during its download is not used`() = runTest {
        models.sync(emptySet())
        var asked = 0
        assertNull(prepare { if (++asked == 2) store.replaceRevoked(setOf("m1")); true })
    }
}
