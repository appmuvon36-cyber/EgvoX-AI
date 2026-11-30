"""Phase 10 capture specification catalog and validation."""
from pathlib import Path

import pytest

from domains.capture.catalog import (
    FIELD_CATALOG, SpecError, acknowledgement_statement, canonical_sha256, import_project_specification, normalize_fields,
)

ROOT = Path(__file__).resolve().parents[1]


def test_catalog_covers_prd_5_2_fields():
    for key in ("perspective", "camera_mounting", "resolution", "fps", "codec", "audio", "gps_location_policy", "participant_consent",
                "bystander_handling", "privacy_redaction", "rerecord_policy"):
        assert key in FIELD_CATALOG


def test_normalize_rejects_unknown_and_invalid():
    with pytest.raises(SpecError):
        normalize_fields({"price": {"requirement": "required", "value": 10}})
    with pytest.raises(SpecError):
        normalize_fields({"audio": {"requirement": "optional", "value": "loud"}})
    with pytest.raises(SpecError):
        normalize_fields({"fps": {"requirement": "maybe", "value": 30}})
    with pytest.raises(SpecError):
        normalize_fields({"min_clip_duration_seconds": {"requirement": "required", "value": 60},
                          "max_clip_duration_seconds": {"requirement": "required", "value": 30}})


def test_publish_requires_values_for_required_fields():
    with pytest.raises(SpecError):
        normalize_fields({"perspective": {"requirement": "required"}}, require_values=True)
    with pytest.raises(SpecError):
        normalize_fields({"perspective": {"requirement": "optional", "value": "egocentric"}}, require_values=True)
    out = normalize_fields({"perspective": {"requirement": "required", "value": "egocentric"},
                            "camera_mounting": {"requirement": "optional", "value": ["head", "chest", "head"]}}, require_values=True)
    assert out["camera_mounting"]["value"] == ["chest", "head"]


def test_template_fields_carry_no_values():
    assert normalize_fields({"fps": {"requirement": "required", "value": 30}}, template=True)["fps"]["value"] is None


def test_import_from_project_specification_is_lenient():
    out = import_project_specification({"perspective": {"value": "egocentric", "requirement": "required"},
                                        "mounting": {"value": ["head"], "requirement": "optional"},
                                        "fps": {"value": "fast", "requirement": "required"}, "budget": {"value": 1}})
    assert out["perspective"]["value"] == "egocentric" and out["camera_mounting"]["value"] == ["head"]
    assert out["fps"]["value"] is None and "budget" not in out


def test_hash_and_statement_are_deterministic():
    assert canonical_sha256({"b": 1, "a": 2}) == canonical_sha256({"a": 2, "b": 1})
    s = acknowledgement_statement("WO-1", "v1", "f" * 64, None, None)
    assert "v1" in s and "WO-1" in s and "SOP" not in s


def test_upload_requires_acknowledgement():
    src = (ROOT / "domains/media/api/router.py").read_text()
    assert "acknowledged_binding" in src and "before uploading" in src


def test_no_price_fields_in_capture_catalog():
    assert not any(k in FIELD_CATALOG for k in ("price", "rate", "budget", "fee"))
