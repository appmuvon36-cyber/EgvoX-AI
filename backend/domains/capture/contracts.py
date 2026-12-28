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
SIGNED_TYPES = frozenset({"capture_profile", "prompt_catalog", "task_bundle_manifest", "model_bundle_manifest"})
_MODEL_FORMATS = {"litert": {"tflite"}, "mediapipe": {"task"}, "coreml": {"mlmodel", "mlpackage_aar"}}
# Public key of test-vectors/signing.json.
TEST_PUBLIC_KEY = bytes.fromhex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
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


def require_production_key(public_key: bytes) -> None:
    """Refuse the RFC 8032 key of the test vectors: its private half is public (SEC-OPS-2). Call it when loading a signing key."""
    if public_key == TEST_PUBLIC_KEY:
        raise ContractError("test_key_refused", "the public test key cannot sign production artefacts")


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
# These close an interval of the movement ledger, so only a person may use them (engine design section 11.6).
HUMAN_LABELS = frozenset(("no_task_movement", "not_observable", "other_movement"))


def _unique(values: Iterable[str], code: str, issues: list[str]) -> None:
    items = list(values)
    if len(items) != len(set(items)):
        issues.append(code)


def _proposal_issues(document: Mapping[str, Any], issues: list[str]) -> None:
    whole, items, geometry = document["range"], document["items"], document["geometry"]
    ranges = [whole, *document["sampling"]["dense_ranges"], *document["failed_ranges"], *(items if geometry == "segment" else [])]
    frames = [i["frame_ms"] for i in items] if geometry == "bbox" else [f for i in items for f in i["evidence_frames_ms"]]
    _unique((i["id"] for i in items), "duplicate_item_id", issues)
    if any(r["start_ms"] >= r["end_ms"] for r in ranges):
        issues.append("range_order")
    elif geometry == "segment" and any(not i["start_ms"] <= f <= i["end_ms"] for i in items for f in i["evidence_frames_ms"]):
        issues.append("evidence_outside_item")
    elif any(r["start_ms"] < whole["start_ms"] or r["end_ms"] > whole["end_ms"] for r in ranges) or any(
            not whole["start_ms"] <= f <= whole["end_ms"] for f in frames):
        issues.append("outside_range")
    if geometry == "bbox" and any(i["x_ppm"] + i["w_ppm"] > 1_000_000 or i["y_ppm"] + i["h_ppm"] > 1_000_000 for i in items):
        issues.append("box_outside_frame")
    if any(i["label"] in HUMAN_LABELS for i in items):
        issues.append("reserved_label")


def semantic_issues(document: Mapping[str, Any]) -> list[str]:
    """Stable issue codes for a schema-valid document. An empty list means the document is consistent."""
    issues: list[str] = []
    kind = document.get("artifact_type")  # sidecar lines after the header have none
    if kind == "capture_profile":
        if document["video"]["min_duration_ms"] > document["video"]["max_duration_ms"]:
            issues.append("duration_range")
        objects = document["detection"]["required_objects"]
        _unique((o["key"] for o in objects), "duplicate_object_key", issues)
        hands = document["detection"].get("hands")
        for o in objects + ([hands["visible"], hands["framed"]] if hands else []):
            grace, missing = o["grace_ms"], o["missing_threshold_ms"]
            if isinstance(grace, int) and isinstance(missing, int) and grace > missing:
                issues.append("threshold_order")
        if hands:
            edge, near = hands["edge_margin_permille"], hands["near_edge_margin_permille"]
            if isinstance(near, int) and (near >= 500 or (isinstance(edge, int) and edge >= near)):
                issues.append("margin_order")
        quality = document.get("quality")
        if quality:
            dark, bright, unstable = quality["too_dark"], quality["too_bright"], quality["camera_unstable"]
            if quality["enabled"] and not (dark or bright or unstable):
                issues.append("quality_without_check")
            if unstable and not document["sensors"]["imu"]:
                issues.append("imu_required")
            if dark and bright and isinstance(dark["luma_max"], int) and isinstance(bright["luma_min"], int) and dark["luma_max"] >= bright["luma_min"]:
                issues.append("luma_order")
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
    elif kind == "model_bundle_manifest":
        models = document["models"]
        _unique((m["model_version_id"] for m in models), "duplicate_model_version", issues)
        _unique((f"{m['platform']} {m['role']}" for m in models), "duplicate_model_role", issues)
        for m in models:
            runtime = m["runtime"]["name"]
            if (runtime == "coreml" and m["platform"] != "ios") or any(f["format"] not in _MODEL_FORMATS[runtime] for f in m["files"]):
                issues.append("runtime_mismatch")
            _unique((f["name"] for f in m["files"]), "duplicate_model_file", issues)
            _unique((c["key"] for c in m["classes"]), "duplicate_model_class", issues)
            _unique((str(c["index"]) for c in m["classes"]), "duplicate_model_class", issues)
    elif kind == "annotation_proposal":
        _proposal_issues(document, issues)
    return issues


def missing_model_classes(profile: Mapping[str, Any], bundle: Mapping[str, Any]) -> list[str]:
    """What the profile requires and the bundle cannot detect: "platform object_key", or "platform hands". Must be empty before detection is published."""
    detection, platforms = profile["detection"], ("android", "ios")
    known = {(m["platform"], c["key"]) for m in bundle["models"] if m["role"] == "objects" for c in m["classes"]}
    missing = [f"{p} {o['key']}" for p in platforms for o in detection["required_objects"] if (p, o["key"]) not in known]
    if detection.get("hands"):
        missing += [f"{p} hands" for p in platforms if not any((m["platform"], m["role"]) == (p, "hands") for m in bundle["models"])]
    return missing


def missing_cooldowns(profile: Mapping[str, Any], catalog: Mapping[str, Any]) -> list[str]:
    """Cooldown keys the catalog uses and the profile does not define. Must be empty before voice guidance is published."""
    return sorted({p["cooldown_key"] for p in catalog["prompts"]} - set(profile["guidance"]["cooldowns_ms"]))


def specification_conflicts(profile: Mapping[str, Any], fields: Mapping[str, Any]) -> list[str]:
    """Specification field keys that the profile contradicts. `fields` is capture_specification_versions.fields.

    A field without a value, or marked not_applicable, sets no limit. Must be empty before a task is released.
    """
    def value(key: str) -> Any:
        field = fields.get(key) or {}
        return None if field.get("requirement") == "not_applicable" else field.get("value")

    video = profile["video"]
    lines, fps, codecs, containers = value("resolution"), value("fps"), value("codec"), value("container")
    shortest, longest, mounting = value("min_clip_duration_seconds"), value("max_clip_duration_seconds"), value("camera_mounting")
    checks = {
        "resolution": lines is not None and min(video["min_width"], video["min_height"]) < int(str(lines).removesuffix("p")),
        # Profiles store the nominal rate, so 29.97 in a specification is 30.
        "fps": fps is not None and video["fps"] != round(fps),
        "codec": codecs is not None and not set(video["codec"]) <= set(codecs),
        "container": containers is not None and not set(video["container"]) <= set(containers),
        "orientation": value("orientation") not in (None, video["orientation"]),
        "min_clip_duration_seconds": shortest is not None and video["min_duration_ms"] < shortest * 1000,
        "max_clip_duration_seconds": longest is not None and video["max_duration_ms"] > longest * 1000,
        "camera_mounting": mounting is not None and not set(profile["mounting"]) <= set(mounting),
        "audio": {"required": "on", "forbidden": "off"}.get(value("audio"), video["audio"]) != video["audio"],
        "gps_location_policy": value("gps_location_policy") == "precise_with_consent",  # Capture never records coordinates
    }
    return [key for key, conflict in checks.items() if conflict]
