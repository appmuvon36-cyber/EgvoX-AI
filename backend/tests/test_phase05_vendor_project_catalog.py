from pathlib import Path
from uuid import uuid4

import pytest
from pydantic import ValidationError

from domains.vendor.api.router import ApplicationInput, InvitationInput, ModerationDecision, ProjectInput, PublicProjectDTO, _snapshot, _project_transition, _application_transition, _validate_requirement_markers

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261130000100_phase05_vendor_project_catalog.sql").read_text()
MAIN = (ROOT / "backend/app/main.py").read_text()
BFF = (ROOT / "app/api/v1/[...path]/route.ts").read_text()


def valid_project(**overrides):
    data = dict(slug="retail-egocentric-capture", title="Retail Egocentric Capture",
      summary="Collect consented first-person retail activity footage for research.",
      description="Contributors record approved retail workflows from a first-person camera perspective with participant consent and privacy controls.",
      activity_category="Retail & Store Operations", activity_subcategory="Shelf replenishment",
      collection_requirements={"task_sequence":["approach shelf","replenish products"]},target_quantity=500,
      quantity_unit="clips",target_duration_days=30,geography={"countries":["ID"]},
      location_constraints={"allowed":["public retail floor"]},
      capture_specification={"perspective":{"value":"egocentric","requirement":"required"},"mounting":{"value":"chest","requirement":"required"},"resolution":{"value":"1080p","requirement":"required"},"fps":{"value":30,"requirement":"required"},"codec":{"value":"h264","requirement":"required"},"container":{"value":"mp4","requirement":"required"},"orientation":{"value":"landscape","requirement":"required"},"clip_duration_seconds":{"min":10,"max":90,"requirement":"required"},"audio":{"value":"forbidden","requirement":"required"},"stabilization":{"value":"on","requirement":"optional"},"field_of_view":{"value":"wide","requirement":"optional"}},
      privacy_consent_requirements={"participant_consent":{"value":"required","requirement":"required"},"bystander_handling":{"value":"avoid faces","requirement":"required"},"redaction":{"value":"blur faces and screens","requirement":"required"}},
      annotation_qa_requirements={"annotation":{"value":"optional","requirement":"optional"},"qa":{"value":"required","requirement":"required"},"reviewer_independence":{"value":True,"requirement":"required"}},
      milestones=[{"name":"pilot","due_at":"2026-12-15T00:00:00Z"}],
      acceptance_criteria=["All clips meet capture spec","Consent evidence is complete"],
      device_requirements={"camera":{"value":["GoPro"],"requirement":"required"},"mounting":{"value":["chest"],"requirement":"required"}},
      deadline="2027-01-15T00:00:00Z",application_closes_at="2027-01-01T00:00:00Z")
    data.update(overrides)
    return ProjectInput(**data)


def test_capture_spec_builder_and_strict_contracts():
    project=valid_project()
    assert project.capture_specification["perspective"]["value"]=="egocentric"
    assert project.privacy_consent_requirements["participant_consent"]["value"]=="required"
    with pytest.raises(ValidationError):
        valid_project(hourly_rate=250000)
    with pytest.raises(ValidationError):
        ApplicationInput.model_validate({"capability_summary":"I can perform the requested capture work.","price_bid":100})
    with pytest.raises(ValidationError):
        InvitationInput(freelancer_user_id=uuid4(),compensation=100)


def test_moderation_decisions_cannot_expand_to_offer_or_payment():
    with pytest.raises(ValidationError):
        ModerationDecision(decision="offer_pending")
    with pytest.raises(ValidationError):
        ModerationDecision(decision="publish",unexpected="unexpected")


def test_project_spec_snapshot_keeps_capture_and_acceptance_criteria():
    snapshot=_snapshot(valid_project().model_dump(mode="json"))
    assert snapshot["capture_specification"]["perspective"]["value"]=="egocentric"
    assert snapshot["acceptance_criteria"]==["All clips meet capture spec","Consent evidence is complete"]
    assert "price" not in snapshot and "hourly_rate" not in snapshot


def test_migration_reuses_phase02_verification_and_org_roles():
    assert "public.verification_cases" in MIGRATION
    assert "create table if not exists public.project_listings" in MIGRATION
    assert "create table if not exists public.project_listing_versions" in MIGRATION
    assert "reject_project_version_mutation" in MIGRATION
    assert "vendor_owner" in MIGRATION and "vendor_admin" in MIGRATION
    assert "project.moderation.decide" in MIGRATION
    assert "suspend_vendor_verification" in MIGRATION
    assert "write_vendor_audit_event" in MIGRATION


def test_migration_rls_and_browser_crud_boundary():
    for table in ("vendor_profiles","project_listings","project_listing_versions","project_applications","project_invitations","notifications"):
        assert f"alter table public.{table} enable row level security" in MIGRATION
    assert "revoke all on public.vendor_profiles" in MIGRATION
    assert "from anon,authenticated" in MIGRATION
    assert "catalog_publishing_enabled=true" in MIGRATION
    assert "organizations_public_verified_vendor_read" in MIGRATION


def test_domain_registration_and_public_bff_allowlist():
    assert "domains.vendor.api.router" in MAIN
    assert "public/projects" in BFF


def test_later_phase_domains_are_not_created():
    for forbidden in ("fund_reservations","private_offers","work_orders","ledger_entries","recruitment_requests","capture_sessions","upload_sessions"):
        assert forbidden not in MIGRATION


def test_project_and_application_lifecycle_transitions_are_bounded():
    assert _project_transition("submitted","start_review") == "under_review"
    assert _project_transition("under_review","approve") == "approved"
    assert _project_transition("approved","publish") == "published"
    assert _project_transition("draft","publish") is None
    assert _project_transition("published","approve") is None
    assert _application_transition("submitted","viewed") is True
    assert _application_transition("submitted","shortlisted") is False
    assert _application_transition("viewed","rejected") is True
    assert _application_transition("submitted","qualified") is False
    assert _application_transition("qualified","offer_pending") is False


def test_public_project_dto_excludes_private_vendor_and_financial_fields():
    fields=set(PublicProjectDTO.model_fields)
    assert "budget_disclosure" not in fields
    assert "review_reason" not in fields
    assert "internal_notes" not in fields
    assert "registration_identifier" not in fields
    assert "collection_requirements" in fields
    assert "vendor_verified" in fields
    assert "expired" in fields and "applications_open" in fields


def test_specification_requirement_markers_are_explicit_and_bounded():
    _validate_requirement_markers({
        "fps": {"value": 30, "requirement": "required"},
        "gps": {"requirement": "not_applicable"},
        "stabilization": {"value": "on", "requirement": "optional"},
    })
    with pytest.raises(ValueError):
        _validate_requirement_markers({"fps": {"value": 30}})
    with pytest.raises(ValueError):
        _validate_requirement_markers({"gps": {"requirement": "maybe"}})
