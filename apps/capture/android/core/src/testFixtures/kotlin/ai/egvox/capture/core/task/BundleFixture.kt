package ai.egvox.capture.core.task

import ai.egvox.capture.core.signing.CanonicalJson
import ai.egvox.capture.core.signing.SignedArtifactVerifier
import ai.egvox.capture.core.signing.sha256Hex
import java.io.File
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer

/** Builds bundles from the shared contract examples, signed with the published RFC 8032 test key. */
object BundleFixture {
    private const val KEY_ID = "cap-000000-00"
    private val key = Ed25519PrivateKeyParameters(
        "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60".hexToByteArray(),
    )
    val keys: Map<String, ByteArray> = mapOf(KEY_ID to key.generatePublicKey().encoded)
    val verifier = TaskBundleVerifier(SignedArtifactVerifier(keys))

    const val DEVICE = "00000000-0000-4000-8000-0000000000d1"
    val now: Instant = Instant.parse("2027-01-01T00:00:00Z")
    val reservation = Reservation(
        id = "00000000-0000-4000-8000-0000000000a1",
        taskId = "00000000-0000-4000-8000-0000000000b1",
        workOrderId = "00000000-0000-4000-8000-0000000000c1",
        deviceId = DEVICE,
        state = "HELD",
        expiresAt = now.plusSeconds(7200),
    )

    fun example(name: String): JsonObject =
        Json.parseToJsonElement(File(System.getProperty("egvox.examples"), "$name.json").readText()).jsonObject

    /** The shared example with the audio policy decided, which is what makes it publishable. */
    val profile: JsonObject = example("capture-profile").let { document ->
        document + ("video" to document.getValue("video").jsonObject + ("audio" to JsonPrimitive("off")))
    }

    fun sign(type: String, document: JsonObject): JsonObject {
        val payload = CanonicalJson.encode(document)
        val signer = Ed25519Signer().apply {
            init(true, key)
            val message = "egvox-capture-signature-v1\n$type\n$KEY_ID\n".toByteArray() + payload
            update(message, 0, message.size)
        }
        return buildJsonObject {
            put("schema_version", "1.0")
            put("artifact_type", type)
            put("alg", "Ed25519")
            put("key_id", KEY_ID)
            put("payload", encode(payload))
            put("sha256", sha256Hex(payload))
            put("signature", encode(signer.generateSignature()))
        }
    }

    /** Dates are relative to [from]. */
    fun bundle(
        from: Instant = now,
        profile: JsonObject = this.profile,
        document: String = """{"fps":29.97}""",
        changeManifest: (JsonObject) -> JsonObject = { it },
        changeBundle: (JsonObject) -> JsonObject = { it },
    ): String {
        val signedProfile = sign("capture_profile", profile)
        val specificationId = "00000000-0000-4000-8000-0000000000e1"
        val specificationHash = sha256Hex(document.toByteArray())
        val manifest = buildJsonObject {
            put("schema_version", "1.0")
            put("artifact_type", "task_bundle_manifest")
            put("task_id", reservation.taskId)
            put("reservation_id", reservation.id)
            put("work_order_id", reservation.workOrderId)
            put("binding_version", 1)
            put("device_id", DEVICE)
            put("issued_at", stamp(from.minusSeconds(60)))
            put("expires_at", stamp(from.plusSeconds(3600)))
            put("specification", reference(specificationId, specificationHash))
            put("sop", JsonNull)
            put(
                "capture_profile",
                reference(
                    profile.getValue("profile_version_id").jsonPrimitive.content,
                    signedProfile.getValue("sha256").jsonPrimitive.content,
                ),
            )
            put("prompt_catalog", JsonNull)
            putJsonArray("models") {}
        }
        val bundle = buildJsonObject {
            put("manifest", sign("task_bundle_manifest", changeManifest(manifest)))
            put("capture_profile", signedProfile)
            put("prompt_catalog", JsonNull)
            put("specification", reference(specificationId, specificationHash) + ("content" to JsonPrimitive(encode(document.toByteArray()))))
            put("sop", JsonNull)
            putJsonArray("models") {}
        }
        return changeBundle(bundle).toString()
    }

    operator fun JsonObject.plus(entry: Pair<String, kotlinx.serialization.json.JsonElement>) =
        JsonObject(this.toMap() + entry)

    /** The contract writes exactly three fraction digits. */
    fun stamp(time: Instant): String =
        DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'").withZone(ZoneOffset.UTC).format(time)

    private fun reference(id: String, sha256: String) = buildJsonObject {
        put("version_id", id)
        put("sha256", sha256)
    }

    private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
}
