package ai.egvox.capture.core.task

import kotlinx.serialization.json.JsonElement
import ai.egvox.capture.core.record.RecordingTerms
import ai.egvox.capture.core.model.WarningTimes
import ai.egvox.capture.core.model.LumaLimit
import ai.egvox.capture.core.prompt.PromptTerms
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
import org.junit.Assert.assertTrue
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

    @Test
    fun `the server can lower the largest video, and one from before the field does not name it`() {
        fun limited(bytes: Long) = fixture.bundle(changeBundle = { it + ("max_video_bytes" to JsonPrimitive(bytes)) })
        assertEquals(50_000_000, RecordingTerms.of(open(limited(50_000_000))).maxVideoBytes)
        assertEquals(1_900_000_000, RecordingTerms.of(open(fixture.bundle())).maxVideoBytes)
        assertEquals(1_900_000_000, open(limited(5_000_000_000)).maxVideoBytes)
        assertEquals("video size", refusal(limited(0)))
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

    /** Synthetic values, not recommendations (OD-C1). */
    @Test
    fun `picture checks are optional and need every value once they are on`() {
        val quality = """{"enabled":true,"evaluation_report_id":"$BUNDLE","sample_hz":5,"max_result_gap_ms":600,
            "too_dark":{"luma_max":20,"pixels_permille":500,"onset_ms":500,"clear_ms":300},"too_bright":null,
            "camera_unstable":{"speed_mrad_s":1000,"window_ms":200,"onset_ms":500,"clear_ms":300}}"""
        val sensing = fixture.profile + ("sensors" to Json.parseToJsonElement("""{"imu":true}"""))
        fun with(json: String, profile: Map<String, JsonElement> = sensing) =
            fixture.bundle(profile = JsonObject(profile + ("quality" to Json.parseToJsonElement(json))))
        val rules = RecordingTerms.of(open(with(quality))).quality!!
        assertEquals(LumaLimit(20, 500, WarningTimes(500, 300)), rules.tooDark)
        assertNull(rules.tooBright)
        assertEquals(1_000, rules.unstable!!.speedMradS)
        assertNull(open(fixture.bundle()).profile.quality)
        assertNull(open(with("null")).profile.quality)

        val unset = """{"owner_decision":"OD-C1","status":"unset"}"""
        val off = quality.replace("\"enabled\":true", "\"enabled\":false")
        assertNull(RecordingTerms.of(open(with(off.replace(":5,", ":$unset,").replace(":20,", ":$unset,")))).quality)
        for (json in listOf(
            quality.replace("\"sample_hz\":5", "\"sample_hz\":$unset"),
            quality.replace("\"luma_max\":20", "\"luma_max\":$unset"),
            quality.replace("\"luma_max\":20", "\"luma_max\":256"),
            quality.replace("\"window_ms\":200", "\"window_ms\":2001"),
            quality.replace("\"evaluation_report_id\":\"$BUNDLE\"", "\"evaluation_report_id\":null"),
            quality.replace("\"too_bright\":null,", ""),
        )) assertEquals("bundle format", refusal(with(json)))
        val still = sensing + ("sensors" to Json.parseToJsonElement("""{"imu":false}"""))
        assertEquals("bundle format", refusal(with(quality, still)))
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

    /** Synthetic cooldowns, not recommendations (OD-C1). */
    private fun withPrompts(guidance: String, change: (JsonObject) -> JsonObject = { it }, pin: String = CATALOG): String {
        val catalog = fixture.sign("prompt_catalog", change(fixture.example("prompt-catalog")))
        val reference = buildJsonObject {
            put("version_id", pin)
            put("sha256", catalog.getValue("sha256"))
        }
        return fixture.bundle(
            profile = fixture.profile + ("guidance" to Json.parseToJsonElement(guidance)),
            changeManifest = { it + ("prompt_catalog" to reference) },
            changeBundle = { it + ("prompt_catalog" to catalog) },
        )
    }

    private val guidance = """{"voice_enabled":true,"prompt_catalog_version_id":"$CATALOG","evaluation_report_id":"$BUNDLE",
        "prompts_in_audio_track":false,"global_cooldown_ms":1000,
        "cooldowns_ms":{"object_missing":5000,"hands_not_visible":4000,"too_dark":5000}}"""

    @Test
    fun `the signed catalog and the cooldowns of the profile make the prompts`() {
        val bundle = open(withPrompts(guidance))
        val terms = PromptTerms.of(bundle.profile, bundle.prompts)!!
        assertEquals(CATALOG, terms.catalogVersionId)
        assertEquals(4_000, terms.cooldownMs(terms.prompts.first { it.key == "show_both_hands" }))
        assertTrue(terms.voice)
        assertNull(PromptTerms.of(open(fixture.bundle()).profile, null))

        // Without the voice an undecided value switches the prompts off, not the recording. With the voice the profile is broken.
        val unset = """{"owner_decision":"OD-C1","status":"unset"}"""
        val silent = guidance.replace("\"voice_enabled\":true", "\"voice_enabled\":false")
        assertEquals(false, open(withPrompts(silent)).let { PromptTerms.of(it.profile, it.prompts) }?.voice)
        for (undecided in listOf(silent.replace(":1000", ":$unset"), silent.replace(":4000", ":$unset"))) {
            assertNull(open(withPrompts(undecided)).let { PromptTerms.of(it.profile, it.prompts) })
        }
        assertEquals("bundle format", refusal(withPrompts(guidance.replace(":1000", ":$unset"))))
    }

    @Test
    fun `a catalog that is not the one of the profile is refused`() {
        assertEquals("prompt catalog version", refusal(withPrompts(guidance.replace(CATALOG, BUNDLE))))
        assertEquals("prompt catalog version", refusal(withPrompts(guidance.replace(CATALOG, BUNDLE), pin = BUNDLE)))
        assertEquals("bundle format", refusal(withPrompts(guidance, { it + ("prompts" to JsonArray(emptyList())) })))
        assertEquals("prompt catalog missing", refusal(fixture.bundle(changeManifest = { it + ("prompt_catalog" to it.getValue("specification")) })))
    }

    private companion object {
        const val CATALOG = "00000000-0000-4000-8000-000000000002"
        const val BUNDLE = "00000000-0000-4000-8000-000000000020"
    }
}
