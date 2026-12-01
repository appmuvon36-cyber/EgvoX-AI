"""Phase 13 dataset packaging rules and contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.delivery.api.router import AcceptanceInput, DeclarationInput, GrantInput  # noqa: E402
from domains.delivery.rules import (ACCEPTANCE_CRITERIA, PackageError, acceptance_ok, build_manifests, inventory_csv, license_from_terms,  # noqa: E402
                                    normalize_license, same_license, sha256_of)

LIC = {"license": "Exclusive", "territory": "Worldwide", "duration": "Perpetual", "permitted_use": "Training"}
MV = "11111111-1111-1111-1111-111111111111"
DEC = "22222222-2222-2222-2222-222222222222"


def _file(**kw):
    f = {"media_version_id": MV, "file_name": "a.mp4", "sha256": "b" * 64, "size_bytes": 100, "mime_type": "video/mp4", "work_order_code": "WO-1",
         "container": "mp4", "video_codec": "h264", "audio_codec": None, "duration_ms": 60000, "width": 1920, "height": 1080, "frame_rate": 30,
         "qa_decision_id": None, "spec_version_id": None, "rights_declaration_id": DEC, "contributor_user_id": "c", "license_terms": LIC}
    f.update(kw)
    return f


def _decl():
    return {DEC: {"ownership_basis": "created_by_contributor", "contributor_grant": True, "participant_consent": "obtained", "bystander_handling": "redacted",
                  "location_data": "none", "site_permission": "not_required", "sensitive_environment": False,
                  "evidence": [{"type": "participant_consent_form", "sha256": "c" * 64, "description": "private note"}], "reviewed_at": "2026-12-02"}}


def _pkg():
    return {"id": "p", "project_id": "pr", "organization_id": "o", "version": 1, "title": "T", "license_terms": {**LIC, "ai_training": "not_specified"}}


def test_license_from_work_order_terms_and_ai_training_distinguished():
    assert license_from_terms({"rights": LIC}) == {**LIC, "ai_training": "not_specified"}
    with pytest.raises(PackageError):
        license_from_terms({"rights": {"license": "x"}})
    assert normalize_license({**LIC, "ai_training": "not_granted"})["ai_training"] == "not_granted"
    with pytest.raises(PackageError):
        normalize_license({**LIC, "ai_training": "maybe"})
    assert same_license(LIC, {**LIC, "ai_training": "granted"}) and not same_license(LIC, {**LIC, "territory": "ID"})


def test_manifests_are_deterministic_and_minimal():
    m1 = build_manifests(_pkg(), [_file()], {MV: [{"task_id": "t"}]}, _decl())
    m2 = build_manifests(_pkg(), [_file()], {MV: [{"task_id": "t"}]}, _decl())
    assert set(m1) == {"dataset", "inventory", "metadata", "annotation", "rights"}
    assert sha256_of(m1) == sha256_of(m2)
    assert m1["dataset"]["manifests"]["rights"] == sha256_of(m1["rights"])
    assert m1["dataset"]["file_count"] == 1 and m1["annotation"]["task_count"] == 1
    text = str(m1)
    assert "object_key" not in text and "private note" not in text  # no storage keys, evidence descriptions stay private
    assert "Upload does not transfer ownership" in m1["rights"]["notice"]
    with pytest.raises(PackageError):
        build_manifests(_pkg(), [], {}, {})


def test_inventory_csv_neutralizes_formulas():
    csv = inventory_csv({"files": [{"media_version_id": MV, "file_name": "=HYPERLINK(1)", "sha256": "b" * 64, "size_bytes": 1, "mime_type": "video/mp4",
                                    "work_order": "WO"}]})
    assert "'=HYPERLINK" in csv


def test_acceptance_requires_every_criterion_and_consistency():
    all_met = [{"criterion": c, "met": True} for c in ACCEPTANCE_CRITERIA]
    assert acceptance_ok("accepted", all_met)[0]
    assert not acceptance_ok("accepted", all_met[:-1])[0]
    one_unmet = [{**all_met[0], "met": False}] + all_met[1:]
    assert not acceptance_ok("accepted", one_unmet)[0]
    assert acceptance_ok("changes_requested", one_unmet)[0]
    assert not acceptance_ok("changes_requested", all_met)[0]


def test_declaration_contract_requires_grant_and_evidence():
    base = {"media_version_id": MV, "ownership_basis": "created_by_contributor", "contributor_grant": True, "participant_consent": "no_identifiable_participants",
            "bystander_handling": "none_identifiable", "location_data": "none", "site_permission": "not_required", "statement": "I recorded this footage myself."}
    DeclarationInput.model_validate(base)
    with pytest.raises(ValidationError):
        DeclarationInput.model_validate({**base, "contributor_grant": False})
    with pytest.raises(ValidationError):
        DeclarationInput.model_validate({**base, "participant_consent": "obtained"})
    with pytest.raises(ValidationError):
        DeclarationInput.model_validate({**base, "evidence": [{"type": "other", "sha256": "not-a-hash"}]})


def test_grant_and_acceptance_contracts():
    with pytest.raises(ValidationError):
        GrantInput.model_validate({"grantee_user_id": MV, "expires_in_days": 31, "max_downloads": 5})
    with pytest.raises(ValidationError):
        AcceptanceInput.model_validate({"decision": "changes_requested", "criteria_results": [{"criterion": "inventory_complete", "met": False}], "notes": "short"})
