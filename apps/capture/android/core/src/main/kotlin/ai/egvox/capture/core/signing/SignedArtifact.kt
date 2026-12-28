package ai.egvox.capture.core.signing

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import java.security.MessageDigest
import java.util.Base64

enum class ArtifactType(val wire: String) {
    CAPTURE_PROFILE("capture_profile"),
    PROMPT_CATALOG("prompt_catalog"),
    TASK_BUNDLE_MANIFEST("task_bundle_manifest"),
    MODEL_BUNDLE_MANIFEST("model_bundle_manifest"),
}

/** Refusal reasons of the shared contract, for diagnostics only. The user always sees `profile_signature_invalid`. */
enum class SignatureError(val wire: String) {
    ENVELOPE_INVALID("envelope_invalid"),
    ARTIFACT_TYPE_MISMATCH("artifact_type_mismatch"),
    KEY_NOT_TRUSTED("key_not_trusted"),
    SIGNATURE_INVALID("signature_invalid"),
    HASH_MISMATCH("hash_mismatch"),
    NOT_CANONICAL("not_canonical"),
}

class SignedArtifactException(val error: SignatureError) : Exception(error.wire)

/**
 * Opens signed server artefacts in the order that CANONICAL_JSON_AND_SIGNING.md §3 prescribes, and fails closed.
 *
 * Android's own Ed25519 `Signature` exists only from API 33 while the app supports API 29, so one bundled
 * implementation is used on every version. Its lightweight API is called directly: no security provider is registered.
 *
 * @param trustedKeys pinned `key_id` to raw 32-byte public key. Never fill it from a response.
 */
class SignedArtifactVerifier(trustedKeys: Map<String, ByteArray>) {
    private val keys = trustedKeys.mapValues { (_, raw) -> Ed25519PublicKeyParameters(raw) }

    @Throws(SignedArtifactException::class)
    fun open(envelope: JsonObject, expected: ArtifactType): JsonObject {
        if (envelope.keys != FIELDS || envelope.text("schema_version") != "1.0" || envelope.text("alg") != "Ed25519") {
            refuse(SignatureError.ENVELOPE_INVALID)
        }
        if (envelope.text("artifact_type") != expected.wire) refuse(SignatureError.ARTIFACT_TYPE_MISMATCH)
        val payload = decode(envelope.text("payload"))
        val signature = decode(envelope.text("signature"))
        val keyId = envelope.text("key_id")?.takeIf(KEY_ID::matches) ?: refuse(SignatureError.ENVELOPE_INVALID)
        val key = keys[keyId] ?: refuse(SignatureError.KEY_NOT_TRUSTED)

        val verifier = Ed25519Signer().apply {
            init(false, key)
            val prefix = "$CONTEXT\n${expected.wire}\n$keyId\n".toByteArray()
            update(prefix, 0, prefix.size)
            update(payload, 0, payload.size)
        }
        if (!verifier.verifySignature(signature)) refuse(SignatureError.SIGNATURE_INVALID)
        if (sha256Hex(payload) != envelope.text("sha256")) refuse(SignatureError.HASH_MISMATCH)

        val document = try {
            CanonicalJson.parse(payload)
        } catch (_: NotCanonicalException) {
            refuse(SignatureError.NOT_CANONICAL)
        }
        if (document !is JsonObject || document.text("artifact_type") != expected.wire) {
            refuse(SignatureError.ARTIFACT_TYPE_MISMATCH)
        }
        return document
    }

    private fun decode(text: String?): ByteArray {
        val bytes = try {
            Base64.getUrlDecoder().decode(text.orEmpty())
        } catch (_: IllegalArgumentException) {
            refuse(SignatureError.ENVELOPE_INVALID)
        }
        if (bytes.isEmpty() || Base64.getUrlEncoder().withoutPadding().encodeToString(bytes) != text) {
            refuse(SignatureError.ENVELOPE_INVALID)
        }
        return bytes
    }

    private fun refuse(error: SignatureError): Nothing = throw SignedArtifactException(error)

    private fun JsonObject.text(name: String): String? = (get(name) as? JsonPrimitive)?.takeIf { it.isString }?.content

    private companion object {
        const val CONTEXT = "egvox-capture-signature-v1"
        val FIELDS = setOf("schema_version", "artifact_type", "alg", "key_id", "payload", "sha256", "signature")
        val KEY_ID = Regex("cap-[0-9]{6}-[0-9]{2}")
    }
}

fun sha256Hex(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
