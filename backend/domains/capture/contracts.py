"""EgvoX Capture contracts (phase C1): canonical JSON, the signed artefact envelope and cross-field rules.

The JSON Schemas are in packages/json-schemas/capture; CANONICAL_JSON_AND_SIGNING.md there is the normative text. This
module never loads a private key: signing (C3) passes a callable backed by the server secret store.
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import json
import re
from typing import Any, Callable, Iterable, Mapping

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

MAX_SAFE_INTEGER = 2**53 - 1
MAX_DEPTH = 16
MAX_PAYLOAD_BYTES = 1024 * 1024
SIGNATURE_CONTEXT = b"egvox-capture-signature-v1\n"
SIGNED_TYPES = frozenset({"capture_profile", "prompt_catalog", "task_bundle_manifest"})
_KEY = re.compile(r"[a-z][a-z0-9_]{0,63}")
_KEY_ID = re.compile(r"cap-[0-9]{6}-[0-9]{2}")
_ENVELOPE_KEYS = {"schema_version", "artifact_type", "alg", "key_id", "payload", "sha256", "signature"}


class ContractError(ValueError):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code


# ------------------------------------------------------------------------------------------------- canonical JSON
def _check(value: Any, depth: int = 1) -> None:
    if value is None or isinstance(value, bool):
        return
    if isinstance(value, int):
        if abs(value) > MAX_SAFE_INTEGER:
            raise ContractError("not_canonical", "integers must fit in 53 bits")
        return
    if isinstance(value, str):
        if any(0xD800 <= ord(c) <= 0xDFFF for c in value):
            raise ContractError("not_canonical", "strings must not contain lone surrogates")
        return
    if isinstance(value, (dict, list)):
        if depth > MAX_DEPTH:
            raise ContractError("not_canonical", f"nesting is limited to {MAX_DEPTH} levels")
        if isinstance(value, dict) and any(not isinstance(k, str) or not _KEY.fullmatch(k) for k in value):
            raise ContractError("not_canonical", "object keys must be lowercase snake_case ASCII")
        for item in value.values() if isinstance(value, dict) else value:
            _check(item, depth + 1)
        return
    raise ContractError("not_canonical", f"{type(value).__name__} values are not allowed")


def canonical_bytes(value: Any) -> bytes:
    """RFC 8785 output for the subset without fractional numbers and with ASCII snake_case keys."""
    _check(value)
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode()


def parse_canonical(data: bytes) -> Any:
    """Parse bytes that must already be canonical. Duplicate keys, floats, spacing and key order are all rejected."""
    if len(data) > MAX_PAYLOAD_BYTES:
        raise ContractError("not_canonical", "payload is too large")
    try:
        value = json.loads(data.decode("utf-8"))
        same = canonical_bytes(value) == data
    except (UnicodeDecodeError, RecursionError, ValueError) as exc:
        if isinstance(exc, ContractError):
            raise
        raise ContractError("not_canonical", "payload is not valid UTF-8 JSON") from exc
    if not same:
        raise ContractError("not_canonical", "payload is not canonical JSON")
    return value


# ------------------------------------------------------------------------------------------------ signed envelope
def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def _unb64(text: Any) -> bytes:
    if not isinstance(text, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", text):
        raise ContractError("envelope_invalid", "expected unpadded base64url")
    try:
        data = base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))
    except (binascii.Error, ValueError) as exc:
        raise ContractError("envelope_invalid", "expected unpadded base64url") from exc
    if _b64(data) != text:
        raise ContractError("envelope_invalid", "base64url is not in canonical form")
    return data


def signing_input(artifact_type: str, key_id: str, payload: bytes) -> bytes:
    if artifact_type not in SIGNED_TYPES or not isinstance(key_id, str) or not _KEY_ID.fullmatch(key_id):
        raise ContractError("envelope_invalid", "unknown artefact type or key id")
    return SIGNATURE_CONTEXT + artifact_type.encode() + b"\n" + key_id.encode() + b"\n" + payload


def build_envelope(document: Mapping[str, Any], key_id: str, sign: Callable[[bytes], bytes]) -> dict[str, str]:
    payload = canonical_bytes(dict(document))
    if len(payload) > MAX_PAYLOAD_BYTES:
        raise ContractError("not_canonical", "payload is too large")
    artifact_type = str(document.get("artifact_type"))
    signature = sign(signing_input(artifact_type, key_id, payload))
    return {"schema_version": "1.0", "artifact_type": artifact_type, "alg": "Ed25519", "key_id": key_id, "payload": _b64(payload),
            "sha256": hashlib.sha256(payload).hexdigest(), "signature": _b64(signature)}


def open_envelope(envelope: Mapping[str, Any], trusted_keys: Mapping[str, bytes], expected_type: str) -> dict[str, Any]:
    """Return the payload document only after the pinned key, signature, hash and inner type all check out."""
    if set(envelope) != _ENVELOPE_KEYS or envelope["schema_version"] != "1.0" or envelope["alg"] != "Ed25519":
        raise ContractError("envelope_invalid", "unsupported envelope")
    if envelope["artifact_type"] != expected_type:
        raise ContractError("artifact_type_mismatch", "the envelope carries another artefact type")
    payload, signature = _unb64(envelope["payload"]), _unb64(envelope["signature"])
    message = signing_input(expected_type, envelope["key_id"], payload)
    raw_key = trusted_keys.get(envelope["key_id"])
    if raw_key is None:
        raise ContractError("key_not_trusted", "the signing key is not in the pinned key list")
    try:
        Ed25519PublicKey.from_public_bytes(raw_key).verify(signature, message)
    except InvalidSignature as exc:
        raise ContractError("signature_invalid", "the signature does not match") from exc
    if hashlib.sha256(payload).hexdigest() != envelope["sha256"]:
        raise ContractError("hash_mismatch", "the payload hash does not match")
    document = parse_canonical(payload)
    if not isinstance(document, dict) or document.get("artifact_type") != expected_type:
        raise ContractError("artifact_type_mismatch", "the payload carries another artefact type")
    return document


# ------------------------------------------------------------------- rules JSON Schema cannot express (run it first)
def _unique(values: Iterable[str], code: str, issues: list[str]) -> None:
    items = list(values)
    if len(items) != len(set(items)):
        issues.append(code)


def semantic_issues(document: Mapping[str, Any]) -> list[str]:
    """Stable issue codes for a schema-valid document. An empty list means the document is consistent."""
    issues: list[str] = []
    kind = document["artifact_type"]
    if kind == "capture_profile":
        if document["video"]["min_duration_ms"] > document["video"]["max_duration_ms"]:
            issues.append("duration_range")
        objects = document["detection"]["required_objects"]
        _unique((o["key"] for o in objects), "duplicate_object_key", issues)
        for o in objects:
            grace, missing = o["grace_ms"], o["missing_threshold_ms"]
            if isinstance(grace, int) and isinstance(missing, int) and grace > missing:
                issues.append("threshold_order")
    elif kind == "prompt_catalog":
        _unique((p["key"] for p in document["prompts"]), "duplicate_prompt_key", issues)
    elif kind == "qa_policy":
        _unique((g["key"] for g in document["gates"]), "duplicate_gate_key", issues)
    elif kind == "recording_event_log":
        events = document["events"]
        pairs = list(zip(events, events[1:]))
        if any(b["seq"] != a["seq"] + 1 for a, b in pairs):
            issues.append("sequence_gap")
        if any(b["offset_ms"] < a["offset_ms"] for a, b in pairs):
            issues.append("offset_order")
    elif kind == "task_bundle_manifest":
        if document["expires_at"] <= document["issued_at"]:  # fixed-width UTC strings sort chronologically
            issues.append("validity_range")
    return issues


def missing_cooldowns(profile: Mapping[str, Any], catalog: Mapping[str, Any]) -> list[str]:
    """Cooldown keys the catalog uses and the profile does not define. Must be empty before voice guidance is published."""
    return sorted({p["cooldown_key"] for p in catalog["prompts"]} - set(profile["guidance"]["cooldowns_ms"]))
