"""Capture specification field catalog (Master PRD §5.2) and validation.

The catalog is static product taxonomy (field keys, labels, allowed enumerations), not business data. Each project
specification marks every field as required, optional or not_applicable and may carry a value.
"""
from __future__ import annotations

import hashlib
import json
from typing import Any

REQUIREMENTS = ("required", "optional", "not_applicable")

# key: (label_en, label_id, kind, allowed values for enum kinds)
FIELD_CATALOG: dict[str, tuple[str, str, str, tuple[str, ...]]] = {
    "perspective": ("Perspective", "Perspektif", "enum", ("egocentric", "first_person")),
    "camera_mounting": ("Camera mounting", "Pemasangan kamera", "enum_multi", ("head", "chest", "glasses", "handheld", "other")),
    "device_model": ("Device make/model", "Merek/model perangkat", "text", ()),
    "resolution": ("Resolution", "Resolusi", "enum", ("720p", "1080p", "1440p", "2160p")),
    "fps": ("Frame rate (fps)", "Frame rate (fps)", "number", ()),
    "codec": ("Codec", "Codec", "enum_multi", ("h264", "hevc", "vp9", "av1", "prores")),
    "container": ("Container", "Container", "enum_multi", ("mp4", "mov", "mkv", "webm")),
    "orientation": ("Orientation", "Orientasi", "enum", ("landscape", "portrait")),
    "min_clip_duration_seconds": ("Minimum clip duration (s)", "Durasi klip minimum (dtk)", "number", ()),
    "max_clip_duration_seconds": ("Maximum clip duration (s)", "Durasi klip maksimum (dtk)", "number", ()),
    "audio": ("Audio", "Audio", "enum", ("required", "optional", "forbidden")),
    "stabilization": ("Stabilization", "Stabilisasi", "enum", ("on", "off", "any")),
    "field_of_view": ("Field of view", "Field of view", "text", ()),
    "lighting_environment": ("Lighting/environment", "Pencahayaan/lingkungan", "text", ()),
    "activity_sequence": ("Activity sequence", "Urutan aktivitas", "text", ()),
    "object_visibility": ("Object visibility requirements", "Persyaratan visibilitas objek", "text", ()),
    "required_metadata": ("Required metadata", "Metadata wajib", "text", ()),
    "gps_location_policy": ("GPS/location policy", "Kebijakan GPS/lokasi", "enum", ("no_location", "coarse_location", "precise_with_consent")),
    "timestamp_timezone": ("Timestamp/timezone", "Timestamp/zona waktu", "text", ()),
    "participant_consent": ("Participant consent", "Persetujuan partisipan", "text", ()),
    "bystander_handling": ("Bystander/third-party handling", "Penanganan orang sekitar/pihak ketiga", "text", ()),
    "privacy_redaction": ("Privacy redaction requirements", "Persyaratan redaksi privasi", "text", ()),
    "file_naming_upload": ("File naming and upload instructions", "Penamaan file dan instruksi upload", "text", ()),
    "delivery_deadline": ("Delivery deadline", "Tenggat pengiriman", "text", ()),
    "rerecord_policy": ("Re-record/revision policy", "Kebijakan rekam ulang/revisi", "text", ()),
}
MAX_TEXT = 2000


class SpecError(ValueError):
    pass


def catalog_payload() -> list[dict[str, Any]]:
    return [{"key": k, "label_en": v[0], "label_id": v[1], "kind": v[2], "allowed": list(v[3])} for k, v in FIELD_CATALOG.items()]


def _validate_value(key: str, kind: str, allowed: tuple[str, ...], value: Any) -> Any:
    if value is None or value == "" or value == []:
        return None
    if kind == "enum":
        if not isinstance(value, str) or value not in allowed:
            raise SpecError(f"{key}: value must be one of {', '.join(allowed)}")
        return value
    if kind == "enum_multi":
        items = value if isinstance(value, list) else [value]
        if not items or any(not isinstance(v, str) or v not in allowed for v in items) or len(items) > len(allowed):
            raise SpecError(f"{key}: values must be from {', '.join(allowed)}")
        return sorted(set(items))
    if kind == "number":
        if isinstance(value, bool) or not isinstance(value, (int, float)) or value <= 0 or value > 100000:
            raise SpecError(f"{key}: value must be a positive number")
        return value
    if not isinstance(value, str) or len(value.strip()) > MAX_TEXT:
        raise SpecError(f"{key}: value must be text up to {MAX_TEXT} characters")
    return value.strip()


def normalize_fields(fields: dict[str, Any], require_values: bool = False, template: bool = False) -> dict[str, Any]:
    """Validate a {field_key: {requirement, value}} map. Unknown keys and invalid values are rejected."""
    if not isinstance(fields, dict):
        raise SpecError("fields must be an object")
    out: dict[str, Any] = {}
    for key, spec in fields.items():
        if key not in FIELD_CATALOG:
            raise SpecError(f"unknown capture field: {key}")
        if not isinstance(spec, dict) or set(spec) - {"requirement", "value"}:
            raise SpecError(f"{key}: expected {{requirement, value}}")
        requirement = spec.get("requirement", "optional")
        if requirement not in REQUIREMENTS:
            raise SpecError(f"{key}: requirement must be required, optional or not_applicable")
        _, _, kind, allowed = FIELD_CATALOG[key]
        value = None if template else _validate_value(key, kind, allowed, spec.get("value"))
        if require_values and requirement == "required" and value is None:
            raise SpecError(f"{key}: a required field needs a value before publishing")
        out[key] = {"requirement": requirement, "value": value}
    mn, mx = (out.get("min_clip_duration_seconds") or {}).get("value"), (out.get("max_clip_duration_seconds") or {}).get("value")
    if mn and mx and mn > mx:
        raise SpecError("minimum clip duration cannot exceed maximum clip duration")
    if require_values and not any(v["requirement"] == "required" for v in out.values()):
        raise SpecError("a published specification needs at least one required field")
    return out


def canonical_sha256(value: Any) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()).hexdigest()


def import_project_specification(project_spec: dict[str, Any]) -> dict[str, Any]:
    """Map a Phase 05 project capture_specification ({key: {value, requirement}}) onto catalog fields, dropping
    unknown keys and invalid values instead of failing (the vendor reviews the draft before publishing)."""
    aliases = {"mounting": "camera_mounting"}
    out: dict[str, Any] = {}
    for raw_key, spec in (project_spec or {}).items():
        key = aliases.get(raw_key, raw_key)
        if key not in FIELD_CATALOG or not isinstance(spec, dict):
            continue
        requirement = spec.get("requirement") if spec.get("requirement") in REQUIREMENTS else "optional"
        _, _, kind, allowed = FIELD_CATALOG[key]
        try:
            value = _validate_value(key, kind, allowed, spec.get("value"))
        except SpecError:
            value = None
        out[key] = {"requirement": requirement, "value": value}
    return out


def acknowledgement_statement(work_order_code: str, spec_version_id: str, fields_sha256: str, sop_version_id: str | None,
                              sop_sha256: str | None) -> str:
    return (f"I acknowledge capture specification version {spec_version_id} (sha256 {fields_sha256})"
            + (f" and SOP version {sop_version_id} (sha256 {sop_sha256})" if sop_version_id else "")
            + f" for Work Order {work_order_code}. I will capture and submit only according to this exact version.")
