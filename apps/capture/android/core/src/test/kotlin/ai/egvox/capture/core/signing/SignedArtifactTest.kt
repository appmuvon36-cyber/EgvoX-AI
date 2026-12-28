package ai.egvox.capture.core.signing

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.File

/** Runs the vectors that the server, Android and iOS share. */
class SignedArtifactTest {
    private val vectors = Json.parseToJsonElement(File(System.getProperty("egvox.signingVectors")).readText()).jsonObject
    private val verifier = SignedArtifactVerifier(
        mapOf(vectors.text("test_public_key_id") to vectors.text("test_public_key_hex").hexToByteArray()),
    )

    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.content
    private fun list(name: String): List<JsonObject> =
        vectors.getValue(name).jsonArray.map { it.jsonObject }.also { check(it.isNotEmpty()) }

    @Test
    fun `canonical bytes and hashes match the shared vectors`() {
        for (case in list("canonical_json")) {
            val bytes = CanonicalJson.encode(case.getValue("input"))
            assertEquals(case.text("name"), case.text("canonical"), bytes.decodeToString())
            assertEquals(case.text("name"), case.text("sha256"), sha256Hex(bytes))
            assertEquals(case.text("name"), case.getValue("input"), CanonicalJson.parse(bytes))
        }
    }

    @Test
    fun `every non-canonical text is refused`() {
        for (case in list("rejected_json")) {
            assertThrows(case.text("name"), NotCanonicalException::class.java) {
                CanonicalJson.parse(case.text("text").toByteArray())
            }
        }
    }

    @Test
    fun `limits outside the vectors are enforced`() {
        fun nested(levels: Int): JsonElement = (2..levels).fold(JsonArray(emptyList())) { inner, _ -> JsonArray(listOf(inner)) }
        assertEquals(nested(16), CanonicalJson.parse(CanonicalJson.encode(nested(16))))
        val refused = listOf(
            "[".repeat(17) + "]".repeat(17),
            "\uFEFF{}",
            "[-0]",
            "[nul]",
            "[1] ",
            "",
        ).map { it.toByteArray() } + listOf(
            byteArrayOf(0x22, 0xC3.toByte(), 0x22),
            ("\"" + "a".repeat(CanonicalJson.MAX_BYTES) + "\"").toByteArray(),
        )
        refused.forEachIndexed { index, bytes ->
            assertThrows("case $index", NotCanonicalException::class.java) { CanonicalJson.parse(bytes) }
        }
    }

    @Test
    fun `every shared envelope opens`() {
        for (envelope in list("envelopes")) {
            val type = ArtifactType.entries.single { it.wire == envelope.text("artifact_type") }
            assertEquals(type.wire, verifier.open(envelope, type).text("artifact_type"))
        }
        // Model bundles have vectors of their own.
        assertEquals(ArtifactType.entries.size - 1, list("envelopes").size)
    }

    @Test
    fun `every rejected envelope is refused for the contract reason`() {
        for (case in list("rejected_envelopes")) {
            val type = ArtifactType.entries.single { it.wire == case.text("expected_type") }
            val error = assertThrows(case.text("name"), SignedArtifactException::class.java) {
                verifier.open(case.getValue("envelope").jsonObject, type)
            }
            assertEquals(case.text("name"), case.text("error"), error.error.wire)
        }
    }

    @Test
    fun `no pinned key, a short signature and non-text fields all fail closed`() {
        val good = list("envelopes").first()
        val type = ArtifactType.entries.single { it.wire == good.text("artifact_type") }
        fun reason(candidate: SignedArtifactVerifier, changes: Map<String, JsonElement> = emptyMap()) =
            assertThrows(SignedArtifactException::class.java) { candidate.open(JsonObject(good + changes), type) }.error

        assertEquals(SignatureError.KEY_NOT_TRUSTED, reason(SignedArtifactVerifier(emptyMap())))
        assertEquals(SignatureError.SIGNATURE_INVALID, reason(verifier, mapOf("signature" to JsonPrimitive("AAAA"))))
        assertEquals(SignatureError.ENVELOPE_INVALID, reason(verifier, mapOf("payload" to JsonPrimitive(""))))
        assertEquals(SignatureError.ENVELOPE_INVALID, reason(verifier, mapOf("key_id" to JsonPrimitive(1))))
    }
}
