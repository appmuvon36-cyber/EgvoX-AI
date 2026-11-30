from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from fastapi import HTTPException
from pydantic import ValidationError

from domains.discovery.api.router import (
    SCREENING_DISCLAIMER, ConflictDeclarationInput, DiscoveryCandidateDTO, RecruitmentRequestInput, ScreeningInput,
    ScreeningResponse, ShortlistDecision, ShortlistInput, shortlist_transition,
)
from domains.discovery.matching import COMPONENTS, RankingPolicy, evaluate, rank, specification_results
from domains.freelancer.api.capabilities import public_search_guard

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261130000200_phase06_discovery_matching_screening.sql").read_text()
MAIN = (ROOT / "backend/app/main.py").read_text()
VENDOR = (ROOT / "backend/domains/vendor/api/router.py").read_text()
BFF = (ROOT / "app/api/v1/[...path]/route.ts").read_text()
CI = (ROOT / ".github/workflows/ci.yml").read_text()
NOW = datetime(2026, 11, 30, tzinfo=timezone.utc)
POLICY = RankingPolicy(1, {"capability_match": 25, "specification_compatibility": 15, "verified_skills": 15,
                           "availability_capacity": 15, "sla_fit": 5, "profile_completeness": 5,
                           "performance_quality": 10, "fairness_exposure": 10},
                       {"new_listing_days": 30, "low_exposure_shortlists": 3, "min_performance_sample": 5})
PROJECT = {
    "id": "11111111-1111-1111-1111-111111111111", "activity_category": "Retail & Store Operations",
    "activity_subcategory": "Shelf replenishment", "target_quantity": 100, "target_duration_days": 14,
    "geography": {"countries": ["ID"]},
    "capture_specification": {
        "perspective": {"value": "egocentric", "requirement": "required"},
        "resolution": {"value": "1080p", "requirement": "required"},
        "fps": {"value": 30, "requirement": "required"},
        "stabilization": {"value": "on", "requirement": "optional"},
        "field_of_view": {"value": "wide", "requirement": "optional"},
        "clip_duration_seconds": {"min": 10, "max": 90, "requirement": "required"},
        "gps": {"requirement": "not_applicable"},
    },
    "device_requirements": {"camera": {"value": ["GoPro"], "requirement": "required"}},
}
SIGNALS = {"persona_roles": ["freelancer_contributor"], "conflict_reasons": [], "active_qa_entry": False,
           "active_non_qa_entry": False, "exposure_count": 0}


def candidate(**overrides):
    data = {
        "freelancer_user_id": "22222222-2222-2222-2222-222222222222", "listing_id": "33333333-3333-3333-3333-333333333333",
        "role_id": "freelancer_contributor", "profile_status": "approved", "listing_status": "published",
        "availability_status": "available", "qualification_status": "verified", "country_code": "ID", "coverage": [],
        "capability_tags": ["retail & store operations"], "equipment_tools": ["GoPro"],
        "technical_details": {"capture_perspective": ["egocentric"], "resolutions": ["1080p", "4k"], "fps": [30, 60],
                              "stabilization": "on", "field_of_view": "wide"},
        "capacity_units": 60, "capacity_period": "week", "sla_response_hours": 24, "experience_years": 3,
        "skill_count": 2, "verified_skill_count": 2, "portfolio_count": 1, "published_at": NOW - timedelta(days=200),
        "accepted_work_sample": 0,
    }
    data.update(overrides)
    return data


def test_policy_rejects_price_signals_and_unknown_components():
    with pytest.raises(ValueError):
        RankingPolicy(2, {"price_fit": 50}, {})
    with pytest.raises(ValueError):
        RankingPolicy(2, {"capability_match": 10, "rate": 5}, {})
    with pytest.raises(ValueError):
        RankingPolicy(2, {"capability_match": 0}, {})
    assert not set(COMPONENTS) & {"price", "rate", "budget", "fee", "price_fit"}


def test_fully_compatible_candidate_is_eligible_and_scored_without_performance_fabrication():
    result = evaluate(PROJECT, candidate(), SIGNALS, POLICY, NOW)
    assert result.eligible and result.reasons == []
    assert result.components["performance_quality"] == {"weight": 10.0, "value": None, "status": "insufficient_sample"}
    assert result.components["specification_compatibility"]["value"] == 1.0
    assert 0 < result.score <= 100
    fields = {item["field"] for item in result.specification}
    assert "capture.clip_duration_seconds" not in fields and "capture.gps" not in fields


@pytest.mark.parametrize("overrides,signals,reason", [
    ({"availability_status": "unavailable"}, {}, "availability_unavailable"),
    ({}, {"persona_roles": []}, "persona_role_inactive"),
    ({}, {"conflict_reasons": ["vendor_organization_member"]}, "vendor_organization_member"),
    ({}, {"conflict_reasons": ["declared_conflict"]}, "declared_conflict"),
    ({"country_code": "SG", "coverage": ["MY"]}, {}, "location_outside_project_geography"),
    ({"technical_details": {"capture_perspective": ["egocentric"], "resolutions": ["720p"], "fps": [30]}}, {}, "spec_mismatch:capture.resolution"),
    ({"technical_details": {"capture_perspective": ["egocentric"], "resolutions": ["1080p"]}}, {}, "spec_undeclared:capture.fps"),
    ({"equipment_tools": ["Phone"]}, {}, "spec_mismatch:device.camera"),
    ({"profile_status": "suspended"}, {}, "listing_not_published"),
])
def test_hard_eligibility_excludes_before_scoring(overrides, signals, reason):
    result = evaluate(PROJECT, candidate(**overrides), {**SIGNALS, **signals}, POLICY, NOW)
    assert not result.eligible
    assert reason in result.reasons
    assert result.score == 0.0 and result.components == {}


def test_coverage_country_satisfies_project_geography():
    assert evaluate(PROJECT, candidate(country_code="SG", coverage=["ID"]), SIGNALS, POLICY, NOW).eligible


def test_qa_specialist_requires_verified_qualification_and_independence():
    qa = candidate(role_id="freelancer_qa_specialist", technical_details={"qa_capabilities": ["retail & store operations"]})
    qa_signals = {**SIGNALS, "persona_roles": ["freelancer_qa_specialist"]}
    ok = evaluate(PROJECT, qa, qa_signals, POLICY, NOW)
    assert ok.eligible and ok.components["specification_compatibility"]["status"] == "not_applicable"
    assert "qa_qualification_not_verified" in evaluate(PROJECT, {**qa, "qualification_status": "pending"}, qa_signals, POLICY, NOW).reasons
    conflicted = evaluate(PROJECT, qa, {**qa_signals, "active_non_qa_entry": True}, POLICY, NOW)
    assert "qa_contributes_to_same_project" in conflicted.reasons
    contributor = evaluate(PROJECT, candidate(), {**SIGNALS, "active_qa_entry": True}, POLICY, NOW)
    assert "qa_reviewer_on_same_project" in contributor.reasons


def test_price_like_listing_data_never_changes_ranking():
    base = evaluate(PROJECT, candidate(), SIGNALS, POLICY, NOW)
    with_price = evaluate(PROJECT, candidate(technical_details={**candidate()["technical_details"], "price": 1, "hourly_rate": 1}, rate=1, budget=5),
                          SIGNALS, POLICY, NOW)
    assert base.score == with_price.score


def test_fairness_exposure_is_bounded_and_rewards_new_low_exposure_freelancers():
    old = evaluate(PROJECT, candidate(), {**SIGNALS, "exposure_count": 10}, POLICY, NOW)
    new = evaluate(PROJECT, candidate(published_at=NOW - timedelta(days=3)), SIGNALS, POLICY, NOW)
    assert old.components["fairness_exposure"]["value"] == 0.0
    assert new.components["fairness_exposure"]["value"] == 1.0
    assert new.score - old.score <= 100 * 10 / 90 + 1e-9


def test_ranking_is_deterministic_and_ties_use_stable_hash_not_recency():
    pool = [candidate(freelancer_user_id=f"00000000-0000-0000-0000-00000000000{i}", listing_id=f"10000000-0000-0000-0000-00000000000{i}",
                      published_at=NOW - timedelta(days=100 + i)) for i in range(1, 6)]
    pool.append(candidate(freelancer_user_id="99999999-0000-0000-0000-000000000000", availability_status="unavailable"))
    first, excluded = rank(PROJECT, pool, {}, POLICY, NOW)
    second, _ = rank(PROJECT, list(reversed(pool)), {}, POLICY, NOW)
    assert [c["freelancer_user_id"] for c, _ in first] == [c["freelancer_user_id"] for c, _ in second]
    assert excluded.get("availability_unavailable") == 1
    assert excluded.get("persona_role_inactive") == 6
    signals = {c["freelancer_user_id"]: SIGNALS for c in pool}
    ranked, excluded = rank(PROJECT, pool, signals, POLICY, NOW)
    assert len(ranked) == 5 and excluded == {"availability_unavailable": 1}
    scores = [r.score for _, r in ranked]
    assert scores == sorted(scores, reverse=True)


def test_specification_results_only_apply_to_contributors():
    assert specification_results(PROJECT, candidate(role_id="freelancer_annotator")) == []


def test_contracts_reject_commercial_fields_and_text():
    with pytest.raises(ValidationError):
        ShortlistInput.model_validate({"listing_id": "33333333-3333-3333-3333-333333333333", "price": 10})
    with pytest.raises(ValidationError):
        ShortlistInput.model_validate({"listing_id": "33333333-3333-3333-3333-333333333333", "note": "Budget is USD 500"})
    with pytest.raises(ValidationError):
        ShortlistInput.model_validate({"listing_id": "33333333-3333-3333-3333-333333333333", "source": "application"})
    with pytest.raises(ValidationError):
        ScreeningInput(questions=["What is your hourly rate?"])
    with pytest.raises(ValidationError):
        ScreeningInput(questions=["Describe your mounting", "Describe your mounting"])
    with pytest.raises(ValidationError):
        ScreeningResponse(decision="respond", answers={"0": "My price is $20 per hour"})
    with pytest.raises(ValidationError):
        ScreeningResponse(decision="decline", answers={"0": "no"})
    with pytest.raises(ValidationError):
        RecruitmentRequestInput.model_validate({"project_id": "11111111-1111-1111-1111-111111111111", "role_id": "freelancer_contributor",
            "title": "Retail capture wave", "scope_summary": "Collect retail capture clips per spec.", "shortlist_entry_ids": [
            "44444444-4444-4444-4444-444444444444"], "offer_amount": 100})
    with pytest.raises(ValidationError):
        ShortlistDecision(decision="not_qualify")
    with pytest.raises(ValidationError):
        ConflictDeclarationInput.model_validate({"subject_type": "organization", "project_slug": "retail-capture", "relationship": "rival"})
    assert ScreeningResponse(decision="respond", answers={"0": "Chest mount with stabilisation"}).answers["0"]


def test_screening_disclaimer_states_non_binding_and_no_prices():
    assert "non-binding" in SCREENING_DISCLAIMER and "not a job offer" in SCREENING_DISCLAIMER
    assert "Work Order" in SCREENING_DISCLAIMER and "prices" in SCREENING_DISCLAIMER


def test_shortlist_transitions_are_bounded_and_cannot_reach_offer_states():
    assert shortlist_transition("shortlisted", "qualify") == "qualified"
    assert shortlist_transition("screening_responded", "not_qualify") == "not_qualified"
    assert shortlist_transition("screening_invited", "qualify") is None
    assert shortlist_transition("removed", "qualify") is None
    assert shortlist_transition("qualified", "offer") is None


def test_discovery_dto_exposes_no_commercial_or_private_fields():
    fields = set(DiscoveryCandidateDTO.model_fields)
    assert not {f for f in fields if any(t in f for t in ("price", "rate", "fee", "budget", "email", "phone"))}
    assert {"score", "components", "specification", "shortlisted"} <= fields


@pytest.mark.parametrize("params", [{"max_price": "10"}, {"sort": "price"}, {"hourly_rate": "5"}, {"q": "cheap rate"}, {"unknown": "x"},
                                    {"budget_max": "1"}])
def test_public_search_rejects_price_filters_sorting_and_unknown_params(params):
    with pytest.raises(HTTPException) as exc:
        public_search_guard(params)
    assert exc.value.status_code == 422


def test_public_search_accepts_capability_filters():
    public_search_guard({"role": "freelancer_contributor", "country": "ID", "resolution": "1080p", "fps": "30", "verified": "true",
                         "availability": "available", "min_weekly_capacity": "10", "max_sla_hours": "48", "tool": "CVAT"})


def test_migration_scope_rls_and_security_definer_restrictions():
    for table in ("discovery_ranking_policies", "freelancer_conflict_declarations", "project_shortlist_entries", "screening_invitations",
                  "recruitment_requests", "recruitment_request_candidates"):
        assert f"alter table public.{table} enable row level security" in MIGRATION
    assert "from public,anon,authenticated" in MIGRATION
    assert "revoke all on function public.discovery_candidate_signals(uuid,uuid[]) from public,anon,authenticated" in MIGRATION
    assert "grant execute on function public.discovery_candidate_signals(uuid,uuid[]) to egvox_api" in MIGRATION
    assert "check(status in ('draft','canceled'))" in MIGRATION
    assert "check(non_binding)" in MIGRATION
    lowered = MIGRATION.lower()
    for forbidden in ("create table if not exists public.offers", "fund_reservations (", "work_orders (", "ledger_entries", "payment_intents"):
        assert forbidden not in lowered


def test_router_registration_ci_and_phase05_invite_fix():
    assert "domains.discovery.api.router" in MAIN and "discovery_router" in MAIN
    assert "phase06_discovery_matching.test.sql" in CI
    assert "discovery_candidate_signals" in VENDOR
    assert "join public.user_role_assignments ura on ura.user_id=fp.user_id and ura.role_id=sl.role_id" not in VENDOR
    assert "public/services" in BFF and "vendor/projects" not in BFF.split("publicRead")[1].split(";")[0]
