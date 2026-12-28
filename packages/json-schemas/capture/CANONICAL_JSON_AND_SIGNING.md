# Canonical JSON and Ed25519 signing (contract version 1.0)

Normative for the server, the Android app and the iOS app. It is independent of the backend language: any implementation
is correct when it reproduces `test-vectors/signing.json` byte for byte. It must also refuse every entry of
`rejected_json` and `rejected_envelopes`; the `error` names are those of the reference. Reference: `backend/domains/capture/contracts.py`.

## 1. Canonical JSON

The output equals RFC 8785 (JCS) for this restricted input:

- UTF-8, no byte order mark, no whitespace between tokens.
- Object keys match `[a-z][a-z0-9_]{0,63}` and are sorted by byte value. Duplicate keys are invalid.
- Numbers are integers in ±(2^53 − 1). Fractions and exponents are invalid: use ms, bytes, permille or minor units.
- Strings escape only `"`, `\` and U+0000–U+001F. `\b \t \n \f \r` use the short form, the rest use `\u00xx` in lowercase
  hex. `/` and non-ASCII characters are written as they are. No Unicode normalization. Lone surrogates are invalid.
- At most 16 nested levels and 1 MiB.

`sha256` is the lowercase hex SHA-256 of these bytes, the format the `*_sha256` columns already require.

**Existing specification hashes.** `capture_specification_versions.fields` may hold fractional numbers (for example fps
29.97), so it is outside this subset. Its `fields_sha256` keeps the current `canonical_sha256` rule. The bundle returns the
exact bytes that were hashed, so a client hashes what it received and never re-serializes it.

## 2. Envelope

See `signed-artifact.schema.json`. `payload` holds the canonical bytes in base64url without padding, so clients verify the
bytes they received and need no canonicalizer.

The Ed25519 message (RFC 8032, pure Ed25519, no pre-hash) is:

```text
"egvox-capture-signature-v1" LF  artifact_type LF  key_id LF  payload-bytes
```

The prefix stops a signature from being reused for another artefact type, key or protocol.

## 3. Verification order (fail closed)

1. The envelope has exactly the known fields, `schema_version` 1.0 and `alg` Ed25519.
2. `artifact_type` is the type the caller asked for.
3. `payload` and `signature` decode, and re-encode to the same text.
4. `key_id` is in the pinned key list. Never fetch a key from the response or a URL.
5. The signature is valid.
6. SHA-256 of the payload equals `sha256`.
7. Only now parse the payload. It must be canonical, and its inner `artifact_type` must match.
8. JSON Schema validation, then the semantic rules.
9. For a task bundle: the manifest is not expired, names this device and reservation, and every artefact's `sha256` equals
   the hash in the manifest.

Any failure means the recording cannot start. The app reports `profile_signature_invalid`.

Signed: `capture_profile`, `prompt_catalog`, `task_bundle_manifest` and, from C6, `model_bundle_manifest` (`MODEL_BUNDLE.md`). A model
bundle that fails turns detection off; it does not stop the recording. A QA Policy is hashed, stays on the server and is never signed for clients.

## 4. Keys

- Production public keys are in `signing-keys.json` (`key_id` to hex), which both app builds read. The first is `cap-202612-01`.
  An app built without the key of a bundle refuses that bundle.
- `key_id` is `cap-YYYYMM-NN`. The app pins a map of `key_id` to the raw 32-byte public key.
- The private key exists only in the Railway secret store, set by the owner. It is never in git, chat, logs or CI.
- **Rotation:** release an app that pins the old and the new public key; start signing with the new key when the minimum
  supported app version pins it; remove the old public key in a later release.
- **Compromise:** stop signing, replace the server secret, raise the minimum supported app version and re-sign the active
  versions with the new key. Short manifest expiry limits how long an old signature stays useful.
- C1 creates no production key. The test vectors use the public RFC 8032 section 7.1 TEST 1 key. Its private half is published, so
  the server must refuse it as a signing key and a release build must not pin it.

## 5. Owner decision placeholders

`{"owner_decision": "OD-C1", "status": "unset"}` marks a value only the owner can decide. The schema accepts it only while
the feature that needs it is disabled. It is not a default and code must never replace it with a number.
