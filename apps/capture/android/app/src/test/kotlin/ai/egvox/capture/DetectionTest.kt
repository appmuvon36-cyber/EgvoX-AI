package ai.egvox.capture

import ai.egvox.capture.core.auth.AuthState
import ai.egvox.capture.core.record.CaptureSettings
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.signing.sha256Hex
import ai.egvox.capture.core.task.BundleFixture
import ai.egvox.capture.core.task.BundleFixture.plus
import ai.egvox.capture.core.task.PhoneReadings.Network
import ai.egvox.capture.core.task.Task
import ai.egvox.capture.core.task.TaskBundle
import android.app.Application
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** A signed bundle from the task to the terms of a recording. Synthetic model and thresholds (OD-C1). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
class DetectionTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val backend = FakeBackend()
        private val platform = FakePlatform()
    private val container = testContainer(backend, platform, scope)
    private val content = "synthetic model ".repeat(1_000)
    private val file = "GET /api/v1/capture/model-files/${sha256Hex(content.toByteArray())}"

    init {
        FakeTasks(backend)
        platform.modelDevice = platform.modelDevice.copy(runtimes = mapOf("litert" to "1.0"))
        backend.replies["GET /api/v1/capture/model-revocations"] = revoked()
        backend.replies[file] = 200 to """{"sha256":"${sha256Hex(content.toByteArray())}","size_bytes":${content.length},
            "url":"https://auth.example.com$STORED","expires_at":"2027-01-01T00:05:00.000Z"}"""
        backend.replies["GET $STORED"] = 200 to content
    }

    @After fun stop() = scope.cancel()

    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(60_000) { block() } }

    private fun revoked(vararg ids: String) =
        200 to """{"checked_at":"2027-01-01T00:00:00.000Z","revoked":[${ids.joinToString(",") { "\"$it\"" }}]}"""

    private suspend fun open(): AccountScope {
        container.start()
        container.sessions.state.first { it is AuthState.SignedOut }
        container.sessions.signIn("user-a@example.com", "password")
        return container.account.first { it != null }!!.also { it.recorder.state.first { state -> state.loaded } }
    }

    private fun bundle(network: String = "wifi_only"): TaskBundle {
        val example = BundleFixture.example("model-bundle-manifest").toString()
            .replace("c".repeat(64), sha256Hex(content.toByteArray())).replace("\"size_bytes\":1000", "\"size_bytes\":${content.length}")
        val envelope = BundleFixture.sign("model_bundle_manifest", Json.parseToJsonElement(example).jsonObject)
        val pin = buildJsonObject {
            put("version_id", BUNDLE)
            put("sha256", envelope.getValue("sha256"))
        }
        val detection = """{"enabled":true,"model_version_id":"$BUNDLE","evaluation_report_id":"$BUNDLE","sample_hz":5,
            "max_result_gap_ms":600,"required_objects":[{"key":"target_component","grace_ms":200,"missing_threshold_ms":500,
            "recovery_ms":300,"min_confidence_permille":600}],"hands":null}"""
        val upload = BundleFixture.profile.getValue("upload").jsonObject + ("network" to Json.parseToJsonElement("\"$network\""))
        val json = BundleFixture.bundle(
            profile = BundleFixture.profile + ("detection" to Json.parseToJsonElement(detection)) + ("upload" to upload),
            from = Instant.now(),
            changeManifest = { it + ("models" to JsonArray(listOf(pin))) },
            changeBundle = { it + ("models" to JsonArray(listOf(envelope))) },
        )
        return BundleFixture.verifier.open(json, BundleFixture.reservation, BundleFixture.DEVICE, Instant.now())
    }

    private val task: Task by lazy {
        Json { ignoreUnknownKeys = true }
            .decodeFromString(Task.serializer(), backend.dynamic.getValue("GET /api/v1/capture/tasks/${FakeTasks.ID}")().second)
    }

    @Test
    fun `the model of a task is fetched and the recording names it`() = test {
        val account = open()
        val bundle = bundle()
        account.detection.prepare(bundle, task)
        val ready = account.detection.ready.first { it != null }!!
        assertEquals(bundle.reservationId, ready.reservationId)
        assertEquals(MODEL, ready.terms.objectModel?.versionId)
        assertEquals("Test object", ready.terms.labels.getValue("target_component").en)
        // Everything is on the phone now.
        backend.replies -= file
        account.detection.prepare(bundle, task)
        account.detection.ready.first { it != null }
        backend.replies["GET /api/v1/capture/model-revocations"] = revoked(MODEL)
        account.detection.prepare(bundle, task)
        until { platform.modelRoot.walk().none { it.name == sha256Hex(content.toByteArray()) } }
        assertNull(account.detection.ready.value)
    }

    @Test
    fun `without a runtime nothing is downloaded`() = test {
        platform.modelDevice = platform.modelDevice.copy(runtimes = emptyMap())
        val account = open()
        account.detection.prepare(bundle(), task)
        delay(500)
        assertNull(account.detection.ready.value)
        assertFalse(file in backend.requests)
    }

    @Test
    fun `mobile data is used only where the profile and the person allow it`() = test {
        platform.phone = platform.phone.copy(network = Network.CELLULAR)
        platform.uploadOverMobile = true
        val account = open()
        account.detection.prepare(bundle(), task)
        delay(500)
        assertFalse(file in backend.requests)
        account.detection.prepare(bundle("any_with_consent"), task)
        account.detection.ready.first { it != null }
        assertTrue(file in backend.requests)
    }

    @Test
    fun `a model that a running recording uses is not deleted under it`() = test {
        val account = open()
        val bundle = bundle()
        account.detection.prepare(bundle, task)
        val terms = RecordingTerms.of(bundle, account.detection.ready.first { it != null }!!.terms)
        val settings = CaptureSettings(1920, 1080, 30, "h264", false, true, 1, true)
        account.recorder.openCamera(settings)
        account.recorder.start(terms, settings)
        until { platform.camera.segment != null }
        platform.camera.segment!!.listener.started(platform.clock.elapsedUs())
        account.recorder.state.first { it.guidance != null }
        backend.replies["GET /api/v1/capture/model-revocations"] = revoked(MODEL)
        val before = backend.requests.count { it.endsWith("model-revocations") }
        account.detection.sync()
        until { backend.requests.count { it.endsWith("model-revocations") } > before }
        delay(200)
        assertTrue(platform.modelRoot.walk().any { it.name == sha256Hex(content.toByteArray()) })
    }

    private suspend fun until(condition: () -> Boolean) {
        while (!condition()) delay(10)
    }

    private companion object {
        const val BUNDLE = "00000000-0000-4000-8000-000000000020"
        const val MODEL = "00000000-0000-4000-8000-000000000021"
        const val STORED = "/storage/v1/object/sign/models/test"
    }
}
