package ai.egvox.capture.core.task

import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.task.BundleFixture.plus
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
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
}
