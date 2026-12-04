import asyncio
from typing import Any
from pathlib import Path

import pytest
from pydantic import ValidationError

from domains.contracts.api.router import (
    ChangeRequestInput, CommissionPolicyInput, CounterofferInput, CreateOfferInput, OfferTerms, OpenRequestInput, apply_counter,
    changed_fields, terms_sha256,
)
from domains.contracts.fees import CommissionPolicy, bps_of, compute_waterfall
from domains.contracts.funding import UnconfiguredFundingGateway, get_funding_gateway

def offer_terms_example() -> dict[str, Any]:
    """Synthetic offer terms used only by these tests."""
    return {"scope": "Record 40 egocentric retail clips following the published capture specification v1.", "deliverables": ["40 clips", "consent evidence"],
            "volume": 40, "units": "clips", "assumptions": "", "price_basis": "clip", "currency": "IDR", "freelancer_gross_minor": 400000000,
            "milestones": [{"title": "Pilot batch", "due_at": "2027-01-10T00:00:00Z", "amount_minor": 100000000},
                           {"title": "Final batch", "due_at": "2027-01-25T00:00:00Z", "amount_minor": 300000000}],
            "deadline": "2027-01-31T00:00:00Z", "sla_response_hours": 24, "revision_limit": 2, "acceptance_criteria": ["Meets capture spec v1"],
            "rights": {"license": "Exclusive dataset license to the Vendor", "territory": "Worldwide", "duration": "Perpetual",
                       "permitted_use": "Model training and evaluation by the Vendor"},
            "consent_duties": "Contributor collects written participant consent.", "cancellation_terms": "Either party may cancel before the pilot batch.",
            "dispute_terms": "Disputes follow the EgvoX dispute workflow."}


ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261130000300_phase07_negotiation_work_orders.sql").read_text()
MAIN = (ROOT / "backend/app/main.py").read_text()
CI = (ROOT / ".github/workflows/ci.yml").read_text()
POLICY = CommissionPolicy(1, "IDR", 800, "recruiter", 150, 250)


def test_fee_waterfall_is_integer_and_balanced():
    fees = compute_waterfall(400_000_000, POLICY)
    assert fees.platform_fee_minor == 32_000_000 and fees.processing_fee_minor == 6_000_000 and fees.withholding_minor == 10_000_000
    assert fees.recruiter_total_minor == 400_000_000 + 6_000_000 + 32_000_000
    assert fees.freelancer_net_minor == 400_000_000 - 10_000_000
    freelancer_pays = compute_waterfall(1_000_000, CommissionPolicy(2, "IDR", 1000, "freelancer", 0, 0))
    assert freelancer_pays.recruiter_total_minor == 1_000_000 and freelancer_pays.freelancer_net_minor == 900_000
    assert all(isinstance(v, int) for k, v in fees.as_dict().items() if k.endswith("_minor"))


def test_fee_rounding_is_half_up_and_rejects_invalid_amounts():
    assert bps_of(1, 5000) == 1 and bps_of(1, 4999) == 0 and bps_of(3, 3333) == 1
    for bad in (0, -1, 1.5, True):
        with pytest.raises(ValueError):
            compute_waterfall(bad, POLICY)
    with pytest.raises(ValueError):
        compute_waterfall(101, CommissionPolicy(3, "IDR", 5000, "freelancer", 0, 5000))


def test_unconfigured_funding_gateway_fails_closed():
    gateway = UnconfiguredFundingGateway()
    check = asyncio.run(gateway.check_available("org", "IDR", 1))
    reservation = asyncio.run(gateway.reserve("org", "IDR", 1, "key"))
    assert check.status == "provider_not_configured"
    assert reservation.status == "failed" and reservation.provider_reference is None


def test_production_dependency_is_ledger_backed():
    import inspect
    assert "LedgerFundingGateway" in inspect.getsource(get_funding_gateway)


def test_offer_terms_require_balanced_milestones_timezones_and_no_extras():
    OfferTerms.model_validate(offer_terms_example())
    bad = offer_terms_example(); bad["milestones"][0]["amount_minor"] += 1
    with pytest.raises(ValidationError):
        OfferTerms.model_validate(bad)
    naive = offer_terms_example(); naive["deadline"] = "2027-01-31T00:00:00"
    with pytest.raises(ValidationError):
        OfferTerms.model_validate(naive)
    with pytest.raises(ValidationError):
        OfferTerms.model_validate({**offer_terms_example(), "chat_message": "hi"})
    with pytest.raises(ValidationError):
        OfferTerms.model_validate({**offer_terms_example(), "freelancer_gross_minor": 1.5})
    with pytest.raises(ValidationError):
        CreateOfferInput.model_validate({"freelancer_user_id": "00000000-0000-0000-0000-000000000001", "terms": offer_terms_example(), "binding": False})


def test_counteroffer_is_structured_and_revalidated():
    terms = OfferTerms.model_validate(offer_terms_example()).model_dump(mode="json")
    terms["expires_in_days"] = 7
    with pytest.raises(ValidationError):
        CounterofferInput(reason="no change at all")
    with pytest.raises(ValueError):
        apply_counter(terms, CounterofferInput(freelancer_gross_minor=500_000_000, reason="Need more for travel"))
    updated, changed = apply_counter(terms, CounterofferInput(revision_limit=3, reason="Need one more revision"))
    assert changed == ["revision_limit"] and updated["revision_limit"] == 3 and "expires_in_days" not in updated
    assert changed_fields({"a": 1, "b": 2}, {"a": 1, "b": 3, "c": 4}) == ["b", "c"]


def test_terms_hash_is_deterministic_and_order_independent():
    fees = compute_waterfall(400_000_000, POLICY).as_dict()
    a = terms_sha256({"x": 1, "y": [1, 2]}, fees)
    b = terms_sha256({"y": [1, 2], "x": 1}, dict(reversed(list(fees.items()))))
    assert a == b and len(a) == 64


def test_request_change_and_policy_contracts():
    with pytest.raises(ValidationError):
        OpenRequestInput.model_validate({"acceptance_criteria": ["Pay USD 100 per clip"], "rights_terms": {"license": "x" * 3, "territory": "ID",
            "duration": "1y", "permitted_use": "train"}, "consent_responsibilities": "collect", "data_security_terms": "private", "cancellation_terms": "none"})
    with pytest.raises(ValidationError):
        ChangeRequestInput(change_type="deadline", reason="nothing proposed")
    with pytest.raises(ValidationError):
        CommissionPolicyInput(currency="idr", platform_fee_bps=100, platform_fee_payer="recruiter", processing_fee_bps=0, withholding_bps=0, description="lowercase")
    with pytest.raises(ValidationError):
        CommissionPolicyInput(currency="IDR", platform_fee_bps=9000, platform_fee_payer="recruiter", processing_fee_bps=0, withholding_bps=0, description="too high fee")


def test_migration_fail_closed_constraints_and_scope():
    assert "check(status not in ('reserved','authorized','committed') or (provider<>'none' and provider_reference is not null))" in MIGRATION
    assert "recruiter_total_minor = freelancer_gross_minor + processing_fee_minor" in MIGRATION
    assert "check(offer_type='binding')" in MIGRATION
    assert "'funding_pending'" in MIGRATION
    for table in ("offers", "offer_versions", "fund_reservations", "agreements", "work_orders", "change_requests", "structured_clarifications"):
        assert f"alter table public.{table} enable row level security" in MIGRATION
    assert "insert into public.commission_policies" not in MIGRATION.lower()
    for forbidden in ("ledger_entries", "payment_intents", "create table if not exists public.payouts", "upload_sessions"):
        assert forbidden not in MIGRATION
    assert " numeric" not in MIGRATION.split("create table if not exists public.offers")[1].split("-- 6.")[0]


def test_registration_and_ci():
    assert "contracts_router" in MAIN
    assert "phase07_negotiation_work_orders.test.sql" in CI
