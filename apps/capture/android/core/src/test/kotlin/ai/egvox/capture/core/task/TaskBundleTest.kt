package ai.egvox.capture.core.task

import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.task.BundleFixture.plus
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class TaskBundleTest {
    private val fixture = BundleFixture

    private fun open(
        json: String,
        reservation: Reservation = fixture.reservation,
        deviceId: String = BundleFixture.DEVICE,
        verifier: TaskBundleVerifier = fixture.verifier,
        now: java.time.Instant = fixture.now,
    ) = verifier.open(json, reservation, deviceId, now)

    private fun refusal(json: String, attempt: (String) -> Unit = { open(it) }): String =
        assertThrows(BundleRefusedException::class.java) { attempt(json) }.reason

    @Test
    fun `a bundle for this reservation and phone opens`() {
        val bundle = open(fixture.bundle())
        assertEquals(fixture.reservation.id, bundle.reservationId)
        assertEquals(CaptureProfile.Audio.OFF, bundle.profile.video.audio)
        assertEquals(listOf(CaptureProfile.Codec.HEVC, CaptureProfile.Codec.H264), bundle.profile.video.codec)
    }

    @Test
    fun `without a pinned key every bundle is refused`() {
        val empty = TaskBundleVerifier(SignedArtifactVerifier(emptyMap()))
        assertEquals("key_not_trusted", refusal(fixture.bundle()) { open(it, verifier = empty) })
    }

    @Test
    fun `another phone, another reservation and an expired manifest are refused`() {
        val json = fixture.bundle()
        assertEquals("another phone", refusal(json) { open(it, deviceId = "other") })
        assertEquals("another reservation", refusal(json) { open(it, fixture.reservation.copy(id = "other")) })
        assertEquals("another task", refusal(json) { open(it, fixture.reservation.copy(taskId = "other")) })
        assertEquals("manifest expired", refusal(json) { open(it, now = fixture.now.plusSeconds(3600)) })
    }

    @Test
    fun `parts that do not match the signed manifest are refused`() {
        val otherProfile = fixture.sign("capture_profile", fixture.profile + ("version" to JsonPrimitive(2)))
        assertEquals("profile hash", refusal(fixture.bundle(changeBundle = { it + ("capture_profile" to otherProfile) })))

        val changedText = fixture.bundle(changeBundle = {
            it + ("specification" to it.getValue("specification").jsonObject + ("content" to JsonPrimitive("e30")))
        })
        assertEquals("document hash", refusal(changedText))

        val hiddenProcedure = fixture.bundle(changeManifest = { it + ("sop" to it.getValue("specification")) })
        assertEquals("procedure missing", refusal(hiddenProcedure))
        assertEquals("bundle format", refusal(fixture.bundle(changeBundle = { it + ("extra" to JsonNull) })))
        assertEquals("bundle format", refusal("not json"))
    }

    @Test
    fun `a correctly signed but undecided or unknown profile is refused`() {
        val undecidedAudio = fixture.example("capture-profile")
        assertEquals("bundle format", refusal(fixture.bundle(profile = undecidedAudio)))
        assertEquals("bundle format", refusal(fixture.bundle(profile = fixture.profile + ("new_rule" to JsonPrimitive(1)))))
        val noDuration = fixture.profile +
            ("video" to fixture.profile.getValue("video").jsonObject + ("max_duration_ms" to JsonPrimitive(1)))
        assertEquals("bundle format", refusal(fixture.bundle(profile = noDuration)))
        assertEquals("bundle format", refusal(fixture.bundle(profile = JsonObject(fixture.profile - "preflight"))))
    }

    private val detection = """{"enabled":true,"model_version_id":"$BUNDLE","evaluation_report_id":"$BUNDLE","sample_hz":5,
        "max_result_gap_ms":600,"required_objects":[{"key":"target_component","grace_ms":200,"missing_threshold_ms":500,
        "recovery_ms":300,"min_confidence_permille":600}],"hands":null}"""

    private fun profileWith(detection: String) = fixture.profile + ("detection" to Json.parseToJsonElement(detection))

    private fun withModels(change: (JsonObject) -> JsonObject = { it }): String {
        val envelope = Json.parseToJsonElement(File(System.getProperty("egvox.vectors"), "model-bundle.json").readText())
            .jsonObject.getValue("envelope").jsonObject
        val pin = buildJsonObject {
            put("version_id", BUNDLE)
            put("sha256", envelope.getValue("sha256"))
        }
        return fixture.bundle(
            profile = profileWith(detection),
            changeManifest = { it + ("models" to JsonArray(listOf(change(pin)))) },
            changeBundle = { it + ("models" to JsonArray(listOf(envelope))) },
        )
    }

    /** Synthetic values, not recommendations (OD-C1). */
    @Test
    fun `detection that is switched on needs every value`() {
        val rules = open(fixture.bundle(profile = profileWith(detection))).profile.detection.rules()!!
        assertEquals(600, rules.maxGapMs)
        assertEquals(500, rules.objects.single().thresholds.missingMs)
        assertNull(open(fixture.bundle()).profile.detection.rules())
        val unset = """{"owner_decision":"OD-C1","status":"unset"}"""
        val broken = listOf(
            detection.replace("\"max_result_gap_ms\":600,", ""),
            detection.replace("\"sample_hz\":5", "\"sample_hz\":$unset"),
            detection.replace("\"grace_ms\":200", "\"grace_ms\":501"),
            detection.replace("\"evaluation_report_id\":\"$BUNDLE\"", "\"evaluation_report_id\":null"),
        )
        for (json in broken) assertEquals("bundle format", refusal(fixture.bundle(profile = profileWith(json))))
        open(fixture.bundle(profile = profileWith(broken[1].replace("\"enabled\":true", "\"enabled\":false"))))
    }

    @Test
    fun `hands can be required while detection is off or on`() {
        val hands = """{"min_hands":2,"min_confidence_permille":500,"edge_margin_permille":20,"near_edge_margin_permille":60,
            "visible":{"grace_ms":200,"missing_threshold_ms":500,"recovery_ms":300},
            "framed":{"grace_ms":200,"missing_threshold_ms":500,"recovery_ms":300}}"""
        val required = detection.replace("\"hands\":null", "\"hands\":$hands")
        assertEquals(2, open(fixture.bundle(profile = profileWith(required))).profile.detection.rules()?.hands?.minHands)
        open(fixture.bundle(profile = profileWith(required.replace("\"enabled\":true", "\"enabled\":false"))))
        val impossible = required.replace("\"near_edge_margin_permille\":60", "\"near_edge_margin_permille\":20")
        assertEquals("bundle format", refusal(fixture.bundle(profile = profileWith(impossible))))
    }

    @Test
    fun `a model bundle that is not the pinned one switches detection off and nothing else`() {
        assertEquals(BUNDLE, open(withModels()).models?.versionId)
        assertNull(open(withModels { it + ("sha256" to JsonPrimitive("0".repeat(64))) }).models)
        assertNull(open(withModels { it + ("version_id" to JsonPrimitive(BundleFixture.DEVICE)) }).models)
        assertNull(open(fixture.bundle(profile = profileWith(detection))).models)
    }

    private companion object {
        const val BUNDLE = "00000000-0000-4000-8000-000000000020"
    }
}
