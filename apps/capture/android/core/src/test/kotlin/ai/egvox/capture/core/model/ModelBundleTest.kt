package ai.egvox.capture.core.model

import ai.egvox.capture.core.signing.ArtifactType
import ai.egvox.capture.core.signing.SignedArtifactException
import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.task.BundleFixture
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelBundleTest {
    private val vectors = vectors("model-bundle")
    private val verifier = SignedArtifactVerifier(BundleFixture.keys)
    private val document = verifier.open(vectors.getValue("envelope").jsonObject, ArtifactType.MODEL_BUNDLE_MANIFEST)

    private fun JsonObject.names(name: String) = getValue(name).jsonArray.map { it.jsonPrimitive.content }.toSet()

    @Test
    fun `altered envelopes of the shared vectors are refused`() {
        for (vector in vectors.getValue("rejected_envelopes").jsonArray.map { it.jsonObject }) {
            val refusal = assertThrows(SignedArtifactException::class.java) {
                verifier.open(vector.getValue("envelope").jsonObject, ArtifactType.MODEL_BUNDLE_MANIFEST)
            }
            assertEquals(vector.text("name"), vector.text("error"), refusal.error.wire)
        }
    }

    @Test
    fun `the model for a phone follows the shared vectors`() {
        val bundle = ModelBundle.parse(document)
        val cases = vectors.getValue("usable_models").jsonArray.map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val phone = case.getValue("device").jsonObject
            val device = ModelDevice(
                DetectionModel.Platform.valueOf(phone.text("platform").uppercase()), phone.getValue("os").jsonPrimitive.int,
                phone.getValue("runtimes").jsonObject.mapValues { it.value.jsonPrimitive.content }, phone.names("decoders"),
                phone.names("accelerators").map { Accelerator.valueOf(it.uppercase()) }.toSet(),
            )
            val usable = bundle.usable(DetectionModel.Role.OBJECTS, device, case.names("revoked"))
            val expected = case.getValue("expect").takeIf { it != JsonNull }?.jsonObject
            assertEquals(
                case.text("name"), expected?.let { it.text("model_version_id") to it.text("accelerator") },
                usable?.let { it.model.versionId to it.accelerator.name.lowercase() },
            )
        }
    }

    @Test
    fun `a manifest that breaks the contract is refused`() {
        val models = document.getValue("models").jsonArray.map { it.jsonObject }
        fun with(vararg changed: JsonObject) = JsonObject(document + ("models" to JsonArray(changed.toList())))
        fun file(name: String, value: JsonPrimitive): JsonObject {
            val file = models[0].getValue("files").jsonArray[0].jsonObject
            return JsonObject(models[0] + ("files" to JsonArray(listOf(JsonObject(file + (name to value))))))
        }
        val broken = listOf(
            with(models[0], models[0]),
            with(JsonObject(models[0] + ("extra" to JsonPrimitive(1)))),
            with(JsonObject(models[0] + ("role" to JsonPrimitive("faces")))),
            with(file("sha256", JsonPrimitive("../../outside"))),
            with(file("size_bytes", JsonPrimitive(ModelBundle.MAX_FILE_BYTES + 1))),
        )
        for (document in broken) assertThrows(SerializationException::class.java) { ModelBundle.parse(document) }
    }

    @Test
    fun `boxes leave out the padding of the model input`() {
        val model = ModelBundle.parse(document).models.first { it.platform == DetectionModel.Platform.ANDROID }
        // 1920 by 1080 in a square: the picture takes 56.25 % of the height, from 21.875 % on.
        val found = BoxesScoresV1.decode(
            floatArrayOf(0.25f, 0.21875f, 0.75f, 0.5f, 0f, 0f, 1f, 1f), floatArrayOf(0.9f, 0.1f), model, 1920, 1080,
        )
        assertEquals(listOf("target_component", "target_component"), found.map { it.key })
        val box = found[0].box
        listOf(0.25f to box.left, 0f to box.top, 0.75f to box.right, 0.5f to box.bottom)
            .forEach { (expected, actual) -> assertEquals(expected, actual, 1e-5f) }
        assertEquals(Box(0f, 0f, 1f, 1f), found[1].box)

        val stretched = model.copy(input = model.input.copy(resize = DetectionModel.Resize.STRETCH))
        assertEquals(Box(0.25f, 0.5f, 0.75f, 1f), BoxesScoresV1.decode(floatArrayOf(0.25f, 0.5f, 0.75f, 1f), floatArrayOf(0.9f), stretched, 1920, 1080)[0].box)
        assertThrows(IllegalArgumentException::class.java) { BoxesScoresV1.decode(FloatArray(8), FloatArray(3), model, 1920, 1080) }
    }
}
